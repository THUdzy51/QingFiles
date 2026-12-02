import AppKit
@preconcurrency import ScreenCaptureKit
import AVFoundation
import IOKit.pwr_mgt

@available(macOS 15.0, *)
@MainActor
final class ScreenRecorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate {
    enum State { case idle, preparing, scheduled, starting, recording, stopping }
    private(set) var state = State.idle { didSet { onChange?() } }
    var isBusy: Bool { state != .idle }
    var onChange: (() -> Void)?
    var onStarted: (() -> Void)?
    var onFinish: ((Result<URL, Error>) -> Void)?
    private(set) var status = "Ready"
    private var stream: SCStream?
    private var recording: SCRecordingOutput?
    private var timer: Timer?
    private var startTimer: Timer?
    private var outputURL: URL?
    private var workDirectory: URL?
    private var savedURL: URL?
    private var pendingDuration: TimeInterval?
    private var startedAt: Date?
    private var assertion: IOPMAssertionID = 0
    private var generation = UUID()

    func prepare(_ options: RecordingOptions, destination: URL) {
        guard state == .idle else { return }
        let request = UUID()
        generation = request
        state = .preparing
        status = "Checking recording permissions…"
        onChange?()
        Task { @MainActor in
            do {
                _ = try options.validated()
                guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
                    throw RecordingError.message("Allow QingFiles under System Settings → Privacy & Security → Screen & System Audio Recording, then retry.")
                }
                if options.audio.microphone {
                    let granted = await AVCaptureDevice.requestAccess(for: .audio)
                    guard granted else { throw RecordingError.message("Allow QingFiles microphone access in System Settings, then retry.") }
                }
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard generation == request else { return }
                guard let display = content.displays.first(where: { $0.displayID == options.displayID }) else {
                    throw RecordingError.message("The selected display is no longer connected.")
                }
                let full = CGRect(origin: .zero, size: display.frame.size)
                if let region = options.region, !full.contains(region) {
                    throw RecordingError.message("The recording area no longer fits on this display. Select it again.")
                }
                let scale = NSScreen.screens.first {
                    ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display.displayID
                }?.backingScaleFactor ?? CGFloat(display.width) / display.frame.width
                let size = CaptureConfiguration.videoSize(contentRect: options.region ?? full, scale: scale, maximum: options.quality.maximum)
                let config = CaptureConfiguration.stream(size: size, sourceRect: options.region,
                                                         systemAudio: options.audio.system, microphone: options.audio.microphone,
                                                         framesPerSecond: options.framesPerSecond)
                let controls = content.windows.filter {
                    $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier &&
                        $0.title == "Screen Recording — QingFiles"
                }
                let filter = SCContentFilter(display: display, excludingWindows: controls)
                let backend = SCStream(filter: filter, configuration: config, delegate: self)
                self.stream = backend
                let paths = try Self.reserveOutput(in: destination)
                self.workDirectory = paths.work
                self.outputURL = paths.file
                self.savedURL = paths.destination
                self.pendingDuration = options.duration
                if let date = options.startDate {
                    guard date > Date() else { throw RecordingError.message("The scheduled start time has passed. Choose a new time.") }
                    status = "Scheduled for \(date.formatted(date: .omitted, time: .standard))"
                    state = .scheduled
                    // Keep idle sleep from suspending a scheduled recording while QingFiles runs.
                    acquireAssertion()
                    startTimer = Timer.scheduledTimer(withTimeInterval: date.timeIntervalSinceNow, repeats: false) { [weak self] _ in
                        Task { @MainActor in self?.start(request: request) }
                    }
                } else {
                    start(request: request)
                }
            } catch {
                guard generation == request else { return }
                complete(.failure(error))
            }
        }
    }

    private static func reserveOutput(in directory: URL) throws -> (work: URL, file: URL, destination: URL) {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let target = directory.appendingPathComponent("Recording \(formatter.string(from: Date()))-\(UUID().uuidString.prefix(8)).mp4")
        let work = directory.appendingPathComponent(".QingFiles-recording-\(UUID())")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return (work, work.appendingPathComponent("Recording.mp4"), target)
    }

    private func start(request: UUID) {
        guard generation == request, let stream, let outputURL else { return }
        startTimer = nil
        state = .starting
        status = "Starting recording…"
        onChange?()
        let config = SCRecordingOutputConfiguration()
        config.outputURL = outputURL
        config.videoCodecType = .h264
        config.outputFileType = .mp4
        let recorder = SCRecordingOutput(configuration: config, delegate: self)
        recording = recorder
        Task { @MainActor in
            do {
                try stream.addRecordingOutput(recorder)
                try await stream.startCapture()
            } catch {
                if generation == request { complete(.failure(error)) }
            }
        }
    }

    func stop() {
        switch state {
        case .scheduled, .preparing:
            generation = UUID()
            if let workDirectory { try? FileManager.default.removeItem(at: workDirectory) }
            reset()
            status = "Scheduled recording cancelled."
            state = .idle
        case .recording:
            state = .stopping
            status = "Saving recording…"
            onChange?()
            timer?.invalidate()
            let request = generation
            Task { @MainActor in
                do { try await stream?.stopCapture() }
                catch { if generation == request { complete(.failure(error)) } }
            }
        default: break
        }
    }

    nonisolated func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        DispatchQueue.main.async { [weak self] in
            guard let self, recordingOutput === recording, state == .starting else { return }
            acquireAssertion()
            startedAt = Date()
            status = "Recording · 00:00"
            state = .recording
            onStarted?()
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let startedAt = self.startedAt else { return }
                    let elapsed = Date().timeIntervalSince(startedAt)
                    self.status = String(format: "Recording · %02d:%02d", Int(elapsed) / 60, Int(elapsed) % 60)
                    self.onChange?()
                    if let pendingDuration = self.pendingDuration, elapsed >= pendingDuration { self.stop() }
                }
            }
        }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        DispatchQueue.main.async { [weak self] in
            guard let self, recordingOutput === recording, let outputURL, let savedURL else { return }
            do {
                try FileManager.default.moveItem(at: outputURL, to: savedURL)
                if let workDirectory { try? FileManager.default.removeItem(at: workDirectory) }
                complete(.success(savedURL))
            } catch {
                complete(.failure(RecordingError.message("The recording remains at \(outputURL.path). \(error.localizedDescription)")))
            }
        }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self, recordingOutput === recording else { return }
            complete(.failure(error))
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self, stream === self.stream else { return }
            complete(.failure(error))
        }
    }

    private func acquireAssertion() {
        guard assertion == 0 else { return }
        IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                   IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                   "QingFiles screen recording" as CFString, &assertion)
    }

    private func reset() {
        timer?.invalidate()
        startTimer?.invalidate()
        timer = nil
        startTimer = nil
        if assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 }
        stream = nil
        recording = nil
        outputURL = nil
        savedURL = nil
        workDirectory = nil
        startedAt = nil
    }

    private func complete(_ result: Result<URL, Error>) {
        let oldStream = stream
        var completion = result
        if case .failure(let error) = result {
            // Retain any nonempty partial recording for recovery.
            if let workDirectory {
                let size = outputURL.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]) }.flatMap(\.fileSize) ?? 0
                if let outputURL, size > 0 {
                    completion = .failure(RecordingError.message("\(error.localizedDescription)\nPartial recording retained at \(outputURL.path)."))
                } else {
                    try? FileManager.default.removeItem(at: workDirectory)
                }
            }
            Task { try? await oldStream?.stopCapture() }
        }
        reset()
        status = result.isSuccess ? "Recording saved." : "Recording could not finish."
        state = .idle
        onFinish?(completion)
    }
}

private extension Result {
    var isSuccess: Bool { if case .success = self { return true }; return false }
}
