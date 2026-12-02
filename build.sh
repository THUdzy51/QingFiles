#!/bin/bash
set -euo pipefail
source_dir="$(cd "$(dirname "$0")" && pwd)"
output_dir="${QINGFILES_OUTPUT_DIR:-$source_dir/dist}"
architecture="${QINGFILES_ARCH:-$(uname -m)}"
case "$architecture" in arm64|x86_64) ;; *) printf 'Unsupported architecture: %s\n' "$architecture" >&2; exit 1 ;; esac
version="${QINGFILES_VERSION:-1.3.0}"
app_dir="$output_dir/QingFiles.app"
build_dir="${QINGFILES_BUILD_DIR:-$source_dir/.build}"
signing_profile="$HOME/Library/Application Support/QingFiles/Development/signing-identity"
signing_identity="${QINGFILES_SIGNING_IDENTITY:-}"
if [[ -z "$signing_identity" && -z "${CI:-}" && -f "$signing_profile" ]]; then
    IFS= read -r signing_identity < "$signing_profile"
fi
signing_identity="${signing_identity:--}"
build_mode="${QINGFILES_BUILD_MODE:-release}"
case "$build_mode" in
    release) compiler_options=(-O) ;;
    debug) compiler_options=(-Onone -g) ;;
    *) printf 'Unsupported build mode: %s\n' "$build_mode" >&2; exit 1 ;;
esac
mkdir -p "$build_dir/ModuleCache" "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
export CLANG_MODULE_CACHE_PATH="$build_dir/ModuleCache"
swiftc -swift-version 5 -parse-as-library "${compiler_options[@]}" -target "${architecture}-apple-macosx13.0" -module-cache-path "$build_dir/ModuleCache" \
    -I "$source_dir/ArchiveSupport" -framework AppKit -framework Quartz -framework QuickLookThumbnailing -framework Security \
    -framework ScreenCaptureKit -framework AVFoundation -framework IOKit \
    "$source_dir/RemoteService.swift" "$source_dir/RemoteWorkspace.swift" "$source_dir/Theme.swift" "$source_dir/FileService.swift" \
    "$source_dir/FileRevealService.swift" "$source_dir/WeChatRevealSetting.swift" "$source_dir/FinderFolderOpening.swift" "$source_dir/LidSleepSetting.swift" "$source_dir/SettingsWindow.swift" \
    "$source_dir/FilePane.swift" "$source_dir/ArchivePreview.swift" "$source_dir/SelectionPreviewPane.swift" "$source_dir/App.swift" \
    "$source_dir/RecordingOptions.swift" "$source_dir/ScreenRecorder.swift" "$source_dir/RecordingWindow.swift" \
    "$source_dir/AirDropReceiver.swift" "$source_dir/ThirdParty/BetterCapture/CaptureConfiguration.swift" \
    -o "$app_dir/Contents/MacOS/QingFiles"
swiftc -swift-version 5 -module-cache-path "$build_dir/ModuleCache" -framework AppKit "$source_dir/Tools/MakeIcon.swift" -o "$build_dir/make-icon"
"$build_dir/make-icon" "$build_dir/icon-1024.png"
mkdir -p "$build_dir/AppIcon.iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$build_dir/icon-1024.png" --out "$build_dir/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
    double_size=$((size * 2))
    sips -z "$double_size" "$double_size" "$build_dir/icon-1024.png" --out "$build_dir/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
swiftc -swift-version 5 -module-cache-path "$build_dir/ModuleCache" "$source_dir/Tools/PackIcon.swift" -o "$build_dir/pack-icon"
"$build_dir/pack-icon" "$build_dir/AppIcon.iconset" "$app_dir/Contents/Resources/AppIcon.icns"
cat > "$app_dir/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>QingFiles</string>
<key>CFBundleDisplayName</key><string>QingFiles</string>
<key>CFBundleIdentifier</key><string>local.qingfiles.app</string>
<key>CFBundleExecutable</key><string>QingFiles</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeName</key><string>Reveal in QingFiles</string>
<key>CFBundleTypeRole</key><string>Viewer</string>
<key>LSHandlerRank</key><string>Alternate</string>
<key>LSItemContentTypes</key><array>
<string>com.adobe.pdf</string>
<string>public.text</string>
<string>public.image</string>
<string>com.microsoft.word.doc</string>
<string>com.microsoft.excel.xls</string>
<string>com.microsoft.powerpoint.ppt</string>
<string>org.openxmlformats.wordprocessingml.document</string>
<string>org.openxmlformats.spreadsheetml.sheet</string>
<string>org.openxmlformats.presentationml.presentation</string>
</array>
</dict><dict>
<key>CFBundleTypeName</key><string>Folder</string>
<key>CFBundleTypeRole</key><string>Viewer</string>
<key>LSHandlerRank</key><string>Alternate</string>
<key>LSItemContentTypes</key><array><string>public.folder</string></array>
</dict></array>
<key>NSServices</key><array><dict>
<key>NSMenuItem</key><dict><key>default</key><string>Reveal in QingFiles</string></dict>
<key>NSMessage</key><string>revealInQingFiles</string>
<key>NSPortName</key><string>QingFiles</string>
<key>NSSendTypes</key><array><string>public.file-url</string><string>NSFilenamesPboardType</string></array>
<key>NSSendFileTypes</key><array><string>public.item</string></array>
<key>NSRequiredContext</key><dict/>
</dict></array>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleShortVersionString</key><string>1.3.0</string>
<key>CFBundleVersion</key><string>5</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSMicrophoneUsageDescription</key><string>QingFiles records microphone audio when you select Microphone or System + Microphone for a screen recording.</string>
<key>NSScreenCaptureUsageDescription</key><string>QingFiles records the screen and system audio only when you start or schedule a recording.</string>
<key>NSHumanReadableCopyright</key><string>QingFiles contributors · MIT License</string>
</dict></plist>
PLIST
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" "$app_dir/Contents/Info.plist"
cp -R "$source_dir/Resources/BlankDocuments" "$app_dir/Contents/Resources/"
cp -R "$source_dir/Resources/zh-Hans.lproj" "$app_dir/Contents/Resources/"
cp "$source_dir/PrivacyInfo.xcprivacy" "$app_dir/Contents/Resources/PrivacyInfo.xcprivacy"
mkdir -p "$app_dir/Contents/Resources/ThirdParty"
cp "$source_dir/ThirdParty/BetterCapture/LICENSE" "$app_dir/Contents/Resources/ThirdParty/BetterCapture-LICENSE"
swiftc -swift-version 5 -O -target "${architecture}-apple-macosx13.0" -module-cache-path "$build_dir/ModuleCache" "$source_dir/Tools/Askpass.swift" -o "$app_dir/Contents/MacOS/QingFilesAskpass"
codesign --force --sign "$signing_identity" "$app_dir/Contents/MacOS/QingFilesAskpass"
codesign --force --sign "$signing_identity" "$app_dir"
codesign --verify --deep --strict "$app_dir"
printf 'Built: %s\n' "$app_dir"
