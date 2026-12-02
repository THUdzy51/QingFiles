import AppKit

@main
struct WorkspaceFeaturesTests {
    static func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
    static func wait(_ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(8)
        while !condition(), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        precondition(condition(), "Workspace fixture did not finish loading.")
    }
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let root = URL(fileURLWithPath: CommandLine.arguments[CommandLine.arguments.firstIndex(of: "--preview")! + 1])
        let files = FileManager.default
        for folder in ["Workspace/Selected Folder", "Library"] {
            try files.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        let file = root.appendingPathComponent("Workspace/selected.txt")
        try Data("fixture".utf8).write(to: file)
        let delegate = QingAppDelegate()
        app.delegate = delegate
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { _ in
            do {
                try verify(app: app, delegate: delegate, root: root, file: file)
                try? files.removeItem(at: root)
                exit(0)
            } catch { fatalError(error.localizedDescription) }
        }
        app.run()
    }

    static func verify(app: NSApplication, delegate: QingAppDelegate, root: URL, file: URL) throws {
        let window = app.windows.first { $0 is FileBrowserWindow }!
        precondition(!views(window.contentView!).contains { $0.toolTip == "AirDrop" })
        defer { window.orderOut(nil) }
        wait { views(window.contentView!).compactMap { $0 as? NSTableView }.first?.numberOfRows == 2 }
        let table = views(window.contentView!).compactMap { $0 as? NSTableView }.first!
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        wait { NSApp.keyWindow === window }
        let pane = table.dataSource as! FilePane
        wait { !pane.isLoading }
        let action = NSSelectorFromString("favoriteAction:")
        for row in 0..<2 {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(table)
            precondition(pane.selectedURLs.count == 1)
            precondition(app.sendAction(action, to: delegate, from: nil))
        }
        let favorites = views(window.contentView!).compactMap { $0 as? SidebarButton }.filter { $0.menu != nil }
        precondition(favorites.count == 2)
        let actual = Set(favorites.compactMap { $0.location?.standardizedFileURL.path })
        let expected = Set([file.standardizedFileURL.path, root.appendingPathComponent("Workspace/Selected Folder").standardizedFileURL.path])
        precondition(actual == expected, "Favorites \(actual), expected \(expected)")
        let fileButton = favorites.first { $0.location?.standardizedFileURL.path == file.standardizedFileURL.path }!
        fileButton.performClick(nil)
        wait { !pane.isLoading && table.selectedRowIndexes.count == 1 }
        let selected = table.view(atColumn: 0, row: table.selectedRow, makeIfNecessary: true) as? NSTableCellView
        precondition(selected?.textField?.stringValue == "selected.txt")
        print("SUCCESS: favorite actions save selected files and folders, and file favorites reveal the selected item.")
        if #available(macOS 15.0, *) {
            let recording = RecordingWindow(destination: root.appendingPathComponent("Workspace"))
            recording.showWindow(nil)
            var recordingStarted = false
            recording.onStarted = {
                recordingStarted = true
                window.miniaturize(nil)
            }
            let content = recording.window!.contentView!
            content.layoutSubtreeIfNeeded()
            precondition(views(content).compactMap { $0 as? NSPopUpButton }.count == 5)
            MainActor.assumeIsolated { recording.recorder.onStarted?() }
            precondition(recordingStarted && recording.window?.isVisible == false)
            wait { window.isMiniaturized }
            print("SUCCESS: recording-start notification closes its panel and minimizes the main window.")
            if let path = ProcessInfo.processInfo.environment["QINGFILES_RECORDING_SNAPSHOT"] {
                let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds)!
                content.cacheDisplay(in: content.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
            }
            recording.window?.orderOut(nil)
        }
    }
}
