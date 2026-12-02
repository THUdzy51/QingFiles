#!/bin/bash
set -euo pipefail
source_dir="$(cd "$(dirname "$0")" && pwd)"
build_dir="${QINGFILES_BUILD_DIR:-$source_dir/.build}"
mkdir -p "$build_dir/ModuleCache"
export CLANG_MODULE_CACHE_PATH="$build_dir/ModuleCache"
swiftc -swift-version 5 -parse-as-library -module-cache-path "$build_dir/ModuleCache" -framework AppKit \
    "$source_dir/Theme.swift" "$source_dir/FileService.swift" "$source_dir/WeChatRevealSetting.swift" \
    "$source_dir/FinderFolderOpening.swift" "$source_dir/LidSleepSetting.swift" "$source_dir/SettingsWindow.swift" \
    "$source_dir/Tests/SettingsSleepTests.swift" -o "$build_dir/settings-sleep-tests"
"$build_dir/settings-sleep-tests"

swiftc -swift-version 5 -parse-as-library -module-cache-path "$build_dir/ModuleCache" -framework AppKit "$source_dir/Theme.swift" "$source_dir/FileService.swift" "$source_dir/FilePane.swift" "$source_dir/Tests/PaneHeaderTests.swift" -o "$build_dir/pane-header-tests"
"$build_dir/pane-header-tests"

swiftc -swift-version 5 -parse-as-library -module-cache-path "$build_dir/ModuleCache" -framework AppKit "$source_dir/Theme.swift" "$source_dir/FileService.swift" "$source_dir/FilePane.swift" "$source_dir/Tests/PanePathTests.swift" -o "$build_dir/pane-path-tests"
"$build_dir/pane-path-tests"

swiftc -swift-version 5 -parse-as-library -module-cache-path "$build_dir/ModuleCache" -framework AppKit "$source_dir/Theme.swift" "$source_dir/FileService.swift" "$source_dir/FilePane.swift" "$source_dir/Tests/PaneRevealTests.swift" -o "$build_dir/pane-reveal-tests"
"$build_dir/pane-reveal-tests"

swiftc -swift-version 5 -parse-as-library -module-cache-path "$build_dir/ModuleCache" -framework AppKit "$source_dir/FileService.swift" "$source_dir/FileRevealService.swift" "$source_dir/Tests/FileRevealServiceTests.swift" -o "$build_dir/file-reveal-service-tests"
"$build_dir/file-reveal-service-tests"

swiftc -swift-version 5 -parse-as-library -module-cache-path "$build_dir/ModuleCache" -framework AppKit "$source_dir/Theme.swift" "$source_dir/FileService.swift" "$source_dir/FilePane.swift" "$source_dir/Tests/PaneRenameTests.swift" -o "$build_dir/pane-rename-tests"
"$build_dir/pane-rename-tests"

swiftc -swift-version 5 -parse-as-library -module-cache-path "$build_dir/ModuleCache" -framework AppKit \
    "$source_dir/Theme.swift" "$source_dir/FileService.swift" "$source_dir/FilePane.swift" \
    "$source_dir/Tests/PaneDropTests.swift" -o "$build_dir/pane-drop-tests"
"$build_dir/pane-drop-tests"

swiftc -swift-version 5 -parse-as-library -module-cache-path "$build_dir/ModuleCache" -framework AppKit \
    "$source_dir/Theme.swift" "$source_dir/FileService.swift" "$source_dir/FilePane.swift" \
    "$source_dir/Tests/PaneOpenWithTests.swift" -o "$build_dir/pane-open-with-tests"
"$build_dir/pane-open-with-tests"

swiftc -swift-version 5 -parse-as-library -module-cache-path "$build_dir/ModuleCache" \
    -I "$source_dir/ArchiveSupport" -framework AppKit -framework QuickLookUI -framework QuickLookThumbnailing \
    "$source_dir/Theme.swift" "$source_dir/FileService.swift" "$source_dir/FilePane.swift" \
    "$source_dir/ArchivePreview.swift" "$source_dir/SelectionPreviewPane.swift" \
    "$source_dir/Tests/SelectionPreviewLayoutTests.swift" -o "$build_dir/selection-preview-layout-tests"
"$build_dir/selection-preview-layout-tests"

swiftc -swift-version 5 -parse-as-library -D QINGFILES_TESTING -module-cache-path "$build_dir/ModuleCache" \
    -I "$source_dir/ArchiveSupport" -framework AppKit -framework Quartz -framework QuickLookThumbnailing \
    -framework Security -framework ScreenCaptureKit -framework AVFoundation -framework IOKit \
    "$source_dir/RemoteService.swift" "$source_dir/RemoteWorkspace.swift" "$source_dir/Theme.swift" "$source_dir/FileService.swift" \
    "$source_dir/FileRevealService.swift" "$source_dir/WeChatRevealSetting.swift" "$source_dir/FinderFolderOpening.swift" \
    "$source_dir/LidSleepSetting.swift" "$source_dir/SettingsWindow.swift" "$source_dir/FilePane.swift" \
    "$source_dir/ArchivePreview.swift" "$source_dir/SelectionPreviewPane.swift" "$source_dir/App.swift" \
    "$source_dir/RecordingOptions.swift" "$source_dir/ScreenRecorder.swift" "$source_dir/RecordingWindow.swift" \
    "$source_dir/AirDropReceiver.swift" "$source_dir/ThirdParty/BetterCapture/CaptureConfiguration.swift" \
    "$source_dir/Tests/WorkspaceFeaturesTests.swift" -o "$build_dir/workspace-features-tests"
"$build_dir/workspace-features-tests" --preview "$build_dir/WorkspaceFixture"
