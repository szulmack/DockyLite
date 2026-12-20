#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mode=${1:-}
if [ "$#" -gt 1 ]; then mode=invalid; fi
case "$mode" in
    ""|--install-user|--release) ;;
    *) printf 'Usage: %s [--install-user | --release]\n' "$0" >&2; exit 2 ;;
esac
mkdir -p Build/module-cache
staging=$(mktemp -d "$PWD/Build/.dockylite.XXXXXX")
install_staging=
cleanup() {
    rm -rf "$staging"
    if [ -n "$install_staging" ]; then rm -rf "$install_staging"; fi
}
trap cleanup EXIT
app="$staging/Docky Lite.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/Info.plist"
if [ "$mode" != "--release" ]; then
    /usr/bin/plutil -insert DockyLiteWorkspace -string "$PWD" "$app/Contents/Info.plist"
fi
cp LICENSE CREDITS.md Resources/DockyLite.icns "$app/Contents/Resources/"
swiftc -module-cache-path "$PWD/Build/module-cache" -swift-version 5 -target x86_64-apple-macosx13.0 -O Sources/*.swift -o "$app/Contents/MacOS/DockyLite"
if [ "$mode" = "--release" ]; then
    /usr/bin/codesign --force --options runtime --sign - "$app"
    /usr/bin/codesign --verify --strict "$app"
    version=$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
    archive="DockyLite-$version-macos-ventura-x86_64.zip"
    /usr/bin/ditto -c -k --keepParent "$app" "$staging/$archive"
    (
        cd "$staging"
        /usr/bin/shasum -a 256 "$archive" > "$archive.sha256"
    )
    mkdir -p Build/Release
    mv "$staging/$archive" "$staging/$archive.sha256" Build/Release/
    printf '%s\n' "$PWD/Build/Release/$archive"
    exit 0
fi
codesign --force --sign - "$app"
# Install the executable last so a failed compile leaves the previous build runnable.
if [ -d 'Build/Docky Lite.app' ]; then
    mv 'Build/Docky Lite.app' "$staging/previous.app"
fi
if ! mv "$app" 'Build/Docky Lite.app'; then
    if [ -d "$staging/previous.app" ]; then
        mv "$staging/previous.app" 'Build/Docky Lite.app'
    fi
    exit 1
fi
printf '%s\n' "$PWD/Build/Docky Lite.app"
if [ "${1:-}" = "--install-user" ]; then
    target="$HOME/Applications/Docky Lite.app"
    mkdir -p "$HOME/Applications"
    if [ -e "$target" ] || [ -L "$target" ]; then
        if [ -L "$target" ] || [ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist" 2>/dev/null)" != "local.dockylite.app" ]; then
            printf 'An unrelated item already occupies %s.\n' "$target" >&2
            exit 1
        fi
    fi
    install_staging=$(mktemp -d "$HOME/Applications/.dockylite.XXXXXX")
    /usr/bin/ditto "Build/Docky Lite.app" "$install_staging/Docky Lite.app"
    /usr/bin/codesign --verify --strict "$install_staging/Docky Lite.app"
    if [ -d "$target" ]; then mv "$target" "$install_staging/previous.app"; fi
    if ! mv "$install_staging/Docky Lite.app" "$target"; then
        if [ -d "$install_staging/previous.app" ]; then mv "$install_staging/previous.app" "$target"; fi
        exit 1
    fi
    printf '%s\n' "$target"
fi
