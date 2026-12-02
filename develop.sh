#!/bin/bash
set -euo pipefail
source_dir="$(cd "$(dirname "$0")" && pwd)"
profile="$HOME/Library/Application Support/QingFiles/Development/signing-identity"
"$source_dir/Tools/SetupDevelopmentSigning.sh"
IFS= read -r signing_identity < "$profile"
build_dir="${QINGFILES_BUILD_DIR:-$source_dir/.build/development}"
output_dir="${QINGFILES_OUTPUT_DIR:-$source_dir/dist/development}"
installed_app="${QINGFILES_INSTALL_PATH:-/Applications/QingFiles.app}"
QINGFILES_SIGNING_IDENTITY="$signing_identity" \
QINGFILES_BUILD_MODE="${QINGFILES_BUILD_MODE:-debug}" \
QINGFILES_BUILD_DIR="$build_dir" QINGFILES_OUTPUT_DIR="$output_dir" "$source_dir/build.sh"
installer="$build_dir/install-development"
if [[ ! -x "$installer" || "$source_dir/Tools/InstallDevelopment.swift" -nt "$installer" ]]; then
    swiftc -swift-version 5 -framework AppKit -framework Security \
        "$source_dir/Tools/InstallDevelopment.swift" -o "$installer"
fi
"$installer" "$output_dir/QingFiles.app" "$installed_app"
