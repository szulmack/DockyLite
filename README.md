# Docky Lite

A floating app dock for Intel Macs running macOS Ventura. Launch apps, see what is running, and keep related apps together in folders that unfold right on the dock.

Built with [OpenAI Codex](https://openai.com/codex/) using the open-source [Docky](https://github.com/josejuanqm/docky) project as the starting point for the design and layout format. See the [credits](CREDITS.md) for the upstream author and license.

- **Make room for what you use.** Pin apps, group them by dragging one onto another, and arrange the dock with separators and flexible spacers.
- **See what belongs together.** Inline folders use a shaded backdrop to separate their apps. Downloads fans out recent files, and Trash reflects the state of the home Trash.
- **Keep the desktop clear.** Auto-hide, use the display under the pointer, and choose how Docky Lite behaves in Spaces and fullscreen.

Docky Lite uses AppKit and Foundation. It runs locally and keeps its layout on your Mac.

## Install on Ventura

Get the Intel preview archive from [the Ventura 1.2.0 preview](https://github.com/szulmack/DockyLite/releases/tag/v1.2.0). Verify the download from the folder containing the ZIP and its checksum file:

```sh
shasum -a 256 -c DockyLite-1.2.0-macos-ventura-x86_64.zip.sha256
```

The check prints the archive filename followed by `OK`. The preview ZIP is ad-hoc signed. If Gatekeeper declines to open the downloaded app, use the source build below. The preview was tested on macOS 13.7.8 with Swift 5.8.1 Command Line Tools.

With the existing app quit, unpack the preview and move **Docky Lite.app** into your user Applications folder. The preview stores its data in `~/Library/Application Support/Docky Lite/`. Quit the source build before opening a preview copy.

## Build and launch from source

On an Intel Mac running macOS Ventura, install the Swift 5.8.1 Command Line Tools if needed. Confirm `swiftc --version` reports Swift 5.8.x and an x86_64 Apple target. Clone the project for a first build:

```sh
git clone https://github.com/szulmack/DockyLite.git
cd DockyLite
./build.sh
open "Build/Docky Lite.app"
```

The build prints the path to the signed application. To add Docky Lite to Launchpad or refresh its existing entry, quit Docky Lite and run `./build.sh --install-user`. This copies the app to `~/Applications/Docky Lite.app`. Both source-build copies use the same local layout in the project directory.

Move the pointer to the center of the screen’s bottom edge to reveal Docky Lite. If the native Dock takes up space at the bottom, Docky Lite sits above it. Right-click a tile or the dock background and open **Docky Lite › Preferences…**.

## Preferences

- **Appearance** controls sizing, corner radius, and running-app indicators. Under **Background**, choose **System**, **Light**, **Dark**, or **Custom Color**, then use the color swatch for a custom tint. **Background Transparency** controls how much tint and shading the dock adds. **Darkness** shades the chosen background. Icons, separators and running indicators keep their own opacity.
- **Background Blur** sets how strongly the dock blends in the macOS glass effect. Use **0%** for a clear backdrop, **50%** for a softer effect, or **100%** to fully blur the background, even at high transparency. macOS disables this control while **Reduce Transparency** is on.
- In **Appearance**, raise **Item Spacing** to widen the gaps between icons, separators, and other dock items. Start at **8 pt** to see a wider gap, or return to **0 pt** for the original layout. **Icon Inset** controls how much room an icon has inside its tile. The dock scales as a whole when it reaches the available screen width.
- **Behavior** controls auto-hide and its delay, display following, Spaces and fullscreen visibility. Tick **Start at login and hide the macOS Dock** to do both. If Ventura requests approval, use **Open Login Items…** in that tab.
- **Layout** adds fixed spacers, flexible spacers, separators, Launchpad and Mission Control. Flexible spacers share the remaining display width and shrink to the configured spacer width before the dock scales down. Right-click a tile to insert a spacer after it or remove a spacer. **Create folders by dropping one app onto another** is enabled by default.
- Choose **Thin Line**, **Bold Line** or **Dots** as the default separator style in **Layout**. A separator’s context menu can override its style.

## Use

- Click an app to launch, focus or reopen it. The white pill indicates a running app. Unpinned running apps appear together in a shaded group.
- Click an app folder to roll out its grid above the dock. Right-click a folder and choose **Use Inline Rollout**, then click it to show its apps along the dock. Open another inline folder to show both at once. Each folder has its own softly shaded group. Running indicators sit inside the group below the app icons. Click an open folder’s chevron to close just that folder. Only installed, launchable apps are shown. Unresolved entries stay in the local layout in their original order.
- Click Downloads to fan up to seven recent files out of the Downloads icon. The most recent file is shown in front of the folder. Click a file’s icon or name to open it, or **Open in Finder** to see the full folder. Trash opens the home Trash in Finder and switches between the native empty and full icons as that folder changes. Docky Lite uses Trash directory metadata to determine the icon state. If macOS blocks file notifications, the icon refreshes every two seconds while the dock is visible. The tooltip reports if macOS also blocks determining the state.
- Drag an app onto the center of another app to group them in a new folder called **Apps**. Right-click the folder and choose **Rename Folder…**. Dropping on a tile edge reorders the dock. A blue outline marks a grouping target and a blue line marks an insertion point.
- Drop an app onto an existing folder to add it. In an open folder, drag on either side of a member to set the order. Drag a member onto another folder to move it, or onto an insertion line in the pinned section to make it a standalone pin. Apps can also be dragged in from Finder.
- Release a tile or folder member well outside the dock and its open folder to remove it from Docky Lite. Press **Esc** to cancel. A drag-off leaves installed apps and files on disk. Right-click the dock background for **Restore Finder**, **Restore Downloads**, **Restore Trash**, or **Show Removed Running Apps** when applicable. Drag an app in from Finder to pin it again.

## Window thumbnails

Open **Preferences › Behavior** and tick **Show window thumbnails on hover**. If prompted by the button below it, choose **Allow Screen Recording for Thumbnails…**. In **System Settings › Privacy & Security › Screen Recording**, allow Docky Lite and reopen the app if Ventura asks. Enable **Window Switching** in Behavior for precise window selection with Accessibility.

Pause over a running app’s dock icon for about half a second. With Stage Manager on, try an app in the side strip. Each preview should show the window’s contents at the normal thumbnail size. Click a thumbnail to bring its window forward. Scroll sideways for more windows. Moving away closes the strip.

Docky Lite asks ScreenCaptureKit for each window independently of its desktop position. It stops after one complete frame or a short timeout and keeps the thumbnails in memory. Minimized windows, other Spaces and protected content may be unavailable.

Without Screen Recording access, ordinary dock clicks still work. Without Accessibility, a thumbnail click activates the app. Untick the checkbox to turn off previews. You can revoke Screen Recording in the same System Settings pane.

## Import and reset your layout

A fresh checkout starts with Finder, Downloads, Trash, and eligible running apps. To import a previous Docky layout, place your own export at `Reference/Docky.plist` before first launch. Docky Lite uses the active profile when the top-level lists are absent. It keeps unavailable apps in the saved folder membership and maps the exported trailing folder to Downloads.

Drag and preference changes are saved in `.local/layout.json`. To reset, quit Docky Lite and run `mv .local/layout.json .local/layout.backup.json` from the project directory, then relaunch. Docky Lite will read the optional import again or start with its defaults. For the preview, use `~/Library/Application Support/Docky Lite/Reference/Docky.plist` for the export and `~/Library/Application Support/Docky Lite/layout.json` for the saved layout. The export and runtime state are kept out of Git.

## Permissions and rollback

- To check which Trash state the current build can see, run `"Build/Docky Lite.app/Contents/MacOS/DockyLite" --trash-status` from the project. It prints `empty`, `full`, or `unavailable`. It reads metadata or checks for an entry without listing filenames in the output.

- **Accessibility is optional.** Choose **Enable Window Switching…** and allow Docky Lite under **System Settings › Privacy & Security › Accessibility** to restore minimized windows and cycle exposed windows in the frontmost app. Launch Services still launches and reopens apps without the grant. You may need to re-enable the locally signed app after rebuilding.
- **Downloads access is optional.** Open the fan to show the current file preview. Under **Behavior**, enable **Watch Downloads for previews and new files** to keep the preview current and animate settled files onto the Downloads tile. Ventura may ask for folder access. Finder can still open Downloads if access is declined.
- On Intel Ventura, Docky Lite listens for the system’s app-attention requests and bounces the requesting app’s tile or highlights its enclosing folder. Its own animation follows the tile as the dock moves. Supported background dialogs and sheets provide an Accessibility fallback if the Ventura listener is unavailable. The system Dock keeps its own behavior.
- The system Dock is visible by default. The Behavior checkbox and **Hide macOS Dock for This Session…** use an extended auto-hide delay and restart the native Dock. Your prior settings return when you uncheck the option, choose **Restore macOS Dock** for a manual session, quit, or the app crashes. The recovery file also lets the next launch restore settings if the watchdog itself stops or the Mac restarts. Uncheck start at login and quit before moving or deleting the installed app or project.
- If the system Dock has not returned after a failed session, quit Docky Lite and run the recovery command for the same copy that hid it. The command uses that copy’s saved journal. To remove the app, quit it, disable its login option if enabled, and revoke its optional Accessibility grant. Move the app to Trash from Finder.

```sh
# Source build, from the project folder
"Build/Docky Lite.app/Contents/MacOS/DockyLite" --restore-native-dock

# Preview installed in your user Applications folder
"$HOME/Applications/Docky Lite.app/Contents/MacOS/DockyLite" --restore-native-dock
```

## Build and test

```sh
./build.sh
./test.sh
./test.sh --gui
```

Expect a line beginning with `Passed` for the automated assertions and a final `Docky Lite smoke check passed` line for the GUI run.

The GUI check requires a logged-in macOS desktop session. It launches a separate smoke-test instance and checks the dock, app grid, inline folder order, drag-and-drop callbacks, Preferences, and a fixture Downloads stack before exiting. It also checks native informational and critical attention requests from a background fixture app. Login-item registration and native Dock hiding are tested with fixtures. Recovery tests use mock preferences, including a watchdog test that kills a test owner process and checks that the fixture settings are restored. [Status and verification limits](STATUS.md).

The app icon is bundled from `Resources/DockyLite.icns`. To regenerate it locally and refresh Launchpad, run these commands from the project:

```sh
mkdir -p Build
swift -module-cache-path "$PWD/Build/module-cache" scripts/make-app-icon.swift Build/DockyLite.iconset
iconutil --convert icns --output Resources/DockyLite.icns Build/DockyLite.iconset
./build.sh --install-user
```

## Package the release

`./build.sh --release` builds an x86_64 preview with a macOS 13.0 minimum, enables Hardened Runtime, and writes the ZIP and its SHA-256 checksum under `Build/Release/`. The release target uses Application Support wherever the app is installed and includes the license and upstream credits. See the [security policy](SECURITY.md) for reporting and distribution details.

## License

GNU GPLv3. [License](LICENSE) and [upstream credits](CREDITS.md).
