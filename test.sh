#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p Build/module-cache
scratch=$(mktemp -d "$PWD/Build/.test.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
swiftc -module-cache-path "$PWD/Build/module-cache" -swift-version 5 -target x86_64-apple-macosx13.0 \
    Sources/Layout.swift Sources/DockLayoutEditing.swift Sources/NativeDock.swift Sources/LoginItem.swift Sources/Apps.swift Sources/WindowAccess.swift Sources/IconArtwork.swift Sources/TrashState.swift Sources/DownloadsObserver.swift Tests/main.swift -o "$scratch/tests"
"$scratch/tests" "$PWD" "$scratch"
if [ "${1:-}" = "--gui" ]; then
    app="${2:-$PWD/Build/Docky Lite.app}"
    probe="$scratch/Attention Fixture.app"
    mkdir -p "$probe/Contents/MacOS"
    /usr/bin/plutil -create xml1 "$probe/Contents/Info.plist"
    /usr/bin/plutil -insert CFBundleExecutable -string AttentionProbe "$probe/Contents/Info.plist"
    /usr/bin/plutil -insert CFBundleIdentifier -string local.dockylite.attentionfixture "$probe/Contents/Info.plist"
    /usr/bin/plutil -insert CFBundlePackageType -string APPL "$probe/Contents/Info.plist"
    swiftc -module-cache-path "$PWD/Build/module-cache" -parse-as-library -target x86_64-apple-macosx13.0 \
        Tests/AttentionProbe.swift -o "$probe/Contents/MacOS/AttentionProbe"
    /usr/bin/codesign --sign - "$probe"
    /usr/bin/open -n -g -W --stdout "$scratch/gui.out" --stderr "$scratch/gui.err" "$app" --args --smoke-test --attention-fixture "$probe"
    cat "$scratch/gui.err" >&2
    cat "$scratch/gui.out"
    /usr/bin/grep -q '^Verified window thumbnail sizing' "$scratch/gui.out"
    /usr/bin/grep -q '^Verified wider spacing between icons and separators' "$scratch/gui.out"
    /usr/bin/grep -q '^Verified the dock background modes' "$scratch/gui.out"
    /usr/bin/grep -q '^Verified the background blur control' "$scratch/gui.out"
    /usr/bin/grep -q '^Verified the inline folder backdrop' "$scratch/gui.out"
    /usr/bin/grep -q '^Verified AppKit drag targets' "$scratch/gui.out"
    /usr/bin/grep -q '^Verified native informational and critical requests' "$scratch/gui.out"
    /usr/bin/grep -q '^Docky Lite smoke check passed' "$scratch/gui.out"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$probe"
fi
