# HebFix

A small Windows tool that detects Hebrew typed while the keyboard layout is set to English (for example, `akuo` instead of `שלום`). It fixes the word in place and switches the keyboard to Hebrew. It also works the other way: English typed on the Hebrew layout.

📖 **Hebrew user guide:** [README.he.md](README.he.md)

## How it works
- A low-level keyboard hook keeps the letters of the **current word only**, in memory.
- When the word ends (space, Enter, Tab or punctuation), HebFix checks it with the **Windows built-in spell checkers** (he-IL, en-US). If the word is not valid English but its Hebrew key mapping is a valid Hebrew word, HebFix retypes it in Hebrew and switches the layout.
- `Ctrl+Shift+Space` undoes the last fix (the word is then never fixed again), converts the current or last word, or converts the selected text.

## Install
Download the ZIP from [Releases](../../releases), extract it, and run `install.cmd`. No administrator rights are needed.

- **Install location:** `%LOCALAPPDATA%\HebFix`.
- **Shortcuts:** one in the Start menu and one in the Startup folder, so HebFix starts when you sign in to Windows.
- **Uninstall:** run `uninstall.cmd`. It removes the files and both shortcuts.

## Privacy and security
- **No network access.** HebFix never sends or receives data over the network. The code contains no network calls.
- **No keystroke logging.** Only the current word is kept in memory, and it is cleared after every word. Nothing you type is written to disk.
- **One file on disk.** The only file HebFix writes is `ignore-words.txt`, the list of words whose fix you undid.
- **Visible and in your control.** A tray icon is always shown. You can pause or exit HebFix from it at any time.
- **Skipped windows.** Standard Windows password fields and configured password managers are skipped.
- **No elevation and no system changes**, apart from the two shortcuts described above.

This program will not transfer any information to other networked systems unless specifically requested by the user or the person installing or operating it.

## Code signing policy
Free code signing provided by [SignPath.io](https://about.signpath.io), certificate by [SignPath Foundation](https://signpath.org).

- **Committers and reviewers:** [members of the __ORG__ organization](https://github.com/orgs/__ORG__/people)
- **Approvers:** [owners of the __ORG__ organization](https://github.com/orgs/__ORG__/people?query=role%3Aowner)

Release packages are built from this repository by GitHub Actions ([.github/workflows/build.yml](.github/workflows/build.yml)). Every signing request is approved manually by an approver.

## Build
```powershell
powershell -NoProfile -STA -ExecutionPolicy Bypass -File build/test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File build/package.ps1 -Version 1.0.0
```

## License
[MIT](LICENSE)
