import AppKit
import Security

enum InstallError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        if case .message(let text) = self { return text }
        return nil
    }
}

func code(at url: URL) throws -> SecStaticCode {
    var result: SecStaticCode?
    let status = SecStaticCodeCreateWithPath(url as CFURL, [], &result)
    guard status == errSecSuccess, let result else {
        throw InstallError.message("Could not read the app signature at \(url.path).")
    }
    return result
}

func sameIdentity(_ installed: URL, _ candidate: URL) throws -> Bool {
    var requirement: SecRequirement?
    let status = SecCodeCopyDesignatedRequirement(try code(at: installed), [], &requirement)
    guard status == errSecSuccess, let requirement else { return false }
    return SecStaticCodeCheckValidity(try code(at: candidate), [], requirement) == errSecSuccess
}

func runningApps(at url: URL) -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: "local.qingfiles.app").filter {
        !$0.isTerminated && $0.bundleURL?.standardizedFileURL == url
    }
}

func quit(_ url: URL) throws {
    for app in runningApps(at: url) where !app.terminate() {
        throw InstallError.message("QingFiles declined to quit. Finish or cancel its current operation, then retry.")
    }
    let deadline = Date().addingTimeInterval(12)
    while !runningApps(at: url).isEmpty, Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    guard runningApps(at: url).isEmpty else {
        throw InstallError.message("QingFiles is still running. Finish its current operation, then retry.")
    }
}

func launch(_ url: URL) throws {
    var finished = false
    var failure: Error?
    NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
        DispatchQueue.main.async {
            failure = error
            finished = true
        }
    }
    let deadline = Date().addingTimeInterval(15)
    while !finished, Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    if let failure { throw failure }
    guard finished else { throw InstallError.message("Launching QingFiles timed out.") }
}

do {
    guard CommandLine.arguments.count == 3 else {
        throw InstallError.message("Usage: install-development BUILT_APP INSTALLED_APP")
    }
    let candidate = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
    let installed = URL(fileURLWithPath: CommandLine.arguments[2]).standardizedFileURL
    let files = FileManager.default
    guard candidate != installed, candidate.pathExtension == "app", installed.pathExtension == "app",
          Bundle(url: candidate)?.bundleIdentifier == "local.qingfiles.app" else {
        throw InstallError.message("Provide a QingFiles build and a separate application installation path.")
    }
    let candidateCode = try code(at: candidate)
    let validation = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
    guard SecStaticCodeCheckValidity(candidateCode, validation, nil) == errSecSuccess else {
        throw InstallError.message("The candidate app did not pass signature verification.")
    }
    let exists = files.fileExists(atPath: installed.path)
    if exists {
        guard Bundle(url: installed)?.bundleIdentifier == "local.qingfiles.app" else {
            throw InstallError.message("The destination contains an application with another bundle identifier.")
        }
        if try sameIdentity(installed, candidate) {
            print("The update satisfies the installed app's signing identity.")
        } else {
            print("This update changes the signing identity. Grant macOS permissions once for this identity.")
        }
    }
    let stage = installed.deletingLastPathComponent().appendingPathComponent(".QingFiles-install-\(UUID())")
    try files.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    var removeStage = true
    defer { if removeStage { try? files.removeItem(at: stage) } }
    let stagedApp = stage.appendingPathComponent("QingFiles.app")
    let backup = stage.appendingPathComponent("Previous.app")
    try files.copyItem(at: candidate, to: stagedApp)
    try quit(installed)
    if exists { try files.moveItem(at: installed, to: backup) }
    do {
        try files.moveItem(at: stagedApp, to: installed)
        try launch(installed)
    } catch let installationError {
        // Stop a partially launched update before restoring its executable.
        do {
            try quit(installed)
            if files.fileExists(atPath: installed.path) { try files.removeItem(at: installed) }
            if exists {
                try files.moveItem(at: backup, to: installed)
                try launch(installed)
            }
        } catch {
            removeStage = false
            throw InstallError.message("The update could not be restored automatically. Its recovery files are at \(stage.path). \(error.localizedDescription)")
        }
        throw installationError
    }
    print("Installed and opened \(installed.path)")
} catch {
    fputs("QingFiles development update failed: \(error.localizedDescription)\n", stderr)
    exit(1)
}
