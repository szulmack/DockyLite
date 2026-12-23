# Docky Lite status

- Confirmed Intel macOS Ventura 13.7.8 and Swift 5.8.1 Command Line Tools.
- Read the Docky 0.9.7 tile format and compared the local active profile against its top-level lists. They match. Finder is supplied separately.
- Added local-only import and persistence. Reference, build output and local state are ignored by Git.
- Next milestone is a launchable bottom-centered AppKit panel. Native Dock preferences have not been changed.

## Launchable build

- Built and ad-hoc signed an x86_64 Ventura bundle at `Build/Docky Lite.app`.
- Implemented the floating panel, running-app group, app grids, Downloads fan, local editing, optional Accessibility and a per-session native Dock watchdog.
- Passed 23 layout, persistence and mocked recovery assertions. The private source file and the live Dock were untouched.
- The first direct GUI smoke run exited before reporting a result. Next is Launch Services verification and final packaging checks.

## Final verification

- Confirmed the hardware model is MacBookPro14,3. Rebuilt the final bundle with Swift 5.8.1 and validated the Info.plist and code signature. The executable is x86_64 with a macOS 13.0 minimum.
- `./test.sh` passed 27 assertions, including the exact saved tile IDs and folder member order, local persistence, restoration of absent preference keys, stale recovery and watchdog recovery after a fixture owner was killed.
- `./test.sh --gui` reached the GUI launch but Launch Services returned `-10822` in the Codex session. The desktop automation service was also unavailable. A live panel, Multi-Display/Spaces behavior, app clicks, drag interactions and Accessibility window switching remain unverified. Run `./test.sh --gui` from Terminal in the logged-in macOS desktop session, then use the README for normal launch.
- No live native Dock preference writes or Dock restarts were performed. The optional hiding path was tested only with mock preferences. No login items, system installation, commits, uploads or billing changes were made.

## Appearance and folder refinement

- The blank tiles in the first screenshots came from saved identifiers that Launch Services could not resolve. The dock and folder grids now show app bundles with an executable and exclude background-only applications. Original pins and members are retained locally and stay in their saved order.
- Added a mask to the AppKit material itself, tightened the folder previews and indicators, and gave the folder grid an anchored rollout with an optional inline mode. Downloads now fans individual file icons and filename chips out of its tile in a clear panel.
- Remote Desktop Commander listed this Mac as offline. Work continued directly on the Intel Mac. The usage skill could read live limits but found no control socket for an automatic watcher in this session.

### Refinement verification

- Rebuilt and signed the Intel Ventura bundle. All 33 automated checks passed, including explicit coverage for Finder, regular apps, background-only apps, service bundles and missing executables.
- The live macOS smoke check passed with 13 dock tiles. It verified the rounded material mask, launchable app grid count, inline rollout order, and that Downloads file buttons finished their animation inside the transparent stack. The Downloads test used fixtures, and the smoke run left the existing Docky Lite instance and native Dock alone.
- The photos informed this pass. A side-by-side visual review and real Downloads and app clicks are left to the user's desktop check. The original bundle IDs and order remain local and no new pins were added.

## Anchor, glass and motion refinement

- Traced the Downloads drift to a launch point clamped inside a panel that started above the tile. The new origin is the drawn Downloads icon's screen-space center, including after layout changes.
- Reworked the dock glass with a masked backdrop, directional tint and a rounded edge highlight. App artwork uses its visible bounds for alignment. The Downloads tile and both Trash states use the Ventura system icons.
- Inline expansion and collapse interpolate the panel and neighboring tile positions on a single short timeline. Trash checks the home Trash and watches directory changes where macOS allows access.
- Remote Desktop Commander confirmed the designated Intel Ventura Mac is online. The usage watcher could not attach because this session has no owner control socket. Read-only usage checks remain available.

### Refinement verification

- The final x86_64 bundle passed strict code-signature verification. Remote Desktop Commander ran `./test.sh --gui` on this Ventura Mac. All 37 assertions and the live 13-tile smoke check passed.
- The GUI check verified that inline rollout starts without snapping, moves the panel, then collapses back to its original frame. It also checked the Downloads launch point against the real icon center through AppKit window-coordinate conversion and waited until the fixture buttons settled.
- The Trash tests used a temporary directory to check unavailable, empty, full, and empty-again states. The live Trash was left intact. The status shows as unavailable if macOS denies directory access. The smoke check did not change the native Dock.

## Preferences, start at login and Launchpad

- Implemented native Appearance, Behavior and Layout preferences, along with spacer and separator commands on the dock. The controls persist in the existing local layout and retain the previous defaults.
- The paired login checkbox uses Ventura’s main-app login-item API. Automatic native Dock hiding requires explicit Docky Lite opt-in and approval from macOS. The existing journal and watchdog restore the previous Dock settings.
- Added a per-user install option for Launchpad. The signed project and installed bundles read the same workspace paths.

### Preferences and Launchpad verification

- All 52 automated assertions passed. They cover preferences persistence, spacer editing, login approval and opt-in, failed unregister behavior, and the existing mock recovery watchdog.
- Live smoke tests passed from both the project and user-installed bundles. The Preferences smoke exercised dock-size changes and spacer insertion in memory. The tests used fixtures for login-item registration and native Dock changes.
- Installed the signed app at `~/Applications/Docky Lite.app` and verified its entry in the local Launchpad database. The user-installed executable matches the project build. Private layout data remains in the workspace.
- Remote Desktop Commander showed this Mac offline, so verification ran directly on the logged-in Ventura Mac. The login checkbox is opt-in. Actual login requires the user to enable it from Preferences.

## Flexible spacing and background transparency

- Added draggable flexible spacers, thin/bold/dotted separators with a default and per-tile override, and optional Launchpad and Mission Control tiles. Existing fixed spacers, icons and layout order are preserved.
- The dock blur and gradient live in their own backdrop view. The transparency setting also fades the running-group tint. Icons, running indicators, separator artwork and the glass edge retain their own opacity.
- Unit checks cover equal flexible-width distribution, constrained displays, layout and style persistence, original plist import, and the two native utility targets. The live smoke workflow exercises the new Preferences controls and checks the rendered separator patterns and glass mask.

### Spacing and translucency verification

- All 63 automated assertions and the live GUI smoke test passed on Ventura. The smoke test checks the new Layout commands, equal flexible widths on the display, the three separator patterns, the glass mask alpha, and unchanged foreground view opacity.
- Launchpad and Mission Control resolve to their Ventura system bundles. The smoke test adds both tiles without opening either system view.
- Refreshed the signed per-user app and verified its Launchpad entry. The installed executable matches the tested project build. The smoke test used in-memory preferences and left the native Dock and login settings alone.

## Tile-anchored feedback and Downloads foreground preview

- Added tile-relative bounces for Accessibility-exposed background dialogs and sheets, and a file arrival animation aimed at the Downloads tile. The overlay follows live icon geometry and respects Reduce Motion. The newest accessible file is drawn in front of the native Downloads folder icon.
- Downloads watching uses local directory events, filters partial downloads, and waits for apparent file stability. The Behavior checkbox enables background previews and arrival cues. Opening the fan also updates the foreground preview.
- A background Ventura probe made a real `requestUserAttention` call. Dock opened its own animation window and exposed no requesting app identity in public window metadata or the probed notifications. The initial app-dialog relay used public Accessibility events.
- Ventura’s `lsappinfo` listener subsequently exposed the exact Launch Services event and requesting process for both informational and critical requests. The app now uses a read-only, Intel Ventura-gated listener for that event, with a fallback to Accessibility dialogs if the listener is unavailable. Docky Lite draws its own animation and does not change the system Dock’s behavior.
- Verified 73 automated checks and the installed Ventura GUI smoke test. The tests cover completed-file detection, ignoring partial downloads, refreshing the foreground preview after removal, and animation alignment after moving the panel. A background probe issued real informational and critical attention requests and cancellations, and the installed Docky Lite instance animated the requesting process’s actual tile.
- Refreshed the signed per-user app and kept the Launchpad entry. The smoke tests left the live Downloads folder, login preferences and native Dock settings untouched.

## Application icon

- Created an original navy and frosted-glass application icon with Core Graphics after the built-in image generator could not connect. The checked-in icon contains all ten standard macOS representations through 1024 pixels. Its source generator is in `scripts/make-app-icon.swift`.
- Bundled the icon, re-signed the app, and refreshed the per-user Launchpad installation. Finder resolved the installed custom icon. All 73 automated checks and the installed Ventura GUI smoke test passed.

## Drag-and-drop layout editing

- App tile centers accept grouping and folder membership drops. Tile edges accept reorder and insertion drops. A folder member can be reordered, moved to another folder, made a standalone pin, or dragged away to remove it.
- Releasing a tile away from the dock and its open folder removes it from the saved layout. Apps and files remain on disk. The dock background menu restores removed system tiles and can show removed running apps again.
- The Ventura GUI smoke test exercises AppKit drop destinations and source completion handlers using fixture drags. It verifies edge reorder, center grouping, adding an application bundle, folder member reorder and transfer, cancellation and removal. Physical pointer drag testing was unavailable on this desktop connection.
- Project briefs, private layouts and exports, upstream reference files, and build outputs are excluded from the repository. See the README for setup and usage.
- Verified 90 assertions and the GUI smoke test on the installed Ventura build. A clean checkout without local inputs passed its 82 applicable assertions. Remote Desktop Commander confirmed the installed signature, matching executable and Launchpad entry. The smoke instance left the live Dock, login items, and saved layout alone.

## Trash icon reliability

- Ventura can deny enumeration and event-only access to the home Trash while returning its directory entry count. Docky Lite now uses that count, ignores Finder's metadata entry, and falls back to directory enumeration if metadata is unavailable.
- File events keep the icon current when allowed. If watching is unavailable, the dock refreshes the state every two seconds while visible and checks immediately when revealed.
- The signed per-user app passed 99 assertions and the Ventura GUI smoke test. The tests cover empty and full states, folder recreation, and the visible-only refresh when file events are denied. Remote Desktop Commander confirmed the installed app reported the live Trash state without editing it.

## Inline folder background

- Expanded inline folders draw a rounded, shaded inset behind their app tiles. The inset follows the rollout and leaves the collapse control clear.
- The installed Ventura build passed 99 assertions and the GUI smoke test. Smoke coverage verifies the backdrop renders, stays within the member tiles, and disappears when the inline folder closes.

## Ventura 1.0.0 release candidate

- The portable preview keeps data in the user's Application Support directory. The archive contains the app, GPLv3 license, and credits. It carries no project path, private layout, or upstream reference checkout.
- Local input reads reject symbolic links, special files, and oversized payloads. Stored dimensions are bounded before AppKit draws the dock. The native Dock journal validates its directory and rejects invalid preference values before changing the Dock.
- Verified the ZIP checksum, app signature and Hardened Runtime flag, x86_64 architecture, macOS 13.0 deployment target, and 105 tests. The GUI smoke test passed on Ventura 13.7.8 using the extracted app and its clean release layout.
- The Mac has no valid Developer ID signing identity. Gatekeeper declined the ad-hoc-signed preview. The release includes a local source-build path and makes the signing limitation clear.

## GitHub release

- The reviewed change set matched the GitHub pull request diff and was merged. The README and release notes credit open-source Docky and OpenAI Codex. [Release review](https://github.com/szulmack/DockyLite/pull/1).
- The public Intel Ventura preview points at the reviewed source. Anonymous downloads of the ZIP and its checksum matched both verified build artifacts. [Docky Lite v1.0.0](https://github.com/szulmack/DockyLite/releases/tag/v1.0.0).

## Dock background controls

- Appearance preferences offer System, Light, Dark, and Custom Color. The native color picker saves an sRGB tint, and Darkness and Background Transparency are independent.
- Existing layouts retain their transparency and default to System with zero added darkness. The controls affect the dock background and preserve its icons and running indicators.
- The signed per-user app passed 107 assertions and the Ventura GUI smoke test. Verification exercised all appearance modes, sampled the custom tint and its darkened result, and checked that transparency remains independent.

## Multiple inline folders

- Inline folders open independently. The dock fits the visible display as their app groups expand, and each group keeps its own shaded backdrop and drag targets. Closing a folder leaves the others open.
- Ventura smoke coverage verifies two open groups, an app that appears in both folders, cross-folder drop targeting, rapid toggling during rollout, and closing each group independently. All 107 assertions passed.
- Updated the existing Launchpad copy in `/Applications` with the same signing requirement and project layout path. The previous app is backed up under the ignored `Build` directory.

## Inline group contrast

- Inline groups use a stronger light or dark tint and a contrasting edge. The fill keeps enough opacity to distinguish each group even with high dock transparency.
- All 107 assertions and the Ventura GUI smoke test passed. The smoke test samples the rendered fill in Light, Dark and Custom Color, including a darkened custom background at 90% transparency. The existing app in `/Applications` was updated with its signing requirement preserved.

## Inline group padding and shading

- Centered the combined icon and running indicator within each inline group. Indicators sit inside the group with balanced vertical padding. The group uses a softer gray wash and a thin border.
- All 107 assertions and the Ventura GUI smoke test passed. The smoke check verifies the padding and tint at high transparency, including with larger icons. The existing app in `/Applications` was updated with its signing requirement preserved.

## Item spacing

- **Preferences › Appearance › Item Spacing** adds up to 24 pt between dock items, including separators. Existing layouts start at 0 pt. The former Icon Padding slider is now **Icon Inset**.
- All 110 assertions and the AppKit smoke test passed on Ventura 13.7.8. The GUI test increased spacing by 16 pt, checked the distances on both sides of the separator and between icons, and verified the icons kept their rendered size before fit-to-width scaling.
- Updated the signed copy in `/Applications`. It loads the change on its next launch.

## Background blur

- **Preferences › Appearance › Background Blur** blends in the macOS glass material from 0% to 100%. Existing layouts start at 100%. The background tint and border are drawn separately, and the control follows macOS Reduce Transparency.
- All 114 assertions and the Ventura GUI smoke test passed. The smoke test checks the material mask at 0%, 40%, and 100% and verifies that the tint and darkness are preserved across those settings.
- Updated the signed copy in `/Applications`. The updated preferences appear on its next launch.

## Full blur at high transparency

- **Background Blur** controls the strength of the AppKit material. **Background Transparency** adjusts the tint and shading. The material now reaches full strength even when the tint is very transparent.
- All 114 assertions and the Ventura GUI smoke test passed. A temporary window test measured generated stripes behind the dock material. At 68% transparency, stripe contrast measured 0.618 with blur off, 0.421 with the previous maximum, and 0.000 at the corrected 100%. At 90% transparency and 100% blur, it measured 0.004.
- Updated and restarted the signed copy in `/Applications` with Background Blur set to 100%.

## On-demand window thumbnails

- Enable **Show window thumbnails on hover** in Preferences › Behavior. A short hover requests one set of snapshots for the running app. Screen Recording allows previews and Accessibility enables raising the selected window.
- All 115 assertions and the Ventura GUI smoke test passed, including capture of the app’s own Preferences window, thumbnail sizing, selection callbacks and pointer travel across the panel gap. Precise window raising depends on Accessibility access.
- Verified the signed replacement in /Applications and its running process after restart.

## Stage Manager thumbnails

- Switched hover previews to ScreenCaptureKit’s desktop-independent window filter. A worker requests one complete frame per eligible window, stops on timeout and skips remaining captures when the hover ends. A unique title can identify a window that moved during activation.
- All 115 assertions and the Ventura GUI smoke test passed with Stage Manager enabled. The smoke test captured Docky Lite’s Preferences window through ScreenCaptureKit and checked sizing and selection. The user confirmed that previews of inactive Stage Manager windows work on Ventura.
- Verified the signed copy in /Applications after restart.
