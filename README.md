# Desktop Cats

![Desktop Cats](branding/logo-wordmark.png)

By **DeafC4t** (Gunnar Mallon) · [codewithgunnar.com](https://codewithgunnar.com)

Little cats that live on your Windows 10 desktop. It comes with **Snow** (a fluffy white cat) and **Maple** (a brown tabby).
You can add your own cats by dropping sprite sheets into a folder.

Install with **`DesktopCats-Setup-<version>.exe`** (see [docs/INSTALL-WINDOWS.md](docs/INSTALL-WINDOWS.md)), or just run **`DesktopCat.exe`**. It needs nothing else installed (it uses .NET Framework 4.8, which comes with Windows 10).

## The cats folder
On first start the app creates a **`Cats`** folder next to `DesktopCat.exe` (or `%APPDATA%\DesktopCat\Cats` if that location isn't writable) and puts the built-in cats in it.
Right-click a cat → *Cats on screen* → *Open cats folder…*

- **Every image in the folder is a cat, named after the file.** `Pebble.png` becomes a cat called *Pebble*.
- **Drop in a sheet** and the new cat jumps onto the screen within a couple of seconds.
  If you **change** a sheet, the cat updates where it stands. If you **delete** it, the cat leaves.
- **`Name + Name.png`** files are two-cat interaction sheets, e.g. `Maple + Snow.png`.
  You can have several for the same pair (`Snow + Maple.png`, `Snow + Maple 2.png`…).
- Files that can't be used are listed under *Cats on screen → Couldn't use…*, and a tray notification says why.
- If the folder has no cats at all when the app starts, Snow and Maple are put back.

### Single-cat sheets
A grid of equal cells with any number of frames per row (8, 16, …), on a transparent or plain one-colour background, with the cat **facing right**. One animation per row:

| Row | Animation | |
|---|---|---|
| 1 | Idle: sitting, blinking | required (frame 1 is the resting pose) |
| 2 | Walking | required |
| 3 | Running | |
| 4 | Sitting down (from standing) | |
| 5 | Sleeping, curled up | |
| 6 | Jumping (crouch, take-off, air, landing) | |
| 7 | Playing with paws, on its back | |
| 8 | Stretching | |
| 9 | Turning around (starts facing right, ends facing left) | optional: without it the cat flips |
| 10 | Climbing (wall on the cat's right) | optional: without it the cat only jumps onto windows |
| 11 | Scratching upwards (wall on the cat's right) | optional |
| 12 | Eating | optional |

The app finds the grid by itself, removes the background and stray pixels, lines up every row on its baseline, and scales each cat so all cats come out the same size. Pixel art stays crisp.

### Two-cat interaction sheets
Both cats in every frame, eight rows: **chase, chase, play, play-fight, greeting, grooming, grooming, stare-off**.
Which cat is on which side (matched by colour against the cats' own sheets), whether each is sitting, standing or lying (from the outline), and which way a chase runs are all worked out from the picture. Rows can have any number of frames. A sheet can be mirrored when needed, so either arrangement works.

## What the cats do
- Walk (turning around properly when they change direction), run (zoomies), hop, sit, blink, stretch, roll on their back to play, and nap curled up on the taskbar with little Zzz.
- **Scratch** the edges of the screen and the sides of windows that reach down to the taskbar.
- **Eat** from a little bowl now and then, or when you pick *Feed the cats*.
- **Chase your cursor:** move the mouse quickly near a cat and it runs over, crouches, wiggles its butt and pounces.
- **Climb windows:** a cat jumps onto the top edge of an open window, climbs up one of its sides (outside the window or in front of it, along its inner border), or leaps at a side that ends above the taskbar, grabs on and climbs the rest. It works from the taskbar and from the top of another window. Up top it rides along if you move the window, and falls off if the window closes, minimizes or gets covered.
  Maximized windows have no top edge to sit on. With nothing else to climb, a cat climbs partway up a screen edge or window side, clings there for a moment, then climbs back down or kicks off and drops.
- Walk across monitors. A cat drops down if the next screen's taskbar is lower, and **climbs back up** the edge between the screens later (sooner if the other cats or your cursor are up there).
- Get sleepier the longer they're active, and especially when you've been away from the mouse.
- **Two cats with an interaction sheet interact** every so often: greeting (nose touch), grooming each other, playing, chasing each other, stare-offs and play-fights.
  These chain naturally: a greeting can turn into grooming, and a stare-off can escalate into a play-fight that ends in a chase or with both cats walking off in a huff.
  A cat will also often curl up and nap next to another one.
- Each cat has its own temperament (some are lazier, some more playful), derived from its name.

## Interacting
| You do | The cat does |
|---|---|
| Click | meows, purrs with hearts, rolls over, hops or stretches |
| Click while it sleeps | jumps awake, startled |
| Click 4+ times quickly | hisses and runs away |
| Move the mouse back and forth over it (petting) | purrs, hearts, stays put and may roll over |
| Drag it | picks it up. Let go to drop it, or flick to throw it |
| Right-click a cat | opens the settings menu. Commands go to that cat |
| Right-click the tray icon | the same menu. Commands go to all cats |
| Click or drag a cat in the middle of an interaction | breaks it up |
| Double-click the tray icon | the cats come to your cursor |

## Settings window
Right-click the tray icon (or a cat) → **Settings…**. Changes apply right away.
- **Activities:** a slider per activity (walking, zoomies, sitting, napping, stretching, playing, hopping, climbing, hunting the cursor, coming to see you, scratching, snacking, time with other cats) setting how often the cats choose it.
  The shares always add up to 100%: drag *Napping* to 80% and the other sliders shrink in proportion to share the remaining 20%. Cats still follow their moods on top of this, e.g. a tired cat naps more.
- **Interactions:** the same for the two-cat interactions (chasing, playing, play-fighting, saying hello, grooming, stare-offs).
  How often cats get together at all is *Time with other cats* on the Activities tab.
- **Cats & app:** cats on screen, open cats folder, size, energy level, the on/off options, start with Windows, hide for 15 minutes.

**Each cat has its own mix:** pick the cat at the top of the Activities or Interactions tab. *Use for all cats* copies the shown mix to every cat, and to cats you add later. Each tab of sliders also has *Reset to defaults*. Mixes are saved with the other settings.

## Settings (right-click menu)
- *Ask the cat to…*: come here, chase, sit, nap, play, stretch, scratch, zoomies. With a partner it has a sheet with: say hello, groom, play, chase, stare-off, play-fight.
- *Feed the cats*
- *Cats on screen*: one entry per sheet in the folder (at least one cat stays out), *Open cats folder…*
- *Size* (Tiny–Huge) and *Energy level* (Lazy–Hyper)
- Toggles: chase mouse cursor, climb on windows, speech bubbles & hearts, hide during fullscreen apps, start with Windows
- *Hide for 15 minutes*, *Exit*

Size, energy and the toggles apply to all cats. Settings are saved to `%APPDATA%\DesktopCat\settings.ini`.

## Staying out of your way
- Each cat is a per-pixel transparent, always-on-top window with no taskbar button.
- It never takes keyboard focus.
- Clicks go through every transparent pixel.
- It hides itself while a fullscreen game or video is in front.
- It uses roughly 0–1% CPU.

## Building
```powershell
.\build.ps1        # needs the .NET SDK (or Visual Studio); outputs DesktopCat.exe
```
Everything in `assets/defaults/` is embedded and written to the cats folder on first run.

## Releasing (Windows installer)
1. Install [Inno Setup 6](https://jrsoftware.org/isdl.php) once (`winget install JRSoftware.InnoSetup`).
2. Bump the version in `src/AssemblyInfo.cs` (`AssemblyVersion`, `AssemblyFileVersion`, `AssemblyInformationalVersion`).
3. Run `.uild.ps1 -Installer`. Output: `dist\DesktopCats-Setup-<version>.exe`.
4. (Recommended) Code-sign `DesktopCat.exe` and the setup file. See the `SignTool` lines in `installer/DesktopCats.iss`.

The installer (`installer/DesktopCats.iss`) installs per user by default (no admin prompt, into `%LOCALAPPDATA%\Programs\Desktop Cats`), or for all users if chosen. It offers *Start with Windows* (the same Run-key entry the app's own setting uses) and a desktop shortcut. It closes a running copy first and checks for .NET Framework 4.8. The uninstaller removes the start-up entry and asks whether to delete the user's cats folder and settings.
Never change its `AppId`.

Branding: `branding/logo.svg` is the master logo. `python tools/render_branding.py` (needs Pillow, plus Chrome or Edge) regenerates the PNGs, the wordmark, `assets/cat.ico` and the installer wizard images.
Legal texts are in `legal/` (EULA and privacy notice, still drafts with placeholders).

Developer aids:
- `DesktopCat.exe --report <file>` writes how every sheet in the cats folder was read: grid, frames per row, and for interaction sheets who is where, poses and chase direction.
- `--demo` cycles through every interaction plus eating and scratching.
- `--climbtest` makes idle cats keep climbing: back up to higher monitors, onto windows, up walls (or walk off to a lower screen to have something to climb back from).
- `--settings-shot <folder>` saves pictures of the settings window (its own pixels), then exits.
- `--report` also lists the open windows (class name and position only) and why cats can or can't use each one.
- `--snapshot <folder>` saves the cat windows' own pixels (not the screen) as PNGs, plus a log of what each cat does.

## Layout
- `src/AssemblyInfo.cs`: version, publisher, copyright
- `src/AboutForm.cs`: About window
- `src/Program.cs`: entry point, DPI awareness, single instance, `--report`
- `src/CatApp.cs`: tray icon, shared menu, which cats are on screen, reloading the cats folder
- `src/Library.cs`: the cats folder: cats, interaction sheets and their analysis
- `src/SheetLoader.cs`: reads any sprite sheet: grid detection, background removal, clean-up, measuring
- `src/Sprites.cs`: per-cat frame scaling and caching, frame sequences for any row length
- `src/CatForm.cs`: one layered window per cat: rendering, mouse input
- `src/Cat.cs`: physics, animation, cross-fades, turning, planning
- `src/Behaviors.cs`: behaviour steps (sit, walk, sleep, chase, climb, scratch, eat…), decisions, reactions
- `src/World.cs`: monitors, taskbar floor, window ledges and sides, fullscreen detection
- `src/Interactions.cs`: two-cat interactions (planning, coordination, the cats' parts)
