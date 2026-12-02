import AppKit
import ScreenCaptureKit

private final class RecordingRegionWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

final class RecordingRegionView: NSView {
    var onSelection: ((CGRect?) -> Void)?
    private var origin: NSPoint?
    private var selection = CGRect.zero
    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) { origin = convert(event.locationInWindow, from: nil) }
    override func mouseDragged(with event: NSEvent) {
        guard let origin else { return }
        let point = convert(event.locationInWindow, from: nil)
        selection = CGRect(x: min(origin.x, point.x), y: min(origin.y, point.y),
                           width: abs(point.x - origin.x), height: abs(point.y - origin.y)).intersection(bounds)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard selection.width >= 16, selection.height >= 16 else { return }
        onSelection?(selection)
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onSelection?(nil) } else { super.keyDown(with: event) }
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.4).setFill()
        bounds.fill()
        NSColor.white.setStroke()
        let path = NSBezierPath(rect: selection)
        path.lineWidth = 2
        path.stroke()
        let text = "Drag to select an area · Escape to cancel"
        (text as NSString).draw(at: NSPoint(x: 24, y: bounds.height - 50),
                               withAttributes: [.foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 18, weight: .medium)])
    }
}

@available(macOS 15.0, *)
final class RecordingWindow: NSWindowController {
    let recorder = ScreenRecorder()
    var isBusy: Bool { recorder.isBusy }
    var onChange: (() -> Void)?
    var onStarted: (() -> Void)?
    var onSaved: ((URL) -> Void)?
    private let display = NSPopUpButton()
    private let area = NSPopUpButton()
    private let audio = NSPopUpButton()
    private let quality = NSPopUpButton()
    private let frameRate = NSPopUpButton()
    private let schedule = NSButton(checkboxWithTitle: "Start at", target: nil, action: nil)
    private let date = NSDatePicker()
    private let duration = NSTextField(string: "")
    private let folder = QingTheme.label("")
    private let message = NSTextField(wrappingLabelWithString: "Ready")
    private var start: NSButton!
    private var chooseFolder: NSButton!
    private var chooseRegion: NSButton!
    private var screens: [NSScreen] = []
    private var selectedRegion: CGRect?
    private var regionPanel: NSWindow?
    private var destination: URL
    private var statusItem: NSStatusItem?
    private var configurationControls: [NSControl] = []

    init(destination: URL) {
        self.destination = destination
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 440),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = "Screen Recording — QingFiles"
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = QingTheme.background
        super.init(window: panel)
        build()
        recorder.onChange = { [weak self] in self?.update() }
        recorder.onStarted = { [weak self] in
            self?.window?.orderOut(nil)
            self?.onStarted?()
        }
        recorder.onFinish = { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let url): onSaved?(url)
            case .failure(let error):
                message.stringValue = error.localizedDescription
                message.textColor = .systemRed
                window?.makeKeyAndOrderFront(nil)
            }
        }
        panel.center()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func build() {
        screens = NSScreen.screens
        display.addItems(withTitles: screens.map(\.localizedName))
        if let main = NSScreen.main, let index = screens.firstIndex(of: main) { display.selectItem(at: index) }
        display.target = self
        display.action = #selector(displayChanged)
        area.addItems(withTitles: ["Full screen", "Selected area"])
        area.target = self
        area.action = #selector(areaChanged)
        chooseRegion = QingTheme.button("Select Area…", symbol: "crop", target: self, action: #selector(selectRegion))
        audio.addItems(withTitles: RecordingOptions.Audio.allCases.map(\.title))
        quality.addItems(withTitles: RecordingOptions.Quality.allCases.map(\.title))
        quality.selectItem(at: 1)
        frameRate.addItems(withTitles: ["30 fps", "60 fps"])
        date.datePickerElements = [.yearMonthDay, .hourMinuteSecond]
        date.datePickerStyle = .textFieldAndStepper
        date.dateValue = Date().addingTimeInterval(60)
        schedule.target = self
        schedule.action = #selector(scheduleChanged)
        date.isEnabled = false
        duration.placeholderString = "Optional seconds, up to 86400"
        folder.lineBreakMode = .byTruncatingMiddle
        folder.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        folder.stringValue = destination.path
        chooseFolder = QingTheme.button("Choose…", symbol: "folder", target: self, action: #selector(selectFolder))
        let areaRow = NSStackView(views: [area, chooseRegion])
        let scheduleRow = NSStackView(views: [schedule, date])
        let folderRow = NSStackView(views: [folder, chooseFolder])
        let form = NSGridView(views: [
            [QingTheme.label("Display"), display],
            [QingTheme.label("Capture"), areaRow],
            [QingTheme.label("Audio"), audio],
            [QingTheme.label("Resolution"), quality],
            [QingTheme.label("Frame rate"), frameRate],
            [QingTheme.label("Schedule"), scheduleRow],
            [QingTheme.label("Stop after"), duration],
            [QingTheme.label("Save to"), folderRow]
        ])
        form.rowSpacing = 12
        form.columnSpacing = 12
        form.xPlacement = .fill
        form.column(at: 0).width = 85
        form.column(at: 0).xPlacement = .leading
        start = QingTheme.button("Start Recording", symbol: "record.circle", target: self, action: #selector(toggle))
        start.keyEquivalent = "\r"
        message.font = .systemFont(ofSize: 12)
        message.textColor = .secondaryLabelColor
        let content = panelContent(form: form)
        window?.contentView = content
        configurationControls = [display, area, chooseRegion, audio, quality, frameRate, schedule, date, duration, chooseFolder]
        update()
    }

    private func panelContent(form: NSView) -> NSView {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = QingTheme.background.cgColor
        let components: [NSView] = [form, message, start]
        for view in components { root.addSubview(view); view.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            form.topAnchor.constraint(equalTo: root.topAnchor, constant: 22),
            form.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            form.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            message.topAnchor.constraint(equalTo: form.bottomAnchor, constant: 16),
            message.leadingAnchor.constraint(equalTo: form.leadingAnchor),
            message.trailingAnchor.constraint(equalTo: form.trailingAnchor),
            message.bottomAnchor.constraint(lessThanOrEqualTo: start.topAnchor, constant: -12),
            start.trailingAnchor.constraint(equalTo: form.trailingAnchor),
            start.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18)
        ])
        return root
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(nil)
    }
    func stop() { recorder.stop() }

    @objc private func toggle(_ sender: Any?) {
        if isBusy { stop(); return }
        guard screens.indices.contains(display.indexOfSelectedItem),
              let number = screens[display.indexOfSelectedItem].deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return }
        do {
            var options = RecordingOptions()
            options.displayID = number.uint32Value
            options.audio = RecordingOptions.Audio(rawValue: audio.indexOfSelectedItem)!
            options.quality = RecordingOptions.Quality(rawValue: quality.indexOfSelectedItem)!
            options.framesPerSecond = frameRate.indexOfSelectedItem == 0 ? 30 : 60
            if area.indexOfSelectedItem == 1 {
                guard let selectedRegion else { selectRegion(nil); return }
                options.region = selectedRegion
            }
            if schedule.state == .on { options.startDate = date.dateValue }
            let seconds = duration.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !seconds.isEmpty {
                guard let value = Double(seconds) else { throw RecordingError.message("Enter a duration in seconds.") }
                options.duration = value
            }
            recorder.prepare(try options.validated(), destination: destination)
        } catch { message.stringValue = error.localizedDescription; message.textColor = .systemRed }
    }
    @objc private func displayChanged(_ sender: Any?) { selectedRegion = nil }
    @objc private func areaChanged(_ sender: Any?) { if area.indexOfSelectedItem == 1 { selectRegion(nil) } }
    @objc private func scheduleChanged(_ sender: Any?) { date.isEnabled = schedule.state == .on }

    @objc private func selectRegion(_ sender: Any?) {
        guard !isBusy, screens.indices.contains(display.indexOfSelectedItem), regionPanel == nil else { return }
        let screen = screens[display.indexOfSelectedItem]
        let overlay = RecordingRegionWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        overlay.level = .screenSaver
        overlay.backgroundColor = .clear
        overlay.isOpaque = false
        overlay.isReleasedWhenClosed = false
        let view = RecordingRegionView()
        view.onSelection = { [weak self, weak overlay] rect in
            overlay?.orderOut(nil)
            guard let self else { return }
            regionPanel = nil
            if let rect {
                // ScreenCaptureKit crops display-local points from the top-left.
                selectedRegion = CGRect(x: rect.minX, y: screen.frame.height - rect.maxY,
                                        width: rect.width, height: rect.height)
                area.selectItem(at: 1)
                message.stringValue = "Area · \(Int(rect.width)) × \(Int(rect.height)) points"
            }
            window?.makeKeyAndOrderFront(nil)
        }
        overlay.contentView = view
        regionPanel = overlay
        overlay.makeKeyAndOrderFront(nil)
        overlay.makeFirstResponder(view)
    }

    @objc private func selectFolder(_ sender: Any?) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = destination
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self, let url = panel.url else { return }
            destination = url
            folder.stringValue = url.path
        }
    }

    private func update() {
        let busy = isBusy
        configurationControls.forEach { $0.isEnabled = !busy }
        date.isEnabled = !busy && schedule.state == .on
        start.title = busy ? (recorder.state == .scheduled ? "Cancel Scheduled Recording" : "Stop Recording") : "Start Recording"
        start.isEnabled = ![.starting, .stopping].contains(recorder.state)
        message.stringValue = recorder.status
        message.textColor = .secondaryLabelColor
        if busy {
            if statusItem == nil {
                statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                statusItem?.button?.image = QingTheme.symbol("stop.circle.fill")
                statusItem?.button?.target = self
                statusItem?.button?.action = #selector(toggle)
            }
            statusItem?.button?.toolTip = recorder.status + " · Click to stop or cancel"
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
        onChange?()
    }
}
