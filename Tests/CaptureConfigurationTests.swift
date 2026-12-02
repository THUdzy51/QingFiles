import AppKit
import ScreenCaptureKit

@main
struct CaptureConfigurationTests {
    static func expect(_ condition: Bool, _ message: String) {
        precondition(condition, message)
        print("PASS: \(message)")
    }
    static func main() throws {
        let now = Date()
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
        print("SUCCESS: recording configuration checks passed.")
    }
}
