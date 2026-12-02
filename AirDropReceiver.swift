import Foundation
import Darwin

/// Routes newly received files tagged by sharingd after macOS finishes placing
/// them in Downloads. The receiving and acceptance UI remains owned by macOS.
final class AirDropReceiver {
    private struct Observation: Equatable {
        let identity: String
        let signature: String
    }
    private struct Pending {
        var observation: Observation
        var unchangedSince: Date
        let destination: URL
    }
    var onReceive: ((Result<URL, Error>) -> Void)?
    var onStop: (() -> Void)?
    private let downloads: URL
    private let queue = DispatchQueue(label: "local.qingfiles.airdrop", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var known: Set<String> = []
    private var pending: [URL: Pending] = [:]
    private var destination: URL?
    private var started = Date.distantFuture
    private var session = UUID()

    init(downloads: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")) {
        self.downloads = downloads.standardizedFileURL
    }

    func start(destination: URL) throws {
        let items = try FileManager.default.contentsOfDirectory(at: downloads, includingPropertiesForKeys: nil)
        let baseline = Set(items.compactMap { Self.identity($0) })
        queue.sync {
            stopMonitoring()
            self.destination = destination.standardizedFileURL
            known = baseline
            started = Date()
            session = UUID()
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 1, repeating: 1)
            timer.setEventHandler { [weak self] in self?.scan() }
            self.timer = timer
            timer.resume()
        }
    }

    func updateDestination(_ directory: URL) {
        queue.async { [weak self] in self?.destination = directory.standardizedFileURL }
    }
    func stop() { queue.sync { stopMonitoring(); session = UUID() } }
    private func stopMonitoring() {
        timer?.cancel()
        timer = nil
        pending.removeAll()
        destination = nil
    }
    deinit { timer?.cancel() }

    private static func identity(_ url: URL) -> String? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return "\(info.st_dev):\(info.st_ino)"
    }

    static func isAirDrop(_ quarantine: String, since date: Date) -> Bool {
        let fields = quarantine.split(separator: ";", omittingEmptySubsequences: false)
        guard fields.count >= 3, fields[2] == "sharingd",
              let timestamp = UInt64(fields[1], radix: 16) else { return false }
        return Double(timestamp) >= floor(date.timeIntervalSince1970)
    }

    private static func quarantine(_ url: URL) -> String? {
        let length = getxattr(url.path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW)
        guard length > 0, length <= 8192 else { return nil }
        var data = Data(count: length)
        let count = data.withUnsafeMutableBytes {
            getxattr(url.path, "com.apple.quarantine", $0.baseAddress, length, 0, XATTR_NOFOLLOW)
        }
        guard count == length else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func observation(_ url: URL) -> Observation? {
        var info = stat()
        guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) != S_IFLNK else { return nil }
        var signatures = ["\(info.st_size):\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec)"]
        if (info.st_mode & S_IFMT) == S_IFDIR {
            let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isSymbolicLinkKey]
            var failed = false
            guard let iterator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, errorHandler: { _, _ in
                failed = true
                return false
            }) else { return nil }
            var count = 0
            for case let child as URL in iterator {
                count += 1
                guard count <= 50000, let values = try? child.resourceValues(forKeys: Set(keys)) else { return nil }
                signatures.append("\(child.path):\(values.fileSize ?? 0):\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)")
            }
            if failed { return nil }
        }
        return Observation(identity: "\(info.st_dev):\(info.st_ino)", signature: signatures.sorted().joined(separator: "\n"))
    }

    private func scan() {
        guard let destination else { return }
        do {
            let items = try FileManager.default.contentsOfDirectory(at: downloads, includingPropertiesForKeys: nil,
                                                                  options: [.skipsHiddenFiles])
            let present = Set(items)
            pending = pending.filter { present.contains($0.key) }
            for url in items {
                guard let identity = Self.identity(url), !known.contains(identity),
                      let tag = Self.quarantine(url), Self.isAirDrop(tag, since: started),
                      let observation = Self.observation(url) else { continue }
                if var item = pending[url] {
                    if item.observation != observation {
                        item.observation = observation
                        item.unchangedSince = Date()
                        pending[url] = item
                    } else if Date().timeIntervalSince(item.unchangedSince) >= 3 {
                        known.insert(identity)
                        pending.removeValue(forKey: url)
                        let result = Self.moveReceivedItem(url, to: item.destination, downloads: downloads)
                        publish(result)
                    }
                } else {
                    pending[url] = Pending(observation: observation, unchangedSince: Date(), destination: destination)
                }
            }
        } catch {
            stopMonitoring()
            publish(.failure(error))
            DispatchQueue.main.async { [weak self] in self?.onStop?() }
        }
    }

    static func moveReceivedItem(_ url: URL, to directory: URL, downloads: URL) -> Result<URL, Error> {
        if directory.resolvingSymlinksInPath() == downloads.resolvingSymlinksInPath() { return .success(url) }
        let report = FileService.transfer([url], to: directory, mode: .move)
        if let target = report.succeeded.first { return .success(target) }
        return .failure(FileServiceError.invalid("The AirDrop item remains in Downloads. " +
            (report.failures.first?.message ?? "Could not move the received item.")))
    }

    private func publish(_ result: Result<URL, Error>) {
        let request = session
        DispatchQueue.main.async { [weak self] in
            guard let self, queue.sync(execute: { self.session == request }) else { return }
            onReceive?(result)
        }
    }
}
