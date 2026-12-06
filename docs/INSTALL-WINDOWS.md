# Installing Desktop Cats on Windows

![Desktop Cats](../branding/logo-wordmark.png)

## What you need
- Windows 10 or Windows 11
- Nothing else. Desktop Cats uses the Microsoft .NET Framework 4.8, which is already part of Windows 10 (version 1903 or newer) and Windows 11.

## Install
1. Download **`DesktopCats-Setup-1.0.0.exe`** from [codewithgunnar.com](https://codewithgunnar.com).
2. Double-click the downloaded file.
   - If Windows shows **"Windows protected your PC"**, click **More info**, check that the publisher or file name is Desktop Cats, then click **Run anyway**.
     Windows shows this warning for apps it hasn't seen many times before.
3. Choose who to install for:
   - **Install for me only** (recommended). No administrator password needed.
   - **Install for all users** asks for administrator permission.
4. Read and accept the licence agreement, then click **Next**.
5. Choose your options:
   - **Start Desktop Cats when I sign in to Windows** (on by default)
   - **Create a desktop shortcut** (off by default)
6. Click **Install**, then **Finish**. Snow and Maple appear on your taskbar.

## Using it
- **Right-click a cat**, or the cat icon in the system tray next to the clock, to open the menu. If you don't see the tray icon, click the **^** arrow.
- **Settings…** sets how often the cats walk, nap, play, climb and more.
- To add your own cats, open **Cats on screen → Open cats folder…** and drop sprite sheets into the folder.
- To start the cats later, open **Desktop Cats** from the Start menu.

## Update
Download the new installer and run it. It replaces the old version and keeps your settings and cats. If the cats are running, the installer asks to close them first.

## Uninstall
1. Open **Settings → Apps → Installed apps** (Windows 11) or **Settings → Apps → Apps & features** (Windows 10).
2. Find **Desktop Cats**, then click **Uninstall**.
3. Choose whether to also delete your cats folder and settings.

## Silent install (IT administrators)
```
DesktopCats-Setup-1.0.0.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /CURRENTUSER
DesktopCats-Setup-1.0.0.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /ALLUSERS   (run as administrator)
DesktopCats-Setup-1.0.0.exe /VERYSILENT /MERGETASKS="!startup"                   (don't add the start-up entry)
```
Silent uninstall: `"%LOCALAPPDATA%\Programs\Desktop Cats\unins000.exe" /VERYSILENT` (per-user install) or `"%ProgramFiles%\Desktop Cats\unins000.exe" /VERYSILENT` (all users). A silent uninstall keeps the user's cats and settings.

## Troubleshooting
| Problem | Fix |
|---|---|
| "Desktop Cats needs the Microsoft .NET Framework 4.8" | Install it from [Microsoft](https://dotnet.microsoft.com/download/dotnet-framework/net48), or run Windows Update, then run the installer again. |
| The cats disappeared | They hide during fullscreen games and videos. Also check the tray menu for **Show the cats now**. |
| No cats at all after starting | Look for the tray icon. If it's there, open **Cats on screen** and tick a cat. |
| A sprite sheet I added doesn't show up | **Cats on screen → Couldn't use…** lists the files that can't be used and why. |

## Privacy
Desktop Cats works entirely offline and collects no personal data. See [PRIVACY.txt](../legal/PRIVACY.txt).

---
Desktop Cats © 2026 Gunnar Mallon (DeafC4t) · [codewithgunnar.com](https://codewithgunnar.com)
