# Desktop Cats for macOS

The macOS version of Desktop Cats, written in Swift (AppKit, with a SwiftUI settings window).
It does the same things as the Windows app and reads the same sprite sheets, in the same format.
The Windows code in `../src` is separate and wasn't changed for this port. The default cats come from `../assets/defaults`, which both versions share.

- macOS 13 Ventura or later. Universal app (Apple silicon and Intel).
- Sandboxed, signed and set up for the App Store, Developer ID (notarised DMG) and plain ad-hoc builds.

## Build and run

You need Xcode 16 or later (from the App Store). Run this once after installing it: `sudo xcode-select -s /Applications/Xcode.app`.

```bash
cd macos
./build.sh          # -> dist/Desktop Cats.app and dist/DesktopCats-1.0.0.zip
open "dist/Desktop Cats.app"
```

You can also open `DesktopCats.xcodeproj` in Xcode and press ⌘R.
Debug builds load sprite sheets very slowly (about 7 s per sheet, because there are no optimisations). Use Release (`./build.sh`, or *Product → Scheme → Edit Scheme → Run → Release*) to see the real speed.

The app has **no Dock icon**. It lives in the **menu bar** (the cat icon). That menu works like the Windows tray menu. You can also **right-click (or control-click) a cat** to get the same menu for that cat.

## Sharing it

| What | Command | What friends see | What you need |
|---|---|---|---|
| Quick zip | `./build.sh` | A warning the first time they open it | Nothing |
| Notarised DMG | `./build.sh dmg` | Opens normally, no warnings | Apple Developer Program |
| Mac App Store | `./build.sh appstore` | A normal App Store app | Apple Developer Program, App Store review |

### 1. Quick zip (free)
Send `dist/DesktopCats-<version>.zip`. Your friend should:
1. Unzip it and drag **Desktop Cats** into *Applications*.
2. Open it. macOS says it can't check the app for malware. Click *Done*.
3. Go to *System Settings → Privacy & Security*, scroll down and click **Open Anyway** next to "Desktop Cats".

They only need to do this once.

### 2. Notarised DMG (recommended for friends)
This is a signed disk image that opens without warnings on any Mac. You can put it on a website, too.

One-time setup:
1. Join the [Apple Developer Program](https://developer.apple.com/programs/) (99 USD/year).
2. In Xcode, go to *Settings → Accounts*, add your Apple ID, select your team and click *Manage Certificates → + → Developer ID Application*.
3. Create an app-specific password at [account.apple.com](https://account.apple.com) (*Sign-In and Security → App-Specific Passwords*), then store it for the notary tool:
   ```bash
   xcrun notarytool store-credentials desktopcats --apple-id <your Apple ID> --team-id <TEAM_ID>
   ```

Every release:
```bash
TEAM_ID=ABCDE12345 NOTARY_PROFILE=desktopcats ./build.sh dmg
# -> dist/DesktopCats-<version>.dmg (signed, notarised, stapled)
```

### 3. Mac App Store
The app is already set up for the store:
- It runs in the App Sandbox.
- It has a privacy manifest (`PrivacyInfo.xcprivacy`) and declares no encryption.
- It is in the Entertainment category.
- "Open at Login" uses `SMAppService` and is off until the user turns it on (App Store rule 2.4.5).
- It has no private APIs and asks for no permissions. It has one sandbox exception: **read-only access to the Dock's settings file** (`~/Library/Preferences/com.apple.dock.plist`), used to work out how wide the Dock is so the cats know where its ends are. Explain this in the review notes (below). If Apple asks you to remove it, delete that entry from `Config/DesktopCats.entitlements`; the cats then treat the whole bottom of the screen above the Dock as the floor, as in the first version.

One-time setup:
1. Apple Developer Program, with your account added in Xcode (steps 1–2 above; you don't need the Developer ID certificate).
2. In [App Store Connect](https://appstoreconnect.apple.com), go to *Apps → + → New App*:
   - Platform: macOS.
   - Name: "Desktop Cats" (or another name if that one is taken).
   - Bundle ID: `com.deafc4t.desktopcats`. If it isn't listed, run `./build.sh appstore` once and it gets registered.
   - SKU: anything.
3. Fill in the listing:
   - **Privacy Policy URL** (required). A short page saying the app collects no data is enough. Under *App Privacy*, answer "Data Not Collected".
   - **Screenshots**: at least one, 16:10 (for example 2880×1800 or 1440×900), showing the cats on a desktop.
   - Description, keywords, support URL (for example codewithgunnar.com), age rating (4+), price.
   - **Review notes**, so the reviewer can find everything: *"Desktop Cats is a menu bar app (no Dock icon). The cats appear on the desktop right after launch. Click the cat icon in the menu bar, or right-click a cat, for the menu and Settings. Custom cats can be added with Add Cats… or by dropping PNG sprite sheets onto the Settings window. The app reads the Dock's preferences file (read-only) only to calculate the Dock's width, so the cats can walk along the top of the Dock and hop off its ends. Nothing is modified, stored or sent."*

Every release:
```bash
TEAM_ID=ABCDE12345 ./build.sh appstore          # archive, sign and upload
TEAM_ID=ABCDE12345 UPLOAD=0 ./build.sh appstore # or: just make dist/*.pkg (upload with Transporter)
```
The build number is set to a timestamp automatically, because each upload needs a higher one. For a new version, change `MARKETING_VERSION` in the project (Xcode: target → *General → Version*).
After processing (10–30 minutes), the build appears in App Store Connect. Test it with TestFlight, then attach it to the version and click *Submit for Review*.

You can also do all of this from Xcode: *Product → Archive → Distribute App*.

## Differences from Windows

| | Windows | macOS |
|---|---|---|
| Where the cats walk | The taskbar | On top of the Dock, and on the bottom edge of the screen to either side of it. Cats hop off the Dock's ends and back up again. If the Dock is hidden or at the side, the whole bottom of the screen is the floor. The menu bar is the top of the screen. |
| Menu | Tray icon | Menu bar icon (and right-click a cat) |
| Cats folder | Next to the exe or `%APPDATA%` | `~/Library/Containers/com.deafc4t.desktopcats/Data/Library/Application Support/Desktop Cats/Cats`. The sandbox requires this location. *Open Cats Folder…* opens it in Finder. |
| Adding cats | Copy files into the folder | The same, or use **Add Cats…** in the menu, or **drop PNGs onto the Settings window** (the app copies them into its folder) |
| Settings | `settings.ini` next to the exe | The same format, in the app's container (`…/Application Support/Desktop Cats/settings.ini`) |
| Full-screen apps | Cats hide | Cats hide when the app you're using covers the screen. Native full-screen apps have their own Space, and the cats don't go there. |
| Spaces | (none) | The cats appear on every Space (desktop) |
| Windows the cats use | Any window with room above it | The same. Most Mac windows fill the space between the menu bar and the Dock, and those have no room for a cat on top. Make a window smaller (or move it down) and the cats will climb it, sit on it and jump between windows. |

Everything else is the same as on Windows: behaviours, climbing windows, two-cat interactions, activity mixes, temperaments, sizes and energy levels, notifications, and live reload of the cats folder. The sprite sheet rules in the [main README](../README.md) apply unchanged.

## Project layout

```
macos/
  build.sh                        builds the zip, DMG or App Store upload
  DesktopCats.xcodeproj           Xcode project (files in DesktopCats/ are picked up automatically)
  Config/DesktopCats.entitlements sandbox: files the user picks, plus read-only access to the Dock's settings
  DesktopCats/
    main.swift                    entry point (menu bar app, no Dock icon)
    Core/                         platform-independent logic, ported from ../src
      Geometry.swift  Mix.swift  Settings.swift  SheetLoader.swift  Sprites.swift
      Library.swift   Cat.swift  Behaviors.swift Interactions.swift
    Platform/
      World.swift                 screens, floors (Dock and screen bottom), other apps' windows (ledges and walls)
      CatWindow.swift             one transparent, click-through window per cat (Core Animation layers)
      CatApp.swift                app lifecycle, timers, menus, folder watching, notifications
    UI/SettingsView.swift         settings window (SwiftUI)
    Assets.xcassets               app icon (made by tools/make_icons.swift from ../branding)
    PrivacyInfo.xcprivacy         privacy manifest required by the App Store
  tools/make_icons.swift          regenerates the app icon: swift macos/tools/make_icons.swift (run from the repo root)
```

Other apps' windows are found with `CGWindowListCopyWindowInfo`. It works inside the sandbox and needs no Screen Recording or Accessibility permission.

### Developer options
Pass these options to the app binary (`"dist/Desktop Cats.app/Contents/MacOS/Desktop Cats" --demo`). The app is sandboxed, so file paths must be inside its container, for example `~/Library/Containers/com.deafc4t.desktopcats/Data/snap`.
- `--report [file]`: analyse the cats folder, print what the app makes of every sheet (grid, rows, pair matching) and the windows it sees, then quit.
- `--demo`: run through the behaviours and interactions quickly.
- `--climbtest`: make the cats climb windows over and over.
- `--snapshot <dir>`: write each cat window's picture and a step log four times a second (useful for checking the drawing without screenshots).
