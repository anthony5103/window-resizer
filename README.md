# Window Resizer

A macOS menu bar app that resizes the active window to a region of a customizable grid, plus one-key snapping to halves and full screen.

<img width="810" height="1046" alt="image" src="https://github.com/user-attachments/assets/748d6807-353e-4465-add3-534f7b1b385b" />

## Features

- **Menu bar app**: no Dock icon; click the `#` icon to open the grid
- **Customizable grid**: 1x1 to 8x8 (rows x columns), default 4x4, remembered between launches
- **Visual selection**: click or drag across cells to choose a region
- **Quick snap**: left, right, top, bottom and full-screen buttons
- **Global hotkeys**: ⌘⌥ + arrow keys, ⌘⌥F (the key press is consumed, so it never reaches the frontmost app)
- **Multi-display aware**: the window is placed on the display it's currently on
- **Launch at login**: one toggle in the right-click menu

## Requirements

- macOS 14 (Sonoma) or later
- Xcode 16 or later (developed and tested with Xcode 27)
- An Apple ID added to Xcode for code signing (see [Signing](#signing))

## Setup

### 1. Build

```bash
git clone https://github.com/anthony5103/window-resizer
cd window-resizer
```

Tell the build which team to sign with. Either open `WindowResizer.xcodeproj` in Xcode and pick your **Team** under the **WindowResizer** target > **Signing & Capabilities**, or create `Config/Local.xcconfig` (gitignored):

```
DEVELOPMENT_TEAM = YOURTEAMID
PRODUCT_BUNDLE_IDENTIFIER = com.yourname.WindowResizer   # optional
```

Then build:

```bash
xcodebuild -project WindowResizer.xcodeproj -scheme WindowResizer \
  -configuration Release -derivedDataPath build build
```

The app is produced at `build/Build/Products/Release/WindowResizer.app`. (Pressing ⌘R in Xcode also works, but runs the app from Xcode's own build folder.)

### 2. Install

```bash
cp -R build/Build/Products/Release/WindowResizer.app /Applications/
open /Applications/WindowResizer.app
```

Install it in `/Applications`: launch at login remembers the app's location. To update later, quit the app from its right-click menu, repeat steps 1 and 2, and relaunch.

### 3. Grant Accessibility access

On first launch macOS asks for Accessibility access, which is required to move other apps' windows. If the prompt doesn't appear, click the menu bar icon and choose **Open Settings**. Enable **Window Resizer** in **System Settings > Privacy & Security > Accessibility**. Until access is granted the menu bar icon shows a warning triangle; the app re-checks when you grant it and whenever you open its menu.

### 4. Launch at login (optional)

Right-click the menu bar icon and choose **Launch at Login**. You can also manage it in **System Settings > General > Login Items**.

## Usage

1. Click the window you want to resize.
2. Click the `#` menu bar icon.
3. Click or drag across grid cells, then press **Resize Window**.

Right-click the icon for grid presets, Launch at Login and Quit.

### Quick snap hotkeys

| Shortcut | Action |
| --- | --- |
| ⌘⌥← | Left half |
| ⌘⌥→ | Right half |
| ⌘⌥↑ | Top half |
| ⌘⌥↓ | Bottom half |
| ⌘⌥F | Fill the screen's visible area |

## Signing

macOS ties the Accessibility permission to the app's code-signing identity, so signing matters here:

| Setup | Result |
| --- | --- |
| Apple Development certificate (your own Apple ID in Xcode) | Stable identity: the permission survives rebuilds and updates. A free Apple ID should work (Xcode creates a "Personal Team"); this project has been tested with a paid-account certificate. |
| No team configured | The build fails with "Signing requires a development team". Pick a team as described above. |
| No Apple account (ad-hoc) | Builds with `DEVELOPMENT_TEAM= CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual`, but each rebuild gets a new identity, so you must remove and re-add the app in the Accessibility list after every rebuild. |

The app runs without the App Sandbox, which would block control of other apps' windows, and with the hardened runtime enabled. Sharing a prebuilt `.app` with other people requires Developer ID signing and notarization (the paid Apple Developer Program); otherwise Gatekeeper blocks it.

## Project structure

```
WindowResizer.xcodeproj
Config/Base.xcconfig            Shared build settings (bundle ID, team override hook)
WindowResizer/
├── WindowResizerApp.swift      App entry point, menu bar item, popover, right-click menu
├── AppModel.swift              Observable state: grid size (persisted), permission, launch at login
├── WindowManager.swift         Accessibility API: find, move and resize windows
├── FrameCalculator.swift       Pure grid / snap geometry (top-left coordinates)
├── HotkeyManager.swift         Global hotkeys via Carbon RegisterEventHotKey
└── GridSelectionView.swift     SwiftUI grid and quick-snap UI
```

## Troubleshooting

**Window doesn't resize**
- Check that Accessibility access is enabled (the icon shows a warning triangle when it isn't).
- If you rebuilt with a different signing identity, remove Window Resizer from the Accessibility list and add it again.
- Full-screen windows and windows that don't allow resizing are skipped; the popover shows why.

**Hotkeys don't work**
- Another app may already own the same shortcut, or a second copy of Window Resizer is running. Quit the other copy.

**Launch at login does nothing**
- Make sure the app is in `/Applications`, then toggle it again. If macOS asks for approval, allow it in **System Settings > General > Login Items**.

**Upgrading from the old `build.sh` version**
- Remove the old LaunchAgent and binary:
  ```bash
  launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.windowresizer.plist
  rm ~/Library/LaunchAgents/com.windowresizer.plist
  sudo rm /usr/local/bin/WindowResizer
  ```
- Remove the old `/usr/local/bin/WindowResizer` entry from the Accessibility list.
