#!/bin/bash
set -euo pipefail
source_dir="$(cd "$(dirname "$0")" && pwd)"
build_dir="${QINGFILES_BUILD_DIR:-$source_dir/.build}"
mkdir -p "$build_dir/ModuleCache"
export CLANG_MODULE_CACHE_PATH="$build_dir/ModuleCache"
swiftc -swift-version 5 -parse-as-library -module-cache-path "$build_dir/ModuleCache" "$source_dir/FileService.swift" "$source_dir/Tests/FileServiceTests.swift" -o "$build_dir/file-service-tests"
"$build_dir/file-service-tests"

swiftc -swift-version 5 -parse-as-library -module-cache-path "$build_dir/ModuleCache" -framework Security "$source_dir/RemoteService.swift" "$source_dir/Tests/RemoteServiceTests.swift" -o "$build_dir/remote-service-tests"
"$build_dir/remote-service-tests"

swiftc -swift-version 5 -parse-as-library -module-cache-path "$build_dir/ModuleCache" "$source_dir/FileService.swift" "$source_dir/WeChatRevealSetting.swift" "$source_dir/Tests/WeChatRevealSettingTests.swift" -o "$build_dir/wechat-reveal-setting-tests"
"$build_dir/wechat-reveal-setting-tests"

swiftc -swift-version 5 -parse-as-library -module-cache-path "$build_dir/ModuleCache" "$source_dir/LidSleepSetting.swift" "$source_dir/Tests/LidSleepSettingTests.swift" -o "$build_dir/lid-sleep-setting-tests"
"$build_dir/lid-sleep-setting-tests"

swiftc -swift-version 5 -parse-as-library -module-cache-path "$build_dir/ModuleCache" -framework AppKit -framework ScreenCaptureKit \
    "$source_dir/FileService.swift" "$source_dir/AirDropReceiver.swift" "$source_dir/RecordingOptions.swift" \
    "$source_dir/ThirdParty/BetterCapture/CaptureConfiguration.swift" "$source_dir/Tests/CaptureAndAirDropTests.swift" \
    -o "$build_dir/capture-airdrop-tests"
"$build_dir/capture-airdrop-tests"

swiftc -swift-version 5 -parse-as-library -module-cache-path "$build_dir/ModuleCache" \
    -I "$source_dir/ArchiveSupport" "$source_dir/FileService.swift" "$source_dir/ArchivePreview.swift" \
    "$source_dir/Tests/ArchivePreviewTests.swift" -o "$build_dir/archive-preview-tests"
"$build_dir/archive-preview-tests"
