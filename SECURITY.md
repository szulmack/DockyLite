# Security

Docky Lite runs as the signed-in user on Intel macOS Ventura. Its app layout, imported settings, and optional Dock recovery journal are stored locally. The app has no network client or privileged helper.

## Reporting a vulnerability

Use **Security › Advisories › Report a vulnerability** when private reporting is available. If it is unavailable, contact the repository maintainer privately. Include the Docky Lite version, macOS build, observed behavior, and whether Accessibility or native Dock hiding was enabled. Remove filenames, exported preferences, credentials, and other personal data from the report.

## Release integrity

Check the archive against the SHA-256 file published with the GitHub release. The preview uses ad-hoc code signing and Hardened Runtime. A checksum detects differences from the published archive. Developer ID signing and Apple notarization are separate distribution checks. Use the documented source build if macOS declines to open the downloaded preview.

## Optional system access

Docky Lite uses Accessibility only for optional window control and related attention cues. Native Dock hiding is opt-in. It journals the two auto-hide preferences it changes and uses a same-user watchdog to restore them. The README documents recovery and how to remove the app.

Window thumbnails are off by default. When enabled with Screen Recording access, hovering over a running app requests one frame per eligible window, including windows in other Stage Manager groups. Thumbnails stay in memory and disappear when the preview closes. Turn them off in **Preferences › Behavior** or revoke Screen Recording in macOS System Settings.
