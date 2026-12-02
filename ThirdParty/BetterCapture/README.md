# BetterCapture adaptation

Source project [jsattler/BetterCapture](https://github.com/jsattler/BetterCapture), revision `319a23d3552d97b21d189a13986d84283ae57bad`.

`CaptureConfiguration.swift` adapts the stream configuration in `BetterCapture/Service/CaptureEngine.swift` and pixel-size calculation in `BetterCapture/Service/CaptureSizeCalculator.swift`. The MIT license is included alongside this file and in the app's resources.

QingFiles supplies its own AppKit controls, region selection, scheduling, and recording lifecycle. It uses Apple's macOS 15 SCRecordingOutput to encode the configured screen, system audio, and microphone into an MP4. The rest of BetterCapture and its dependencies are outside this integration.
