// Adapted from BetterCapture's CaptureEngine.createStreamConfiguration and
// CaptureSizeCalculator.videoSize. Copyright (c) 2026 Joshua Sattler, MIT.
// Upstream revision 319a23d3552d97b21d189a13986d84283ae57bad.
// QingFiles uses SCRecordingOutput and a bounded H.264 output size.
import ScreenCaptureKit
import CoreGraphics
import CoreMedia

@available(macOS 15.0, *)
enum CaptureConfiguration {
    static func videoSize(contentRect: CGRect, scale: CGFloat, maximum: CGFloat) -> CGSize {
        let native = CGSize(width: contentRect.width * scale, height: contentRect.height * scale)
        let landscape = native.width >= native.height
        let bound = CGSize(width: landscape ? maximum : maximum * 9 / 16,
                           height: landscape ? maximum * 9 / 16 : maximum)
        let ratio = min(1, bound.width / native.width, bound.height / native.height)
        return CGSize(width: max(2, floor(native.width * ratio / 2) * 2),
                      height: max(2, floor(native.height * ratio / 2) * 2))
    }

    static func stream(size: CGSize, sourceRect: CGRect?, systemAudio: Bool, microphone: Bool,
                       framesPerSecond: Int) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.width = Int(size.width)
        config.height = Int(size.height)
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(framesPerSecond))
        config.queueDepth = 6
        config.showsCursor = true
        config.scalesToFit = true
        if let sourceRect { config.sourceRect = sourceRect }
        config.capturesAudio = systemAudio
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48000
        config.channelCount = 2
        config.captureMicrophone = microphone
        return config
    }
}
