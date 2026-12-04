# Changelog

## Unreleased

- Favorite the selected files and folders, with the current folder as a fallback for an empty selection. File favorites reveal and select their target.
- Add integrated screen recording with full-display or selected-area capture, system audio, microphone or both, 720p/1080p/4K output bounds, 30/60 fps, scheduled starts and automatic stop durations. Recording requires macOS 15.
- Remove the AirDrop toolbar entry and receive-folder routing.
- Dismiss the recording controls and minimize QingFiles once capture starts.

- Add a local development workflow with a reusable keychain signing identity, debug builds, and an updater that checks signing continuity and restores the previous app on launch failure.

- Add a Settings switch to keep the Mac awake with its lid closed using the system-wide sleep override. Read back the actual macOS setting, request administrator approval for changes, and retain the current state when approval is cancelled.

- Open remote connections in a compact dialog. After connecting, browse the local and server folders side by side in the main window and drag files between them to upload or download. Disconnecting restores the prior layout.

- Move local files and folders dragged from the desktop, Finder, or another application into a QingFiles file pane. Hold Option to copy.

- Add an opt-in Accessibility setting to open ordinary folders in QingFiles when double-clicked in Finder or on its desktop.

- Add Open With to the local file context menu, with compatible apps and an option to select another application.
- Remove New Folder and Quick Look buttons from the toolbar.
- Show the lower preview area only while a file is selected. Keep it stable when switching files and fit still images proportionally within it.
- Align the preview and file browser headers and use native file icons in the preview tree and media placeholders.
- Default to a selection preview on the right in two-pane mode, with a toolbar button to switch to two independent folders. Preview a folder or archive as an expandable tree or an image and video list. Open individual archive entries with Quick Look.
- Move files between local panes by dragging to the file list or a folder row. Hold Option to copy.
- Register archive files as an alternate Viewer so compatible apps, including WeChat, can pass ZIP reveal requests to QingFiles. Reveal and select the original archive without extracting it or changing its default application.

- Rename existing items inline with a single filename click. Select only the filename stem while keeping its extension visible; retain icon selection, modifier clicks, dragging, and double-click opening. Return or an outside click commits, Escape cancels, and validation failures allow retry. Keep renamed selections visible after sorting and filtering.

- Add an opt-in Settings switch for routing WeChat's Show in Finder action to QingFiles across normal launches. Switching off restores the saved per-app viewer preference. WeChat must be fully restarted after either change.

- Add QingFiles to Open With for PDF, Office, text, image files, and folders, plus a Reveal in QingFiles service for files and folders. Launch or activate the browser, reveal original files in the active pane, and select them after the folder loads. A single ordinary folder opens directly. External reveal clears search, supports same-folder multiple selection, and retains logical symlink paths.

- Add clickable breadcrumb paths with separate subfolder arrows and an overflow menu for omitted ancestors. Menus open beneath the path bar, aligned with their controls. The shaded path bar highlights hovered segments and opens full-path editing from its empty space. Return navigates. Escape, clicking outside the field, or switching away from the browser window restores breadcrumbs.

- Compact local pane headers by removing visible positional labels, retaining a blue active-folder title, and placing navigation controls beside the path.
- Reveal current-folder search on demand with a button or Command-F, adapt it to narrow/wide panes, and reset it on Escape or folder changes.

- Add a local right-click New submenu for folders, Word, Excel, PowerPoint, PDF, text, and Markdown documents.
- Select newly created items for inline naming, with stem-only initial selection, numbered defaults, and collision checks.

## 1.3.0 — 2026-11-06

- Display the active folder's disk name, used capacity, total capacity, available capacity, and a usage bar in the main window.
- Refresh capacity when switching panes or folders, refreshing, completing file operations, returning to the app, and every 30 seconds while the main window is visible.

## 1.2.1 — 2026-11-05

- Prompt for SSH host verification during the first Connect or SSH Terminal action, then continue the requested action after confirmation.
- Recognize existing host trust entries for default ports, custom ports, and hashed hostnames.
- Preserve the initial remote folder after a failed connection so retries use the entered path.

## 1.2.0 — 2026-10-30

- Adopt shared Apple-inspired native design tokens: cool gray ground, white unified panes, hairline separators, restrained blue focus, and accessible header material.
- Add a separate FTP/explicit-FTPS/SFTP workspace with directory navigation, uploads, downloads, cancellation, and per-batch completion feedback.
- Add saved non-secret profiles, optional macOS Keychain passwords, explicit SSH fingerprint trust, and a Terminal-based SSH session launcher.
- Keep credentials out of configuration files, command arguments, and terminal scripts; add an authentication-only bundled helper.
- Add remote unit and disposable localhost integration tests.
- Scope file-changing menu actions to the main window, preventing remote-window shortcuts from acting on hidden local selections.

## 1.1.0 — 2026-10-30

- Translate all app-authored interface strings, menus, tooltips, alerts, metadata labels, and errors into English.
- Provide English usage, architecture, contribution, roadmap, and release documentation.
- Add a standalone test script and GitHub Actions builds for Apple silicon and Intel targets.
- Make build architecture, output directory, compiler cache, and bundle version configurable.
- Preserve the initial file-operation behavior and regression coverage.

## 1.0.0 — 2026-10-30

Initial local prototype: two/four panes, filesystem navigation, hidden items, current-folder filtering and sorting, favorites, clipboard and cross-pane operations, new folder/rename/Trash, and Quick Look. Included 36 filesystem checks and initial manual UI verification on Apple silicon/macOS 15.7.3.
