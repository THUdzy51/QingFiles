import Foundation
import CoreGraphics

struct RecordingOptions {
    enum Audio: Int, CaseIterable {
        case system, microphone, both, none
        var title: String { ["System audio", "Microphone", "System + Microphone", "No audio"][rawValue] }
        var system: Bool { self == .system || self == .both }
        var microphone: Bool { self == .microphone || self == .both }
    }
    enum Quality: Int, CaseIterable {
        case hd, fullHD, ultraHD
        var title: String { ["720p", "1080p", "4K"][rawValue] }
        var maximum: CGFloat { [1280, 1920, 3840][rawValue] }
    }
    var audio = Audio.system
    var quality = Quality.fullHD
    var framesPerSecond = 30
    var region: CGRect?
    var displayID: UInt32 = 0
    var startDate: Date?
    var duration: TimeInterval?

    func validated(now: Date = Date()) throws -> RecordingOptions {
        guard [30, 60].contains(framesPerSecond),
              duration == nil || (duration!.isFinite && duration! > 0 && duration! <= 86400),
              startDate == nil || startDate! > now,
              region == nil || (region!.width >= 16 && region!.height >= 16 &&
                               region!.width.isFinite && region!.height.isFinite) else {
            throw RecordingError.message("Choose a future start time, a duration between 1 second and 24 hours, and a valid recording area.")
        }
        return self
    }
}

enum RecordingError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}
