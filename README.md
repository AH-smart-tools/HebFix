# HebFix

A small Windows tool that detects Hebrew typed while the keyboard layout is set to English (for example, `akuo` instead of `שלום`). It fixes the word in place and switches the keyboard to Hebrew. It also works the other way: English typed on the Hebrew layout.

📖 **Hebrew user guide:** [README.he.md](README.he.md)

## How it works
- A low-level keyboard hook keeps the letters of the **current word only**, in memory.
- When the word ends (space, Enter, Tab or punctuation), HebFix checks it with the **Windows built-in spell checkers** (he-IL, en-US). If the word is not valid English but its Hebrew key mapping is a valid Hebrew word, HebFix retypes it in Hebrew and switches the layout.
- Accidental Caps Lock: `AKUO` becomes `שלום` and `hELLO` becomes `Hello`, and Caps Lock is turned off. Acronyms such as `NASA` are left alone.
- Caps Lock pressed mid-word: `עכAHU` becomes `עכשיו`. Known acronyms after a Hebrew prefix letter, such as `הAPI` or `בSQL`, are left alone.
- Sound-alike spelling: a Hebrew word the spell checker rejects, such as `התעקבתי`, is fixed when swapping one sound-alike letter (כ/ק/ח, ת/ט, א/ע, ס/ש) gives exactly one valid word (`התעכבתי`). If no swap or more than one gives a valid word, the word is left alone. On by default; it can be turned off from the tray menu.
- After every automatic fix, a small notice appears near the cursor for a few seconds without taking focus. It is on by default and can be turned off from the tray menu.
- `Ctrl+Shift+Space` undoes the last fix (the word is then never fixed again), converts the current or last word, or converts the selected text.

## Install
Download `HebFix-Setup-<version>.exe` from [Releases](../../releases) and run it. No administrator rights are needed. Installing over the older script version replaces it and keeps its settings.

The older ZIP (PowerShell script) is still attached to releases: extract it and run `install.cmd`.

- **Install location:** `%LOCALAPPDATA%\HebFix`.
- **Shortcut:** one in the Start menu. The installer does not set up autostart. To start HebFix when you sign in to Windows, right-click the tray icon and choose "Start with Windows". This adds a value under `HKCU\...\CurrentVersion\Run`, and choosing it again removes the value.
- **Uninstall:** Settings > Apps > HebFix > Uninstall (for the ZIP version: `uninstall.cmd`). It removes the files, the shortcut and the autostart value.

## Privacy and security
- **No network access.** HebFix never sends or receives data over the network. The code contains no network calls.
- **No keystroke logging.** Only the current word is kept in memory, and it is cleared after every word. Nothing you type is written to disk.
- **Two files on disk.** HebFix writes only `ignore-words.txt`, the list of words whose fix you undid, and `settings.txt`, which stores whether you turned off the notice or the spelling fix.
- **Visible and in your control.** A tray icon is always shown. You can pause or exit HebFix from it at any time.
- **Skipped windows.** Standard Windows password fields and configured password managers are skipped.
- **No elevation.** System changes are limited to the Start menu shortcut, plus autostart only if you turn it on.

This program will not transfer any information to other networked systems unless specifically requested by the user or the person installing or operating it.

## Code signing policy
Free code signing provided by [SignPath.io](https://about.signpath.io), certificate by [SignPath Foundation](https://signpath.org).

- **Committers and reviewers:** [members of the AH-smart-tools organization](https://github.com/orgs/AH-smart-tools/people)
- **Approvers:** [owners of the AH-smart-tools organization](https://github.com/orgs/AH-smart-tools/people?query=role%3Aowner)

Release packages are built from this repository by GitHub Actions ([.github/workflows/build.yml](.github/workflows/build.yml)). `HebFix.exe` and the installer are signed through SignPath only for release tags, and every signing request is approved manually by an approver. Setup details: [docs/signing.md](docs/signing.md).

## Build
```powershell
powershell -NoProfile -STA -ExecutionPolicy Bypass -File build/test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File build/package.ps1 -Version 1.0.0     # ZIP (script version)
powershell -NoProfile -ExecutionPolicy Bypass -File build/build-exe.ps1 -Version 1.0.0   # out/exe/HebFix.exe
powershell -NoProfile -ExecutionPolicy Bypass -File build/build-setup.ps1 -Version 1.0.0 # out/setup/HebFix-Setup-1.0.0.exe (needs Inno Setup 6)
```
`HebFix.exe` is compiled from the same C# code that `HebFix.ps1` loads, with the .NET Framework compiler built into Windows. The settings at the top of `HebFix.ps1` are copied into it at build time.

## License
[MIT](LICENSE)
