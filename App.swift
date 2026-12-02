import AppKit
import Quartz

#if !QINGFILES_TESTING
@main
struct QingFilesMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = QingAppDelegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
#endif

final class QingAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private var window: FileBrowserWindow!
    private var root = NSView()
    private var sidebarStack = TopAlignedStackView()
    private var paneContainer = NSStackView()
    private var sidebarButtons: [SidebarButton] = []
    private var panes: [FilePane] = []
    private var activeIndex = 0
    private var layoutSwitch: NSSegmentedControl!
    private var paneModeButton: NSButton!
    private var copyAcrossButton: NSButton!
    private var moveAcrossButton: NSButton!
    private var connectButton: NSButton!
    private var recordingButton: NSButton!
    private var airDropButton: NSButton!
    private var recordingWindow: NSWindowController?
    private var airDropReceiving = false
    private let airDropReceiver = AirDropReceiver()
    private var sharingService: NSSharingService?
    private let selectionPreview = SelectionPreviewPane()
    private var hiddenButton: NSButton!
    private var statusLabel = QingTheme.label("Ready", size: 11, color: .secondaryLabelColor)
    private var activityIndicator = NSProgressIndicator()
    private let storageNameLabel = QingTheme.label("Storage", size: 11, weight: .semibold)
    private let storageUsageLabel = QingTheme.label("Reading disk capacity…", size: 11, color: .secondaryLabelColor)
    private let storageProgress = NSProgressIndicator()
    private var storageDirectory: URL?
    private var storageRequest = UUID()
    private var storageRefreshTimer: Timer?
    private var operationBusy = false
    private var clipboardCutChangeCount: Int?
    private var previewURLs: [URL] = []
    private var previewPanel: QLPreviewPanel?
    private var userFavorites: [String] = []
    private var remoteWorkspace: RemoteWorkspace?
    private var settingsWindow: SettingsWindow?
    private lazy var finderFolderOpening = FinderFolderOpening(canOpen: { [weak self] in
        guard let self, let window = self.window else { return false }
        return !self.operationBusy && window.attachedSheet == nil
    }, openFolder: { [weak self] folder in
        self?.revealExternalFiles([folder])
    })
    private var pendingOpenURLs: [URL] = []
    private var isPreview: Bool { argument("--preview") != nil }
    private var fourPanes = false
    private var rightPaneShowsPreview = true
    private var remoteConnected: Bool { remoteWorkspace?.isConnected == true }
    private var usesPairedLocalPanes: Bool { !remoteConnected && !showsSelectionPreview }
    private var showsSelectionPreview: Bool { !remoteConnected && !fourPanes && rightPaneShowsPreview }
    private var localMutationBusy: Bool { operationBusy || remoteWorkspace?.isBusy == true }
    private let worker = DispatchQueue(label: "local.qingfiles.operations", qos: .userInitiated)
    private var activePane: FilePane { panes[activeIndex] }
    private var otherPane: FilePane { panes[activeIndex ^ 1] }
    private var recordingBusy: Bool {
        if #available(macOS 15.0, *) { return (recordingWindow as? RecordingWindow)?.isBusy == true }
        return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .aqua)
        buildMenu()
        if !isPreview { userFavorites = UserDefaults.standard.stringArray(forKey: "favorites") ?? [] }
        createWindow()
        airDropReceiver.onReceive = { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let url):
                refreshAll()
                statusLabel.stringValue = "AirDrop received · \(url.lastPathComponent)"
                if activePane.currentDirectory.standardizedFileURL == url.deletingLastPathComponent().standardizedFileURL {
                    try? activePane.revealFiles([url])
                }
            case .failure(let error): showMessage("AirDrop destination", error.localizedDescription)
            }
        }
        airDropReceiver.onStop = { [weak self] in
            self?.airDropReceiving = false
            self?.airDropButton.contentTintColor = nil
            self?.airDropButton.toolTip = "AirDrop"
        }
        NSApp.servicesProvider = self
        storageRefreshTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            guard let self, self.window.isVisible else { return }
            self.refreshStorage()
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if !pendingOpenURLs.isEmpty {
            let urls = pendingOpenURLs
            pendingOpenURLs.removeAll()
            revealExternalFiles(urls)
        }
        if isPreview { schedulePreview() }
        else { finderFolderOpening.start() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard window != nil else {
            pendingOpenURLs.append(contentsOf: urls)
            return
        }
        revealExternalFiles(urls)
    }

    @objc func revealInQingFiles(_ pasteboard: NSPasteboard, userData: String?,
                                error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        do {
            let urls = try FileRevealService.fileURLs(from: pasteboard)
            application(NSApp, open: urls)
        } catch let serviceError {
            error.pointee = serviceError.localizedDescription as NSString
        }
    }

    private func revealExternalFiles(_ urls: [URL]) {
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        guard window.attachedSheet == nil else {
            statusLabel.stringValue = "Close the current dialog, then choose Open With QingFiles again."
            NSSound.beep()
            return
        }
        do { try activePane.revealFiles(urls) }
        catch { showMessage("Cannot Reveal Files", error.localizedDescription) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        if let pane = panes.first { updateSelectionPreview(from: pane) }
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if !operationBusy { refreshAll() }
        if !isPreview {
            finderFolderOpening.refresh()
            settingsWindow?.updateFinderFolderStatus()
            settingsWindow?.refreshSleepSetting()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if recordingBusy {
            showMessage("Recording in progress", "Stop the recording or cancel its schedule before quitting. Use the recording button in the toolbar or menu bar.")
            return .terminateCancel
        }
        if settingsWindow?.isChangingSleepSetting == true {
            showMessage("Power setting in progress", "Finish or cancel administrator approval before quitting QingFiles.")
            return .terminateCancel
        }
        if operationBusy || remoteWorkspace?.isBusy == true {
            showMessage("File operation in progress", "Wait for the current operation to finish before quitting.")
            return .terminateCancel
        }
        saveState()
        airDropReceiver.stop()
        selectionPreview.show(nil, includeHidden: false)
        storageRefreshTimer?.invalidate()
        return .terminateNow
    }

    func windowWillClose(_ notification: Notification) {
        selectionPreview.show(nil, includeHidden: false)
        saveState()
    }

    func windowDidResignKey(_ notification: Notification) {
        panes.forEach { $0.dismissPathEditor() }
    }

    private func saveState() {
        guard !isPreview else { return }
        UserDefaults.standard.set(panes.map { $0.currentDirectory.path }, forKey: "locations")
        UserDefaults.standard.set(fourPanes, forKey: "fourPanes")
        UserDefaults.standard.set(hiddenButton.state == .on, forKey: "showHidden")
    }

    private func argument(_ flag: String) -> String? {
        if let index = CommandLine.arguments.firstIndex(of: flag), CommandLine.arguments.indices.contains(index + 1) {
            return CommandLine.arguments[index + 1]
        }
        // A separately packaged QA copy can start fixtures through Launch Services.
        if flag == "--preview" { return Bundle.main.object(forInfoDictionaryKey: "QingPreviewPath") as? String }
        if flag == "--snapshot" { return Bundle.main.object(forInfoDictionaryKey: "QingSnapshotPath") as? String }
        return nil
    }

    private func createWindow() {
        window = FileBrowserWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 760), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        // Blank areas and some controls leave the field editor focused when clicked.
        window.onMouseDown = { [weak self] point in
            self?.panes.allSatisfy { $0.dismissEditors(clickAt: point) } ?? true
        }
        window.title = "QingFiles"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = QingTheme.background
        window.minSize = NSSize(width: 1180, height: 640)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        if !isPreview { window.setFrameAutosaveName("QingFiles.Main") }
        root.wantsLayer = true
        root.layer?.backgroundColor = QingTheme.background.cgColor
        window.contentView = root

        let header = makeHeader()
        root.addSubview(header)
        let sidebarScroll = NSScrollView()
        sidebarScroll.drawsBackground = false
        sidebarScroll.hasVerticalScroller = true
        sidebarScroll.autohidesScrollers = true
        sidebarStack.orientation = .vertical
        sidebarStack.alignment = .leading
        sidebarStack.spacing = 4
        sidebarStack.edgeInsets = NSEdgeInsets(top: 8, left: 14, bottom: 20, right: 14)
        sidebarStack.translatesAutoresizingMaskIntoConstraints = false
        sidebarScroll.documentView = sidebarStack
        root.addSubview(sidebarScroll)
        sidebarStack.widthAnchor.constraint(equalTo: sidebarScroll.widthAnchor).isActive = true
        paneContainer.orientation = .vertical
        paneContainer.alignment = .leading
        paneContainer.distribution = .fillEqually
        paneContainer.spacing = 1
        paneContainer.wantsLayer = true
        paneContainer.layer?.cornerRadius = QingTheme.panelRadius
        paneContainer.layer?.masksToBounds = true
        paneContainer.layer?.backgroundColor = QingTheme.hairline.cgColor
        root.addSubview(paneContainer)
        let footer = makeFooter()
        root.addSubview(footer)
        let storage = makeStorageSummary()
        root.addSubview(storage)
        for view in [header, sidebarScroll, paneContainer, storage, footer] { view.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor), header.leadingAnchor.constraint(equalTo: root.leadingAnchor), header.trailingAnchor.constraint(equalTo: root.trailingAnchor), header.heightAnchor.constraint(equalToConstant: 62),
            sidebarScroll.topAnchor.constraint(equalTo: header.bottomAnchor), sidebarScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor), sidebarScroll.widthAnchor.constraint(equalToConstant: 198), sidebarScroll.bottomAnchor.constraint(equalTo: footer.topAnchor),
            paneContainer.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 2), paneContainer.leadingAnchor.constraint(equalTo: sidebarScroll.trailingAnchor, constant: 4), paneContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16), paneContainer.bottomAnchor.constraint(equalTo: storage.topAnchor, constant: -10),
            storage.leadingAnchor.constraint(equalTo: paneContainer.leadingAnchor), storage.trailingAnchor.constraint(equalTo: paneContainer.trailingAnchor), storage.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8), storage.heightAnchor.constraint(equalToConstant: 60),
            footer.leadingAnchor.constraint(equalTo: paneContainer.leadingAnchor), footer.trailingAnchor.constraint(equalTo: paneContainer.trailingAnchor), footer.bottomAnchor.constraint(equalTo: root.bottomAnchor), footer.heightAnchor.constraint(equalToConstant: 30)
        ])
        let home = FileManager.default.homeDirectoryForCurrentUser
        let defaults = [home, home.appendingPathComponent("Downloads"), home.appendingPathComponent("Documents"), URL(fileURLWithPath: "/")]
        let saved = isPreview ? [] : (UserDefaults.standard.stringArray(forKey: "locations") ?? [])
        let fixture = argument("--preview").map { URL(fileURLWithPath: $0) }
        for index in 0..<4 {
            let candidate: URL
            if let fixture { candidate = fixture.appendingPathComponent(["Workspace", "Library", "Workspace/Climate Research", "Library/Paper Notes"][index]) }
            else if saved.indices.contains(index) { candidate = URL(fileURLWithPath: saved[index]) }
            else { candidate = defaults[index] }
            var isDirectory: ObjCBool = false
            let initial = FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory) && isDirectory.boolValue ? candidate : home
            let pane = FilePane(directory: initial, title: ["Left", "Right", "Bottom Left", "Bottom Right"][index])
            pane.onActivate = { [weak self] selected in self?.activate(selected) }
            pane.onDirectoryChanged = { [weak self] pane in
                self?.updateLocations()
                self?.saveState()
                self?.updateSelectionPreview(from: pane)
            }
            pane.onSelectionChanged = { [weak self] pane in
                self?.updateStatus()
                self?.updateSelectionPreview(from: pane)
            }
            pane.onAction = { [weak self] pane, action in self?.activate(pane); self?.handle(action) }
            pane.allowsInlineRename = { [weak self] in self?.localMutationBusy == false }
            pane.allowsFileDrop = { [weak self] in
                guard let self else { return false }
                return !self.localMutationBusy && self.window.attachedSheet == nil
            }
            pane.onFileDrop = { [weak self] sources, destination, mode in
                self?.transfer(sources, to: destination, mode: mode)
            }
            panes.append(pane)
            _ = pane.view
            pane.showsHidden = hiddenButton.state == .on
        }
        rebuildSidebar()
        fourPanes = !isPreview && UserDefaults.standard.bool(forKey: "fourPanes")
        layoutSwitch.selectedSegment = fourPanes ? 1 : 0
        rebuildPanes()
        activate(panes[0])
    }

    private func makeHeader() -> NSView {
        let header: NSView
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency { header = NSView() }
        else { let material = NSVisualEffectView(); material.material = .headerView; material.blendingMode = .behindWindow; header = material }
        let icon = NSImageView(image: QingTheme.symbol("rectangle.split.2x2.fill", size: 26) ?? NSImage())
        icon.contentTintColor = QingTheme.accent
        let title = QingTheme.label("QingFiles", size: 21, weight: .semibold)
        let subtitle = QingTheme.label("LOCAL & REMOTE", size: 9, weight: .semibold, color: .secondaryLabelColor)
        let titleStack = NSStackView(views: [title, subtitle])
        titleStack.orientation = .vertical; titleStack.alignment = .leading; titleStack.spacing = 1
        let brand = NSStackView(views: [icon, titleStack]); brand.spacing = 10
        header.addSubview(brand)
        layoutSwitch = NSSegmentedControl(labels: ["2 Panes", "4 Panes"], trackingMode: .selectOne, target: self, action: #selector(changeLayout))
        layoutSwitch.segmentStyle = .rounded
        layoutSwitch.setWidth(67, forSegment: 0); layoutSwitch.setWidth(67, forSegment: 1)
        paneModeButton = QingTheme.button("Two Folders", symbol: "folder", target: self, action: #selector(togglePaneMode))
        copyAcrossButton = QingTheme.button("Copy Across", symbol: "doc.on.doc", target: self, action: #selector(copyOtherAction))
        moveAcrossButton = QingTheme.button("Move", symbol: "arrow.right.square", target: self, action: #selector(moveOtherAction))
        moveAcrossButton.toolTip = "Move selected items to the folder in the paired pane"
        hiddenButton = QingTheme.button("Hidden", symbol: "eye.slash", target: self, action: #selector(toggleHidden))
        hiddenButton.setButtonType(.toggle)
        hiddenButton.state = !isPreview && UserDefaults.standard.bool(forKey: "showHidden") ? .on : .off
        hiddenButton.toolTip = "Show or hide hidden items · ⌘⇧."
        connectButton = QingTheme.button("Connect", symbol: "network", target: self, action: #selector(connectionsAction))
        connectButton.contentTintColor = QingTheme.accent
        let refresh = QingTheme.button("", symbol: "arrow.clockwise", target: self, action: #selector(refreshAction))
        refresh.toolTip = "Refresh the current folder · ⌘R"
        recordingButton = QingTheme.button("", symbol: "record.circle", target: self, action: #selector(recordingAction))
        recordingButton.toolTip = "Screen recording"
        recordingButton.setAccessibilityLabel("Screen recording")
        airDropButton = QingTheme.button("", symbol: "airdrop", target: self, action: #selector(airDropAction))
        airDropButton.toolTip = "AirDrop"
        airDropButton.setAccessibilityLabel("AirDrop")
        let toolbar = NSStackView(views: [layoutSwitch, paneModeButton, copyAcrossButton, moveAcrossButton, hiddenButton,
                                         recordingButton, airDropButton, connectButton, refresh])
        toolbar.spacing = 8
        header.addSubview(toolbar)
        brand.translatesAutoresizingMaskIntoConstraints = false
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([brand.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 22), brand.centerYAnchor.constraint(equalTo: header.centerYAnchor, constant: -2), toolbar.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -16), toolbar.centerYAnchor.constraint(equalTo: header.centerYAnchor), toolbar.leadingAnchor.constraint(greaterThanOrEqualTo: brand.trailingAnchor, constant: 20)])
        return header
    }

    private func makeFooter() -> NSView {
        let footer = NSView()
        activityIndicator.style = .spinning; activityIndicator.controlSize = .small; activityIndicator.isDisplayedWhenStopped = false
        let stack = NSStackView(views: [activityIndicator, statusLabel]); stack.spacing = 6
        footer.addSubview(stack); stack.translatesAutoresizingMaskIntoConstraints = false
        let hint = QingTheme.label("Space to preview  ·  ⌘L to edit path", size: 10, color: .tertiaryLabelColor)
        footer.addSubview(hint); hint.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: footer.leadingAnchor), stack.centerYAnchor.constraint(equalTo: footer.centerYAnchor), hint.trailingAnchor.constraint(equalTo: footer.trailingAnchor), hint.centerYAnchor.constraint(equalTo: footer.centerYAnchor), stack.trailingAnchor.constraint(lessThanOrEqualTo: hint.leadingAnchor, constant: -12)])
        return footer
    }

    private func makeStorageSummary() -> NSView {
        let summary = NSView()
        summary.wantsLayer = true
        summary.layer?.backgroundColor = QingTheme.surface.cgColor
        summary.layer?.cornerRadius = 12
        storageNameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        storageUsageLabel.alignment = .right
        storageUsageLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        storageProgress.style = .bar
        storageProgress.controlSize = .small
        storageProgress.isIndeterminate = false
        storageProgress.minValue = 0
        storageProgress.maxValue = 1
        storageProgress.isHidden = true
        storageProgress.setAccessibilityLabel("Disk storage used")
        for view in [storageNameLabel, storageUsageLabel, storageProgress] {
            summary.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            storageNameLabel.leadingAnchor.constraint(equalTo: summary.leadingAnchor, constant: 16),
            storageNameLabel.topAnchor.constraint(equalTo: summary.topAnchor, constant: 12),
            storageUsageLabel.trailingAnchor.constraint(equalTo: summary.trailingAnchor, constant: -16),
            storageUsageLabel.centerYAnchor.constraint(equalTo: storageNameLabel.centerYAnchor),
            storageNameLabel.trailingAnchor.constraint(lessThanOrEqualTo: storageUsageLabel.leadingAnchor, constant: -16),
            storageProgress.leadingAnchor.constraint(equalTo: storageNameLabel.leadingAnchor),
            storageProgress.trailingAnchor.constraint(equalTo: storageUsageLabel.trailingAnchor),
            storageProgress.topAnchor.constraint(equalTo: storageNameLabel.bottomAnchor, constant: 10),
            storageProgress.heightAnchor.constraint(equalToConstant: 6)
        ])
        return summary
    }

    private func refreshStorage() {
        guard !panes.isEmpty else { return }
        let directory = activePane.currentDirectory
        let request = UUID()
        storageRequest = request
        if storageDirectory != directory {
            storageDirectory = directory
            storageNameLabel.stringValue = "Storage"
            storageUsageLabel.stringValue = "Reading disk capacity…"
            storageUsageLabel.toolTip = nil
            storageProgress.isHidden = true
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = Result { try FileService.volumeStorage(for: directory) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.storageRequest == request else { return }
                switch result {
                case .success(let storage):
                    self.storageNameLabel.stringValue = "Storage · \(storage.name)"
                    let used = ByteCountFormatter.string(fromByteCount: storage.used, countStyle: .decimal)
                    let total = ByteCountFormatter.string(fromByteCount: storage.total, countStyle: .decimal)
                    let available = ByteCountFormatter.string(fromByteCount: storage.available, countStyle: .decimal)
                    self.storageUsageLabel.stringValue = "\(used) used of \(total) · \(available) available"
                    self.storageUsageLabel.toolTip = self.storageUsageLabel.stringValue
                    self.storageProgress.doubleValue = storage.usedFraction
                    self.storageProgress.isHidden = false
                    self.storageProgress.toolTip = self.storageUsageLabel.stringValue
                    self.storageProgress.setAccessibilityValueDescription(self.storageUsageLabel.stringValue)
                case .failure(let error):
                    self.storageNameLabel.stringValue = "Storage"
                    self.storageUsageLabel.stringValue = "Storage unavailable for this location"
                    self.storageProgress.isHidden = true
                    self.storageUsageLabel.toolTip = error.localizedDescription
                }
                self.storageNameLabel.toolTip = directory.path
            }
        }
    }

    private func rebuildSidebar() {
        sidebarStack.arrangedSubviews.forEach { sidebarStack.removeArrangedSubview($0); $0.removeFromSuperview() }
        sidebarButtons.removeAll()
        func section(_ text: String) {
            let label = QingTheme.label(text, size: 10, weight: .semibold, color: .secondaryLabelColor)
            let spacer = NSView(); spacer.translatesAutoresizingMaskIntoConstraints = false; spacer.heightAnchor.constraint(equalToConstant: 12).isActive = true
            sidebarStack.addArrangedSubview(spacer); sidebarStack.addArrangedSubview(label)
            sidebarStack.setCustomSpacing(8, after: label)
        }
        func location(_ title: String, _ symbol: String, _ url: URL, custom: Bool = false) {
            let button = SidebarButton(frame: .zero)
            button.title = "  " + title
            button.image = QingTheme.symbol(symbol)
            button.location = url; button.target = self; button.action = #selector(sidebarClick(_:))
            button.toolTip = url.path
            if custom {
                let menu = NSMenu()
                let item = NSMenuItem(title: "Remove Favorite", action: #selector(removeFavorite(_:)), keyEquivalent: "")
                item.target = self; item.representedObject = url.path; menu.addItem(item); button.menu = menu
            }
            sidebarStack.addArrangedSubview(button)
            button.widthAnchor.constraint(equalTo: sidebarStack.widthAnchor, constant: -28).isActive = true
            sidebarButtons.append(button)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        section("Locations")
        location("Home", "house", home)
        location("Desktop", "desktopcomputer", home.appendingPathComponent("Desktop"))
        location("Documents", "doc.text", home.appendingPathComponent("Documents"))
        location("Downloads", "arrow.down.circle", home.appendingPathComponent("Downloads"))
        location("Applications", "square.grid.2x2", URL(fileURLWithPath: "/Applications"))
        section("Devices & System")
        location("Root  /", "internaldrive", URL(fileURLWithPath: "/"))
        location("Volumes", "externaldrive", URL(fileURLWithPath: "/Volumes"))
        location("User Library", "books.vertical", home.appendingPathComponent("Library"))
        section("Favorites")
        if isPreview, let fixture = argument("--preview"), userFavorites.isEmpty {
            location("Workspace", "folder", URL(fileURLWithPath: fixture).appendingPathComponent("Workspace"))
            location("Library", "folder", URL(fileURLWithPath: fixture).appendingPathComponent("Library"))
        } else if userFavorites.isEmpty {
            let label = QingTheme.label("Select an item, then Add to Favorites", size: 10, color: .tertiaryLabelColor)
            label.maximumNumberOfLines = 2; sidebarStack.addArrangedSubview(label)
            label.widthAnchor.constraint(equalToConstant: 170).isActive = true
        } else {
            for path in userFavorites {
                let url = URL(fileURLWithPath: path)
                let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                location(url.lastPathComponent.isEmpty ? "/" : url.lastPathComponent, isDirectory ? "folder" : "doc", url, custom: true)
            }
        }
        updateLocations()
    }

    private func rebuildPanes() {
        panes.forEach { $0.view.removeFromSuperview() }
        selectionPreview.removeFromSuperview()
        remoteWorkspace?.remoteView.removeFromSuperview()
        paneContainer.arrangedSubviews.forEach { paneContainer.removeArrangedSubview($0); $0.removeFromSuperview() }
        let remote = remoteConnected ? remoteWorkspace?.remoteView : nil
        let showsFourPanes = fourPanes && !remoteConnected
        for rowIndex in 0..<(showsFourPanes ? 2 : 1) {
            let right = remote ?? (showsSelectionPreview ? selectionPreview : panes[rowIndex * 2 + 1].view)
            let row = NSStackView(views: [panes[rowIndex * 2].view, right])
            row.orientation = .horizontal; row.distribution = .fillEqually; row.alignment = .height; row.spacing = 1
            paneContainer.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: paneContainer.widthAnchor).isActive = true
        }
        if !usesPairedLocalPanes || (!showsFourPanes && activeIndex >= 2) { activeIndex = 0 }
        activate(panes[activeIndex])
        layoutSwitch.selectedSegment = showsFourPanes ? 1 : 0
        layoutSwitch.isEnabled = !remoteConnected
        connectButton.title = remoteConnected ? "Disconnect" : "Connect"
        connectButton.image = QingTheme.symbol(remoteConnected ? "eject" : "network")
        paneModeButton.isHidden = showsFourPanes || remoteConnected
        paneModeButton.title = showsSelectionPreview ? "Two Folders" : "Preview Pane"
        paneModeButton.image = QingTheme.symbol(showsSelectionPreview ? "folder" : "eye")
        paneModeButton.toolTip = showsSelectionPreview ? "Browse folders in both panes" : "Show a preview of the left pane’s selection"
        copyAcrossButton.isHidden = remoteConnected
        moveAcrossButton.isHidden = remoteConnected
        copyAcrossButton.isEnabled = usesPairedLocalPanes
        moveAcrossButton.isEnabled = usesPairedLocalPanes
        if showsSelectionPreview { updateSelectionPreview(from: panes[0]) }
        else { selectionPreview.show(nil, includeHidden: false) }
    }

    private func activate(_ pane: FilePane) {
        guard let index = panes.firstIndex(where: { $0 === pane }) else { return }
        guard usesPairedLocalPanes || index == 0 else { return }
        activeIndex = index
        for (i, pane) in panes.enumerated() { pane.isActive = i == index }
        updateLocations(); updateStatus()
    }

    private func updateLocations() {
        guard !panes.isEmpty else { return }
        for button in sidebarButtons { button.selectedLocation = button.location?.standardizedFileURL == activePane.currentDirectory.standardizedFileURL }
        window?.representedURL = activePane.currentDirectory
        refreshStorage()
        if airDropReceiving {
            airDropReceiver.updateDestination(activePane.currentDirectory)
            airDropButton.toolTip = "AirDrop receiving into \(activePane.currentDirectory.path)"
        }
    }

    private func updateStatus() {
        guard !panes.isEmpty, !operationBusy else { return }
        let count = activePane.selectedURLs.count
        if !usesPairedLocalPanes { statusLabel.stringValue = count > 0 ? "\(count) selected" : "Local workspace" }
        else { statusLabel.stringValue = count > 0 ? "\(count) selected · Paired destination: \(otherPane.currentDirectory.lastPathComponent)" : "Local workspace · Click a pane to start browsing" }
    }

    private func updateSelectionPreview(from pane: FilePane, refresh: Bool = false) {
        guard showsSelectionPreview, pane === panes.first else { return }
        selectionPreview.show(pane.selectedURLs.first, includeHidden: pane.showsHidden, refresh: refresh)
    }

    @objc private func connectionsAction(_ sender: Any?) {
        if remoteWorkspace == nil {
            let workspace = RemoteWorkspace(local: panes[0])
            workspace.canTransfer = { [weak self] in self?.operationBusy == false }
            workspace.onConnectionChanged = { [weak self] in
                guard let self else { return }
                self.window.makeFirstResponder(nil)
                self.rebuildPanes()
                self.window.makeKeyAndOrderFront(nil)
            }
            remoteWorkspace = workspace
        }
        guard let remoteWorkspace else { return }
        if remoteWorkspace.isConnected {
            guard !remoteWorkspace.isBusy else { NSSound.beep(); return }
            remoteWorkspace.disconnect()
        } else {
            remoteWorkspace.showConnectionForm(over: window)
        }
    }

    @objc private func recordingAction(_ sender: Any?) {
        guard #available(macOS 15.0, *) else {
            showMessage("Screen recording", "Integrated recording requires macOS 15 or later.")
            return
        }
        if recordingWindow == nil {
            let panel = RecordingWindow(destination: activePane.currentDirectory)
            panel.onChange = { [weak self, weak panel] in
                self?.recordingButton.image = QingTheme.symbol(panel?.isBusy == true ? "stop.circle.fill" : "record.circle")
                self?.recordingButton.toolTip = panel?.isBusy == true ? "Stop or cancel screen recording" : "Screen recording"
            }
            panel.onSaved = { [weak self] url in
                guard let self else { return }
                refreshAll()
                statusLabel.stringValue = "Recording saved · \(url.lastPathComponent)"
            }
            recordingWindow = panel
        }
        if let panel = recordingWindow as? RecordingWindow, panel.isBusy { panel.stop() }
        else { recordingWindow?.showWindow(nil) }
    }

    @objc private func airDropAction(_ sender: NSButton) {
        let menu = NSMenu()
        let receive = NSMenuItem(title: airDropReceiving ? "Stop Receiving into QingFiles" : "Receive into Current Folder",
                                 action: #selector(toggleAirDropReceive), keyEquivalent: "")
        receive.target = self
        receive.state = airDropReceiving ? .on : .off
        menu.addItem(receive)
        let send = NSMenuItem(title: "Send Selected Items…", action: #selector(sendAirDrop), keyEquivalent: "")
        send.target = self
        send.isEnabled = !activePane.selectedURLs.isEmpty
        menu.addItem(send)
        menu.addItem(.separator())
        let system = NSMenuItem(title: "Open AirDrop", action: #selector(openSystemAirDrop), keyEquivalent: "")
        system.target = self
        menu.addItem(system)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
    }

    @objc private func toggleAirDropReceive(_ sender: Any?) {
        if airDropReceiving {
            airDropReceiver.stop()
            airDropReceiving = false
            airDropButton.contentTintColor = nil
            airDropButton.toolTip = "AirDrop"
            statusLabel.stringValue = "AirDrop folder routing stopped."
        } else {
            do {
                try airDropReceiver.start(destination: activePane.currentDirectory)
                airDropReceiving = true
                airDropButton.contentTintColor = QingTheme.accent
                airDropButton.toolTip = "AirDrop receiving into \(activePane.currentDirectory.path)"
                statusLabel.stringValue = "AirDrop → \(activePane.currentDirectory.path)"
            } catch { showMessage("Cannot Receive into This Folder", error.localizedDescription) }
        }
    }

    @objc private func sendAirDrop(_ sender: Any?) {
        let files = activePane.selectedURLs
        guard !files.isEmpty, let service = NSSharingService(named: .sendViaAirDrop),
              service.canPerform(withItems: files) else { return }
        sharingService = service
        service.perform(withItems: files)
    }

    @objc private func openSystemAirDrop(_ sender: Any?) {
        let url = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app/Contents/Applications/AirDrop.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    @objc private func sidebarClick(_ sender: SidebarButton) {
        guard let url = sender.location else { return }
        do { try activePane.revealFiles([url]) }
        catch { showMessage("Cannot Open Favorite", error.localizedDescription) }
    }
    @objc private func changeLayout(_ sender: Any?) {
        guard !remoteConnected else { return }
        fourPanes = layoutSwitch.selectedSegment == 1
        rebuildPanes()
        saveState()
    }
    @objc private func togglePaneMode(_ sender: Any?) {
        guard !remoteConnected, !fourPanes, window.makeFirstResponder(nil) else { return }
        rightPaneShowsPreview.toggle()
        rebuildPanes()
    }
    @objc private func toggleHidden(_ sender: Any?) {
        if !(sender is NSButton) { hiddenButton.state = hiddenButton.state == .on ? .off : .on }
        panes.forEach { $0.showsHidden = hiddenButton.state == .on }; saveState()
    }
    @objc private func refreshAction(_ sender: Any?) {
        updateSelectionPreview(from: activePane, refresh: true)
        activePane.refresh()
        refreshStorage()
    }
    @objc private func focusPathAction(_ sender: Any?) { activePane.focusPath() }
    @objc private func focusSearchAction(_ sender: Any?) { activePane.focusSearch() }
    @objc private func rootAction(_ sender: Any?) { activePane.navigate(to: URL(fileURLWithPath: "/")) }
    @objc private func homeAction(_ sender: Any?) { activePane.navigate(to: FileManager.default.homeDirectoryForCurrentUser) }
    @objc private func backAction(_ sender: Any?) { activePane.goBack() }
    @objc private func forwardAction(_ sender: Any?) { activePane.goForward() }
    @objc private func upAction(_ sender: Any?) { activePane.goUp() }
    @objc private func newFolderAction(_ sender: Any?) { handle("newFolder") }
    @objc private func renameAction(_ sender: Any?) { handle("rename") }
    @objc private func trashAction(_ sender: Any?) { handle("trash") }
    @objc private func previewAction(_ sender: Any?) { handle("preview") }
    @objc private func openAction(_ sender: Any?) { handle("open") }
    @objc private func copyOtherAction(_ sender: Any?) { handle("copyToOther") }
    @objc private func moveOtherAction(_ sender: Any?) { handle("moveToOther") }
    @objc private func copyPathAction(_ sender: Any?) { handle("copyPath") }
    @objc private func favoriteAction(_ sender: Any?) { handle("favorite") }
    @objc func copy(_ sender: Any?) { handle("copy") }
    @objc func cut(_ sender: Any?) { handle("cut") }
    @objc func paste(_ sender: Any?) { handle("paste") }
    @objc private func pasteMove(_ sender: Any?) { handle("pasteMove") }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(settingsAction) { return true }
        guard !panes.isEmpty else { return false }
        if let keyWindow = NSApp.keyWindow, keyWindow !== window { return false }
        if window.attachedSheet != nil { return false }
        if menuItem.action == #selector(favoriteAction), activePane.isLoading { return false }
        if menuItem.action == #selector(connectionsAction) {
            menuItem.title = remoteConnected ? "Disconnect from Server" : "Connect to Server…"
            return remoteWorkspace?.isBusy != true
        }
        if menuItem.action == #selector(togglePaneMode) { return !remoteConnected && !fourPanes }
        if !usesPairedLocalPanes, menuItem.action == #selector(copyOtherAction) || menuItem.action == #selector(moveOtherAction) { return false }
        let fileActions: [Selector] = [#selector(trashAction), #selector(renameAction), #selector(pasteMove), #selector(copyOtherAction), #selector(moveOtherAction), #selector(openAction), #selector(previewAction)]
        if remoteWorkspace?.hasFocus == true, let action = menuItem.action,
           (fileActions + [#selector(newFolderAction), #selector(copyPathAction), #selector(favoriteAction)]).contains(action) { return false }
        if let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
           let action = menuItem.action, fileActions.contains(action) { return false }
        let mutations: [Selector] = [#selector(trashAction), #selector(renameAction), #selector(pasteMove), #selector(copyOtherAction), #selector(moveOtherAction), #selector(newFolderAction)]
        if localMutationBusy, let action = menuItem.action, mutations.contains(action) { return false }
        let needsSelection: [Selector] = [#selector(trashAction), #selector(renameAction), #selector(copyOtherAction), #selector(moveOtherAction), #selector(openAction), #selector(previewAction)]
        if let action = menuItem.action, needsSelection.contains(action), activePane.selectedURLs.isEmpty { return false }
        if menuItem.action == #selector(renameAction) { return activePane.selectedURLs.count == 1 }
        return true
    }

    private func handle(_ action: String) {
        guard window.attachedSheet == nil, NSApp.keyWindow === window, remoteWorkspace?.hasFocus != true else { return }
        if action.hasPrefix("newItem:"), let kind = NewItemKind(rawValue: String(action.dropFirst(8))) {
            createBlankItem(kind)
            return
        }
        let selected = activePane.selectedURLs
        switch action {
        case "open":
            guard let url = selected.first else { NSSound.beep(); return }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue, !NSWorkspace.shared.isFilePackage(atPath: url.path) { activePane.navigate(to: url) }
            else { NSWorkspace.shared.open(url) }
        case "preview": showPreview(selected)
        case "copy", "cut":
            guard !selected.isEmpty else { NSSound.beep(); return }
            let board = NSPasteboard.general
            board.clearContents(); board.writeObjects(selected.map { $0 as NSURL })
            clipboardCutChangeCount = action == "cut" ? board.changeCount : nil
            statusLabel.stringValue = action == "cut" ? "Ready to move \(selected.count) item(s). Press ⌘V in the destination." : "Copied \(selected.count) item(s). Press ⌘V in the destination."
        case "paste": pasteFiles(forceMove: false)
        case "pasteMove": pasteFiles(forceMove: true)
        case "copyToOther", "moveToOther":
            guard !remoteConnected else { return }
            guard usesPairedLocalPanes else {
                statusLabel.stringValue = "Choose Two Folders to show the destination pane."
                return
            }
            guard !selected.isEmpty else { NSSound.beep(); return }
            transfer(selected, to: otherPane.currentDirectory, mode: action == "copyToOther" ? .copy : .move)
        case "copyPath":
            let paths = (selected.isEmpty ? [activePane.currentDirectory] : selected).map(\.path).joined(separator: "\n")
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(paths, forType: .string)
            clipboardCutChangeCount = nil; statusLabel.stringValue = "Path copied"
        case "newFolder":
            guard !localMutationBusy else { NSSound.beep(); return }
            let parent = activePane.currentDirectory
            askName(title: "New Folder", message: "Location: \(parent.path)", value: "Untitled Folder") { [weak self] name in
                do { _ = try FileService.createDirectory(named: name, in: parent); self?.refreshAll() }
                catch { self?.showMessage("Cannot Create Folder", error.localizedDescription) }
            }
        case "rename":
            guard !localMutationBusy, selected.count == 1, let source = selected.first else { NSSound.beep(); return }
            askName(title: "Rename", message: source.lastPathComponent, value: source.lastPathComponent) { [weak self] name in
                do { _ = try FileService.rename(source, to: name); self?.refreshAll() }
                catch { self?.showMessage("Cannot Rename Item", error.localizedDescription) }
            }
        case "trash":
            guard !localMutationBusy, !selected.isEmpty else { NSSound.beep(); return }
            let alert = NSAlert(); alert.messageText = "Move \(selected.count) item(s) to Trash?"
            alert.informativeText = selected.prefix(8).map(\.lastPathComponent).joined(separator: "\n") + (selected.count > 8 ? "\n…" : "") + "\n\nItems can be restored from Trash in Finder."
            alert.addButton(withTitle: "Move to Trash"); alert.addButton(withTitle: "Cancel")
            alert.beginSheetModal(for: window) { [weak self] response in
                if response == .alertFirstButtonReturn { self?.runOperation("Moving to Trash…") { FileService.trash(selected) } }
            }
        case "favorite":
            guard !activePane.isLoading else { NSSound.beep(); return }
            let favorites = selected.isEmpty ? [activePane.currentDirectory] : selected
            for url in favorites {
                let path = url.standardizedFileURL.path
                if !userFavorites.contains(path) { userFavorites.append(path) }
            }
            if !isPreview { UserDefaults.standard.set(userFavorites, forKey: "favorites") }
            rebuildSidebar(); statusLabel.stringValue = "Added \(favorites.count) item(s) to Favorites"
        case "terminal":
            guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return }
            NSWorkspace.shared.open([activePane.currentDirectory], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
        default: break
        }
    }

    private func createBlankItem(_ kind: NewItemKind) {
        guard !localMutationBusy else { NSSound.beep(); return }
        let pane = activePane
        let parent = pane.currentDirectory
        guard window.makeFirstResponder(nil) else { return }
        activate(pane)
        guard let resources = Bundle.main.resourceURL?.appendingPathComponent("BlankDocuments") else { return }
        operationBusy = true
        statusLabel.stringValue = "Creating \(kind.title)…"
        activityIndicator.startAnimation(nil)
        worker.async { [weak self, weak pane] in
            let result = Result { try FileService.createBlank(kind, in: parent, resources: resources) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.operationBusy = false
                self.activityIndicator.stopAnimation(nil)
                self.refreshStorage()
                switch result {
                case .success(let url): pane?.revealCreatedItem(url)
                case .failure(let error): self.showMessage("Cannot Create Item", error.localizedDescription)
                }
            }
        }
    }

    private func pasteFiles(forceMove: Bool) {
        let board = NSPasteboard.general
        guard let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { NSSound.beep(); return }
        let moving = forceMove || clipboardCutChangeCount == board.changeCount
        transfer(urls, to: activePane.currentDirectory, mode: moving ? .move : .copy, clipboard: moving)
    }

    private func transfer(_ sources: [URL], to destination: URL, mode: FileTransferMode, clipboard: Bool = false) {
        let moving = mode == .move
        let originalBoardCount = NSPasteboard.general.changeCount
        runOperation("\(moving ? "Moving" : "Copying") \(sources.count) item(s) → \(destination.lastPathComponent)…", completion: { [weak self] report in
            guard clipboard, NSPasteboard.general.changeCount == originalBoardCount else { return }
            let board = NSPasteboard.general
            board.clearContents()
            if !report.failures.isEmpty {
                board.writeObjects(report.failures.map { $0.source as NSURL }); self?.clipboardCutChangeCount = board.changeCount
            } else { self?.clipboardCutChangeCount = nil }
        }) { FileService.transfer(sources, to: destination, mode: mode) }
    }

    private func runOperation(_ message: String, completion: ((FileOperationReport) -> Void)? = nil, work: @escaping () -> FileOperationReport) {
        guard !localMutationBusy else { NSSound.beep(); return }
        operationBusy = true; statusLabel.stringValue = message; activityIndicator.startAnimation(nil)
        worker.async { [weak self] in
            let report = work()
            DispatchQueue.main.async {
                guard let self else { return }
                self.operationBusy = false; self.activityIndicator.stopAnimation(nil)
                completion?(report); self.refreshAll()
                self.statusLabel.stringValue = "Completed \(report.succeeded.count) item(s)" + (report.failures.isEmpty ? "" : " · \(report.failures.count) failed")
                if !report.failures.isEmpty {
                    let detail = report.failures.prefix(12).map { "\($0.source.lastPathComponent): \($0.message)" }.joined(separator: "\n\n")
                    self.showMessage("Some items could not be processed", detail + (report.failures.count > 12 ? "\n\n\(report.failures.count - 12) additional item(s) failed." : ""))
                }
            }
        }
    }

    private func refreshAll() { panes.forEach { $0.refresh() }; refreshStorage() }
    private func askName(title: String, message: String, value: String, completion: @escaping (String) -> Void) {
        let alert = NSAlert(); alert.messageText = title; alert.informativeText = message
        let field = NSTextField(string: value); field.frame = NSRect(x: 0, y: 0, width: 380, height: 26)
        alert.accessoryView = field; alert.addButton(withTitle: "OK"); alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { response in if response == .alertFirstButtonReturn { completion(field.stringValue) } }
    }
    private func showMessage(_ title: String, _ message: String) {
        let alert = NSAlert(); alert.messageText = title; alert.informativeText = message; alert.addButton(withTitle: "OK")
        alert.beginSheetModal(for: window)
    }
    @objc private func removeFavorite(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        userFavorites.removeAll { $0 == path }
        if !isPreview { UserDefaults.standard.set(userFavorites, forKey: "favorites") }
        rebuildSidebar()
    }

    private func showPreview(_ urls: [URL]) {
        guard !urls.isEmpty else { NSSound.beep(); return }
        if previewPanel?.isVisible == true { previewPanel?.orderOut(nil); return }
        previewURLs = urls
        previewPanel = QLPreviewPanel.shared()
        previewPanel?.makeKeyAndOrderFront(nil)
        previewPanel?.updateController()
        if previewPanel?.currentController as AnyObject? === self { previewPanel?.reloadData() }
    }
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = self; panel.delegate = self }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = nil; panel.delegate = nil }
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewURLs.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! { previewURLs[index] as NSURL }

    private func buildMenu() {
        let menu = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem(); item.title = title
            let sub = NSMenu(title: title); item.submenu = sub; menu.addItem(item); return sub
        }
        func item(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "", _ flags: NSEvent.ModifierFlags = [.command], responder: Bool = false) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key); item.keyEquivalentModifierMask = flags
            item.target = responder ? nil : self; menu.addItem(item)
        }
        let app = submenu("QingFiles")
        item(app, "About QingFiles", #selector(aboutAction))
        item(app, "Settings…", #selector(settingsAction), ",")
        app.addItem(.separator())
        let quit = NSMenuItem(title: "Quit QingFiles", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"); quit.target = NSApp; app.addItem(quit)
        let file = submenu("File")
        item(file, "Open", #selector(openAction), "o")
        item(file, "Quick Look", #selector(previewAction), "y")
        item(file, "New Folder…", #selector(newFolderAction), "n", [.command, .shift])
        item(file, "Rename…", #selector(renameAction), "r", [.command, .shift])
        file.addItem(.separator())
        item(file, "Copy Across", #selector(copyOtherAction), "c", [.command, .option])
        item(file, "Move Across", #selector(moveOtherAction), "m", [.command, .option])
        item(file, "Move to Trash…", #selector(trashAction), "\u{8}")
        let edit = submenu("Edit")
        item(edit, "Cut", #selector(cut(_:)), "x", responder: true)
        item(edit, "Copy", #selector(copy(_:)), "c", responder: true)
        item(edit, "Paste", #selector(paste(_:)), "v", responder: true)
        item(edit, "Move Pasted Files", #selector(pasteMove), "v", [.command, .option])
        item(edit, "Select All", #selector(NSText.selectAll(_:)), "a", responder: true)
        edit.addItem(.separator())
        item(edit, "Copy Path", #selector(copyPathAction), "c", [.command, .shift])
        let view = submenu("View")
        item(view, "Toggle Right Preview Pane", #selector(togglePaneMode))
        item(view, "Show/Hide Hidden Items", #selector(toggleHidden), ".", [.command, .shift])
        item(view, "Refresh", #selector(refreshAction), "r")
        item(view, "Search Current Folder", #selector(focusSearchAction), "f")
        let connections = submenu("Connections")
        item(connections, "Connect to Server…", #selector(connectionsAction), "k", [.command, .shift])
        let go = submenu("Go")
        item(go, "Edit Path", #selector(focusPathAction), "l")
        item(go, "Root", #selector(rootAction), "/", [.command, .shift])
        item(go, "Home", #selector(homeAction), "h", [.command, .shift])
        item(go, "Parent Folder", #selector(upAction), String(UnicodeScalar(NSUpArrowFunctionKey)!), [.command])
        item(go, "Back", #selector(backAction), "[")
        item(go, "Forward", #selector(forwardAction), "]")
        item(go, "Add to Favorites", #selector(favoriteAction), "d")
        let win = submenu("Window")
        let close = NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"); win.addItem(close)
        let min = NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"); win.addItem(min)
        NSApp.windowsMenu = win
        NSApp.mainMenu = menu
    }
    @objc private func aboutAction(_ sender: Any?) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.3.0"
        showMessage("QingFiles \(version)", "A free native file manager for macOS.\n\nTwo or four panes, path navigation, hidden files, and Quick Look.\n\nBuilt with Swift and AppKit. No third-party dependencies. File operations run locally.\nSource code is available under the MIT License.")
    }

    @objc private func settingsAction(_ sender: Any?) {
        if settingsWindow == nil { settingsWindow = SettingsWindow(finderFolderOpening: finderFolderOpening) }
        settingsWindow?.showWindow(sender)
    }

    // Only used by the build's UI smoke test; it renders the real AppKit views.
    private func schedulePreview() {
        guard let output = argument("--snapshot") else { return }
        afterPanesLoad { [weak self] in
            guard let self else { return }
            self.window.makeFirstResponder(nil)
            self.saveSnapshot(output)
            self.layoutSwitch.selectedSegment = 1; self.changeLayout(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                self.saveSnapshot((output as NSString).deletingPathExtension + "-four.png")
                if let fixture = self.argument("--preview") {
                    self.showPreview([URL(fileURLWithPath: fixture).appendingPathComponent("Workspace/README.md")])
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    let previewOK = self.previewPanel?.isVisible == true && (self.previewPanel?.currentController as AnyObject? === self)
                    self.previewPanel?.orderOut(nil)
                    self.layoutSwitch.selectedSegment = 0; self.changeLayout(nil)
                    self.afterPanesLoad {
                        self.window.makeFirstResponder(nil)
                        self.saveSnapshot(output)
                        if Bundle.main.object(forInfoDictionaryKey: "QingSnapshotConnections") as? Bool == true {
                            self.connectionsAction(nil)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                                if let view = self.remoteWorkspace?.window?.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                                    view.layoutSubtreeIfNeeded(); view.cacheDisplay(in: view.bounds, to: bitmap)
                                    try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: (output as NSString).deletingPathExtension + "-connections.png"))
                                }
                            }
                        }
                    }
                    let report = "UI smoke: double-pane and four-pane rendered; Quick Look controller=\(previewOK); frame=\(self.window.frame.size)\n"
                    try? report.write(toFile: (output as NSString).deletingPathExtension + "-check.txt", atomically: true, encoding: .utf8)
                    print(report)
                    if Bundle.main.object(forInfoDictionaryKey: "QingPreviewStayOpen") as? Bool != true { NSApp.terminate(nil) }
                }
            }
        }
    }
    private func afterPanesLoad(attempt: Int = 0, action: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            if self.panes.contains(where: { $0.isLoading }), attempt < 100 {
                self.afterPanesLoad(attempt: attempt + 1, action: action)
            } else { action() }
        }
    }
    private func saveSnapshot(_ path: String) {
        root.layoutSubtreeIfNeeded(); root.displayIfNeeded()
        guard let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { print("SNAPSHOT_FAILED"); return }
        root.cacheDisplay(in: root.bounds, to: bitmap)
        if let data = bitmap.representation(using: .png, properties: [:]) {
            do { try data.write(to: URL(fileURLWithPath: path)); print("SNAPSHOT_OK \(path)") }
            catch { print("SNAPSHOT_FAILED \(error.localizedDescription)") }
        }
    }
}
