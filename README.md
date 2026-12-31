# StageLeft

Preview an app’s windows in the Dock and switch between them with the keyboard.

[Website](https://rayout.github.io/stageleft/?lang=en) · [Download for Mac](https://github.com/rayout/stageleft/releases/tag/v0.3.6) · [32-second demo](https://rayout.github.io/stageleft/assets/stageleft-film.mp4) · [Русский](README.ru.md)

![Three sample windows in the StageLeft picker above the Dock](docs/assets/previews.jpg)

## StageLeft 0.3.6

In Settings → Keyboard, turn on “**Only apps with windows**” to skip apps with no open windows in ⌘Tab or ⌥Tab. Minimized windows still count.

App Dock comes back faster when you switch desktops. When it’s set to Always, double-clicking a window’s title bar leaves room for App Dock and Stage Manager.

Fixed delays when switching windows with <kbd>⌘ + &#96;</kbd> and reduced memory use for previews.

<img src="docs/assets/keyboard-filter.png" width="600" alt="Keyboard settings with “Only apps with windows” enabled.">

## Get started

1. Download the [universal DMG](https://github.com/rayout/stageleft/releases/download/v0.3.6/StageLeft-0.3.6-universal.dmg) or [ZIP](https://github.com/rayout/stageleft/releases/download/v0.3.6/StageLeft-0.3.6-universal.zip). Move StageLeft to Applications and open it.
2. Enable the Dock, keyboard switching or both. Choose **Set up access…** to let StageLeft read and focus windows through Accessibility. Where macOS offers access per app, include the apps you want to switch. Add the system Dock only if you use previews on it.
3. Choose “Titles only” during setup to switch windows without Screen Recording. Allow Screen Recording for previews. Return to StageLeft and check access. If macOS asks you to relaunch the app, open the same copy again.

The download targets macOS 14 or later and includes Apple silicon and Intel binaries. StageLeft is self-signed and hasn’t been notarized by Apple. macOS may block it or ask for access again after an update. You can also [build it locally](#build-from-source).

StageLeft follows your macOS language by default. To switch instantly, choose English or Русский in **Settings → General → Language**.

## App Dock

App Dock now hides the macOS Dock by default. To keep both, turn off **Hide the macOS Dock** in **Settings → App Dock → General**.

The macOS Dock briefly restarts to apply the change. Pause StageLeft, quit it, or turn off App Dock to restore your previous settings.

Right-click the grid to choose when the panel stays visible. In full screen, moving the pointer to the edge now brings it back reliably.

Pin apps, hold <kbd>⌥</kbd> and drag one icon onto another to group them, or click the grid to open [Apsio](https://rayout.github.io/apsio/?lang=en) if it’s installed.

Try different styles and hover effects in a live preview. Choose what a click does for each app.

Drag a file onto a window preview to bring that window forward, then drop the file into it.

In App Dock → Actions, turn on group previews, put recent apps first or hide duplicate icons.

Turn on “Switch through group windows” in Keyboard. Hold ⌘ and press the key to the left of 1 to cycle through the current app’s windows, then the rest of the group.

You can now launch apps with ⌘1–9. App Dock shows when an app needs attention and stays hidden over full-screen apps on a second display.

<img src="docs/assets/app-dock.png" width="600" alt="StageLeft settings for group previews, recent apps and separate app icons.">

## Pick a window

- **From the Dock** — hover over an app icon and click a thumbnail. Pause on a thumbnail for 0.4 seconds to see a larger snapshot. Moving away dismisses it without changing focus or rearranging the windows. You can move diagonally from the icon to the picker.
- **From the keyboard** — turn on Keyboard to let StageLeft handle <kbd>⌘</kbd> + <kbd>&#96;</kbd>. Tap to return to the last window. Hold ⌘ and press the grave key again to cycle. Use Shift to reverse direction or the arrows to select. Release ⌘ or press Return to switch. Escape cancels.
- **Choose an app.** In Keyboard, choose ⌥Tab or ⌘Tab to switch apps. Hold the modifier and press ↓ to pick a window. Release the modifier to switch.
- **Close one window** — click the red close button when available. The app handles its usual save prompt.
- **Customize** — set independent layouts, sizes, hover previews and delays for Dock and Keyboard. Choose Strip, Grid, Fan, Stack or List. You can reassign the shortcut and exclude individual apps.

StageLeft runs in the menu bar. Open it again from Applications to return to settings. Use the system Dock or the optional App Dock with Stage Manager on or off.

## What to expect

StageLeft uses Accessibility and the app’s Window menu to identify windows, including minimized windows. Some apps don’t expose all their windows. Switching to a different Space or group depends on macOS and the app. A window that has been closed or can’t be identified reliably may be unavailable.

The public build uses ScreenCaptureKit for previews. Hidden or minimized windows may only provide a tiny image or none at all. Small snapshots stay in the picker. You can still select a window by its title. The demo uses the real picker with illustrated sample windows.

Previews stay in memory only. Turn on Remember previews to keep a sharper snapshot when a window is hidden. Preload at launch takes one snapshot of each available window. Both options skip excluded apps and are off by default. StageLeft clears saved previews when you close the window, pause StageLeft, lock your Mac or revoke access. It never records audio or uploads screenshots.

In Settings → Updates, check now or turn on daily checks. A dot on the menu bar icon signals a new version. Downloads and installation are manual.

## Build from source

Use a Mac with Swift and the macOS 27.3 SDK or later. The build targets macOS 14. The app has no external package dependencies.

~~~sh
make test
make verify
open build/standard/StageLeft.app
~~~

`make universal` creates a ZIP in `build/distribution`. To also build the DMG and SHA-256 checksums, use Python 3 and the packaging dependencies.

~~~sh
python3 -m venv build/packaging
. build/packaging/bin/activate
python3 -m pip install -r Tools/dmg-requirements.txt
make dmg
~~~

The application has been exercised on an Apple silicon Mac. Both binary slices are checked during packaging. Runtime behavior on Intel and older macOS releases is unverified. See [the demo tools](Tools/Film/README.md) to render the website examples.

## More by rayout

[Apsio](https://rayout.github.io/apsio/?lang=en) puts apps and websites in a customizable grid with folders and keyboard shortcuts.
