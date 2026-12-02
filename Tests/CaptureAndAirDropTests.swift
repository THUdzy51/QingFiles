import AppKit
import Darwin
import ScreenCaptureKit

@main
struct CaptureAndAirDropTests {
    static func expect(_ condition: Bool, _ message: String) {
        precondition(condition, message)
        print("PASS: \(message)")
    }
    static func wait(_ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(12)
        while !condition(), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        precondition(condition(), "AirDrop routing did not finish.")
    }
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("QingFiles-CaptureTests-\(UUID())")
        let downloads = root.appendingPathComponent("Downloads")
        let destination = root.appendingPathComponent("Destination")
        for dir in [downloads, destination] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        defer { try? fm.removeItem(at: root) }
        let now = Date()
        let tag = "0081;\(String(Int(now.timeIntervalSince1970), radix: 16));sharingd;fixture"
        expect(AirDropReceiver.isAirDrop(tag, since: now), "new sharingd receipts qualify")
        expect(!AirDropReceiver.isAirDrop(tag.replacingOccurrences(of: "sharingd", with: "Google Chrome"), since: now),
               "browser downloads do not qualify")
        expect(!AirDropReceiver.isAirDrop(tag, since: now.addingTimeInterval(5)), "old AirDrop metadata does not qualify")
        expect(!AirDropReceiver.isAirDrop("sharingd", since: now), "malformed metadata is rejected")
        let fixture = downloads.appendingPathComponent("received.txt")
        try Data("fixture".utf8).write(to: fixture)
        let collision = destination.appendingPathComponent(fixture.lastPathComponent)
        try Data("existing".utf8).write(to: collision)
        if case .success = AirDropReceiver.moveReceivedItem(fixture, to: destination, downloads: downloads) { fatalError("Collision overwritten") }
        let existing = try Data(contentsOf: collision)
        expect(fm.fileExists(atPath: fixture.path) && existing == Data("existing".utf8),
               "a collision preserves the received item and existing destination")
        try fm.removeItem(at: collision)
        if case .failure(let error) = AirDropReceiver.moveReceivedItem(fixture, to: destination, downloads: downloads) { throw error }
        expect(!fm.fileExists(atPath: fixture.path), "successful routing moves the source")

        let old = downloads.appendingPathComponent("old.txt")
        try Data("old".utf8).write(to: old)
        func mark(_ url: URL, value: String) {
            let bytes = Data(value.utf8)
            precondition(bytes.withUnsafeBytes { setxattr(url.path, "com.apple.quarantine", $0.baseAddress, bytes.count, 0, 0) } == 0)
        }
        mark(old, value: tag)
        let router = AirDropReceiver(downloads: downloads)
        var received: [URL] = []
        router.onReceive = {
            switch $0 {
            case .success(let url): received.append(url)
            case .failure(let error): fatalError(error.localizedDescription)
            }
        }
        try router.start(destination: destination)
        defer { router.stop() }
        let fresh = downloads.appendingPathComponent("新文件.txt")
        try Data("new".utf8).write(to: fresh)
        mark(fresh, value: "0081;\(String(Int(Date().timeIntervalSince1970), radix: 16));sharingd;fresh")
        let browser = downloads.appendingPathComponent("browser.txt")
        try Data("browser".utf8).write(to: browser)
        mark(browser, value: tag.replacingOccurrences(of: "sharingd", with: "Safari"))
        wait { received.count == 1 }
        expect(received[0].lastPathComponent == fresh.lastPathComponent, "the monitor routes a newly received AirDrop file")
        expect(fm.fileExists(atPath: old.path) && fm.fileExists(atPath: browser.path),
               "preexisting files and browser downloads stay in place")
        let folder = downloads.appendingPathComponent("Folder")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data("nested".utf8).write(to: folder.appendingPathComponent("nested.txt"))
        mark(folder, value: "0081;\(String(Int(Date().timeIntervalSince1970), radix: 16));sharingd;folder")
        wait { received.count == 2 }
        expect(fm.fileExists(atPath: destination.appendingPathComponent("Folder/nested.txt").path),
               "completed folders retain their contents")

        var options = RecordingOptions()
        expect(options.region == nil && options.audio == .system, "recording defaults to the full screen and system audio")
        options.duration = -1
        do { _ = try options.validated(); fatalError("Negative duration accepted") } catch {}
        options.duration = 5
        options.startDate = now.addingTimeInterval(-5)
        do { _ = try options.validated(); fatalError("Past schedule accepted") } catch {}
        options.startDate = nil
        _ = try options.validated()
        if #available(macOS 15.0, *) {
            let size = CaptureConfiguration.videoSize(contentRect: CGRect(x: 0, y: 0, width: 900, height: 600),
                                                      scale: 2, maximum: 1920)
            expect(size == CGSize(width: 1620, height: 1080), "region dimensions preserve aspect ratio within the chosen resolution")
            for audio in RecordingOptions.Audio.allCases {
                let config = CaptureConfiguration.stream(size: size, sourceRect: nil,
                                                         systemAudio: audio.system, microphone: audio.microphone, framesPerSecond: 30)
                expect(config.capturesAudio == audio.system && config.captureMicrophone == audio.microphone,
                       "each audio choice configures its requested sources")
            }
        }
        print("SUCCESS: recording configuration and AirDrop routing checks passed.")
    }
}
