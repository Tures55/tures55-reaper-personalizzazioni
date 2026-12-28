# Tures55 REAPER Customisations

[🇮🇹 Italiano](README.md) · 🇬🇧 English

**A REAPER ready for voice and dubbing work: button grids, speech-pause tools, quick renders, a dark theme and handy shortcuts, applied to a freshly installed REAPER with a double click.**
Free, for Windows. Made to work together with **[Tures55 Voice](https://github.com/Tures55/tures55-voice-windows)** (speech synthesis and dubbing with REAPER), but it also works on its own.

### ⬇️ [Download the latest version](https://github.com/Tures55/tures55-reaper-personalizzazioni/releases/latest/download/Tures55-Personalizzazioni-REAPER.zip)

Unzip it into any folder and double-click `installa.bat`. No administrator rights needed.

![REAPER after installation](presentazione/reaper.png)

## What you get

- **SELECT grid** (top, orange borders): SELECT, LEFT ALL, RIGHT ALL, ALL for all tracks; P-WORD, LEFT, RIGHT for the selected track.
- **Coloured grid**: Split, G-Adjust, G-Report, G-Split, G-Scala, tools to measure, split and stretch or shorten speech pauses.
- **PERSONALE button**: opens the reminders.
- **Middle mouse button**: solo the track under the mouse and play (again: stop). Left click clears the solo.
- **Render button** (purple) in the toolbar: quick render and open-folder menu.
- **Item menu** (right click): «Renderizza e copia» (render and copy).
- **Mouse wheel** scrolls horizontally; Alt+wheel zooms.
- Plugin windows reopen where you left them.
- Tweaked dark **Echolot** theme, larger interface (1.4), JSFX effects to shift voice formants.
- **SWS**, **ReaPack** and **js_ReaScriptAPI** are installed automatically (downloaded from their official GitHub pages).

### With Tures55 Voice
If [Tures55 Voice](https://github.com/Tures55/tures55-voice-windows) is installed (and you opened its REAPER dubbing once), the installer also adds:
- the **T55 V** toolbar button (brings Voice to front / back);
- Voice's items in the **Extensions** menu (Dubbing, text, thumbnails);
- shortcuts **Ctrl+Alt+V** (front/back), **Ctrl+Alt+Shift+T** (Dubbing), **Shift+I** (thumbnails);
- automatic start of video thumbnails, the item bridge and the menu outline.

If you install Voice later, just run `installa.bat` again.

## How to install

1. Install **REAPER 7** (64-bit), **open it once and close it**, so it creates its folder.
2. If you use Tures55 Voice: install it and open its REAPER dubbing once, so it puts its scripts in place.
3. **Italian language** (optional; the scripts' own texts are in Italian anyway): download the Italian language pack from [reaper.fm/langpack](https://www.reaper.fm/langpack/) (REAPER Stash, «Italian») and put it in the package's `lingua` folder. If REAPER already has an Italian language pack, it is used automatically. Use `-SenzaLingua` to keep your language.
4. With REAPER **closed**, double-click `installa.bat`.
5. Open REAPER. The first time, SWS may offer an update and ReaPack may show its repository window: you can close them.

Before changing a file, the installer backs it up to `Copie personalizzazioni\<date and time>` inside the REAPER folder. It can be run again at any time: it creates no duplicates.

### Updating from an earlier version
Running `installa.bat` again also puts back the package's toolbar, shortcuts and settings, including those of the pause windows (your previous files stay in `Copie personalizzazioni`).
If you have customised REAPER and want **only the new scripts**: close REAPER and copy the files from `file\generico\Scripts` into REAPER's `Scripts` folder (in REAPER: Options › Show REAPER resource path), replacing the existing ones.

### Options

| Option | What it does |
|---|---|
| `-Risorse <folder>` | for a portable REAPER: the folder of `reaper.exe` |
| `-SenzaTures55Voice` | leaves everything of Tures55 Voice alone |
| `-SenzaEstensioni` | does not install SWS, ReaPack and js_ReaScriptAPI |
| `-CartellaEstensioni <f>` | takes the extensions from a folder instead of downloading them |
| `-SenzaLingua`, `-SenzaTema` | keeps your language or theme |
| `-SenzaConteggio` | turns off the anonymous computer count (see below) |

### Anonymous computer count
Once a day the program downloads a tiny file from GitHub, only to count how many computers use it. It sends no names, identifiers or content. As with any download, GitHub sees the Internet address; we only see the total.

It is on by default. **To turn it off** (or on again): in REAPER, Actions › Show action list, search for "Conteggio", double-click `Conteggio_anonimo.lua` and answer Yes. Or install with `installa.bat -SenzaConteggio`. Your choice is kept when you run the installer again. Without Internet the count is simply skipped.

### Still to do by hand
- Audio device (Options › Preferences › Device).
- Praat as external editor, if you use it.
- Your REAPER licence.

## Requirements
- **Windows 10 or 11**, 64-bit.
- **REAPER 7**, 64-bit. Tested with **7.86**.
- Internet the first time, to download the extensions (or use `-CartellaEstensioni`). After that it is only used by the anonymous count, which you can turn off.

## What's inside
Full list in [INVENTARIO.md](INVENTARIO.md) (Italian). `file\` (scripts, theme, icons, effects), `config\` (actions, toolbars, menus, mouse, settings to merge), `installa.ps1`, and in `strumenti\` the script that rebuilds the package from your own REAPER plus a check script.

The code is visible here: these are REAPER scripts, which cannot work without their code.

---

☕ If it helps you: https://buymeacoffee.com/tures1955 · Problems: [Issues](https://github.com/Tures55/tures55-reaper-personalizzazioni/issues)

### License and third parties
Free for personal use. You may share it for free, pointing to this page: https://github.com/Tures55/tures55-reaper-personalizzazioni
The theme is by other authors and keeps its own licence (CC BY-NC-SA 4.0): see [AVVISI-TERZE-PARTI.md](AVVISI-TERZE-PARTI.md). The extensions are downloaded from their official pages and stay under their own licences.

Independent project, not affiliated with Cockos. REAPER is a trademark of Cockos Incorporated.
