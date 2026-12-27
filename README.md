# HebFix

A small Windows tool that detects Hebrew typed while the keyboard layout is set to English (for example, `akuo` instead of `שלום`). It fixes the word in place and switches the keyboard to Hebrew. It also works the other way: English typed on the Hebrew layout.

📖 **Hebrew user guide:** [README.he.md](README.he.md)

## How it works
- A low-level keyboard hook keeps the letters of the **current word** in memory, plus the two words before it (for עם/אם, לא/לו and for ranking suggestions).
- When the word ends (space, Enter, Tab or punctuation), HebFix checks it with the **Windows built-in spell checkers** (he-IL, en-US). If the word is not valid English but its Hebrew key mapping is a valid Hebrew word, HebFix retypes it in Hebrew and switches the layout.
- Accidental Caps Lock: `AKUO` becomes `שלום` and `hELLO` becomes `Hello`, and Caps Lock is turned off. Acronyms such as `NASA` are left alone.
- Caps Lock pressed mid-word: `עכAHU` becomes `עכשיו`. Known acronyms after a Hebrew prefix letter, such as `הAPI` or `בSQL`, are left alone.
- Spelling: a Hebrew word the spell checker rejects is fixed to the most likely valid word one typo away: a sound-alike letter (כ/ק/ח, ת/ט, א/ע, ס/ש), a neighbouring key (`להביר` → `להביא`), a missing, extra or swapped letter, or a final letter form (`שלומ` → `שלום`). Candidates are ranked by Hebrew word frequency (two bundled lists: spoken language from subtitles and written language from the Android keyboard dictionary), the kind of typo, and how often the word follows the previous word in Hebrew books. Words that are common in the frequency list (slang, names) are left alone. Common spellings with a doubled י or ו that Windows rejects (`פרוייקטים`) are accepted as fixes when both frequency lists know them, so `פרוייקטם` → `פרוייקטים`. A short built-in list of common loanwords and brands (WhatsApp, Instagram, TikTok, Facebook, YouTube, link, app…) is known too, also with up to two prefix letters (ב/ל/מ/ו/ה/ש/כ): `בווטסאפ` is left alone and the typo `בווטסטפ` → `בווטסאפ`. On by default; it can be turned off from the tray menu. Offensive words are ignored: they are not corrected and never suggested.
- Missing space: two Hebrew words typed together are split (`ביןמילים` → `בין מילים`) when HebFix is confident (a final letter in the middle, a very common pair of words, or a long word made of a known pair); when less sure, the split is only offered in the suggestions bar.
- Suggestions bar: when there is more than one candidate, a semi-transparent bar over the taskbar shows the other words and the word as typed. Click one, or press `Ctrl+Shift+1`…`5`, to replace the word. The bar never takes focus. With "auto-correct" turned off in the tray menu, words are not changed and the bar only suggests.
- עם/אם: fixed in clear phrases (`ביחד אם` → `ביחד עם`, `עם כן` → `אם כן`, `עם כי` → `אם כי`, `אם זאת,` → `עם זאת,`), and by context: when the next word is typed, HebFix compares the word before and the word after against word-pair counts from Hebrew books (`דיברתי אם אבא` → `דיברתי עם אבא`, `שאלתי עם הוא` → `שאלתי אם הוא`). It fixes only when the other word is at least 64 times more likely; when the previous word only hints at the other one, it is offered in the suggestions bar. לא/לו works the same way (`אם חיים לו יגיע` → `אם חיים לא יגיע`), except for hypothetical `לו היה` and the idiom `לא מעט`. The same check covers other valid words that sound alike: את/עת, כל/קל, אין/עין, כך/כח, אשר/עשר, העם/האם, עליו/אליו (also עליה, עלינו, עליהם, עלי), ראה/רעה, כבר/חבר, חיים/קיים, עשה/אשה, הכל/החל, אלו/עלו, שבת/שבט, לכם/לחם, אור/עור, שאר/שער, מעלה/מאלה, להביא/להביע, שבא/שבע (`יותר כל לי` → `יותר קל לי`). So are 62 pairs of valid words with two neighbouring letters swapped, such as את/תא, אני/אין, מה/הם, כאן/אכן, שלא/שאל, יכול/יוכל (`לסגור תא הדלת` → `לסגור את הדלת`). Each pair was kept only if, on real 3-word phrases from the same books, almost no correct word was changed; לא/אל did not pass.
- Previous English word: if a word that is also valid English stays English (`to`) and the next word is then converted to Hebrew (`tbh` → `אני`), HebFix converts the earlier word too when it is a common Hebrew word: `to tbh xudr` → `אם אני סוגר`. Only the first word of an English run is changed, so `I went to ,ec` leaves `to` alone. Undoing with `Ctrl+Shift+Space` restores both words.
- `Backspace` right after a spelling fix restores what was typed.
- After every automatic fix, a small notice appears near the cursor for a few seconds without taking focus, showing what you typed struck through, then the correction. It is on by default and can be turned off from the tray menu.
- `Ctrl+Shift+Space` undoes the last fix (the word is then never fixed again), converts the current or last word, or converts the selected text.
- Personal dictionary: words you add are never spell-corrected (also with up to two prefix letters, for words of 3+ characters), a typo one letter away is fixed or suggested back to them, and they are converted from the English layout even when the Windows spell checker does not know them. Add words in the tray menu window "המילון שלי..." (my dictionary), or with "+ הוסף למילון" in the suggestions bar, which appears there for spelling suggestions and also restores the word as you typed it. Letters and geresh (`ג'ק`) are accepted, 2 to 30 letters; words with gershayim (`"`) are not, because that key ends a word. The list is `my-words.txt`, on your computer only.
- The same "המילון שלי..." window also lists, below your words, the words you undid a fix for. Select words and press "הסר" (remove) to let HebFix fix them again. The list is the same `ignore-words.txt` file.

## Install
Download the ZIP from [Releases](../../releases), extract it, and run `install.cmd`. No administrator rights are needed.

- **Install location:** `%LOCALAPPDATA%\HebFix`.
- **Shortcut:** one in the Start menu. The installer does not set up autostart. To start HebFix when you sign in to Windows, right-click the tray icon and choose "Start with Windows". This adds a value under `HKCU\...\CurrentVersion\Run`, and choosing it again removes the value.
- **Uninstall:** run `uninstall.cmd`. It removes the files, the shortcut and the autostart value.

## Privacy and security
- **Network only for the update check, and only if you agree.** On first start HebFix asks whether to check for new versions. If you say yes, about once a week it sends one request to GitHub (`api.github.com/repos/AH-smart-tools/HebFix/releases/latest`) to read the latest version number. Nothing you type and no settings are sent; GitHub sees only your IP address and the user agent `HebFix`, as with any web request. If a newer version exists, a notice offers to install it: HebFix downloads the release ZIP from GitHub, checks its SHA256 against the value GitHub publishes for that file, and installs only if they match. You can turn the check off at any time from the tray menu ("Check for updates once a week"). If you say no, HebFix makes no network calls at all.
- **No keystroke logging.** Only the current word and the two before it are kept in memory, and they are cleared on a mouse click, window switch or cursor move. Nothing you type is written to disk.
- **Four files on disk.** HebFix writes only `stats.txt`, the fix counter (a date and how many fixes of each kind were made that day, never a word; shown from the tray menu), `ignore-words.txt`, the list of words whose fix you undid, `my-words.txt`, which holds only the words you chose to add to your dictionary, and `settings.txt`, which stores whether you turned off the notice, the spelling fix or auto-correct, whether update checks are on, and when the last check ran. An update download goes to a temporary folder (`%TEMP%\HebFix-update-<version>`).
- **English corrections.** For words typed on the English layout without a capital letter, HebFix fixes common typos (teh, dont, recieve) and basic grammar with the two previous words (have ate, could of went, a apple). Capitalized words (names) are not checked, and English correction is off in code editors and terminals. Only the two previous words are kept, in memory. It can be turned off from the tray menu.
- **Visible and in your control.** A tray icon is always shown. You can pause or exit HebFix from it at any time.
- **Skipped windows.** Standard Windows password fields and configured password managers are skipped.
- **No elevation.** System changes are limited to the Start menu shortcut, plus autostart only if you turn it on.

This program will not transfer any information to other networked systems unless specifically requested by the user or the person installing or operating it.

## Code signing policy
Free code signing provided by [SignPath.io](https://about.signpath.io), certificate by [SignPath Foundation](https://signpath.org).

- **Committers and reviewers:** [members of the AH-smart-tools organization](https://github.com/orgs/AH-smart-tools/people)
- **Approvers:** [owners of the AH-smart-tools organization](https://github.com/orgs/AH-smart-tools/people?query=role%3Aowner)

Release packages are built from this repository by GitHub Actions ([.github/workflows/build.yml](.github/workflows/build.yml)). Every signing request is approved manually by an approver.

## Build
```powershell
powershell -NoProfile -STA -ExecutionPolicy Bypass -File build/test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File build/package.ps1 -Version 1.0.0
```

## License
[MIT](LICENSE). `src/he-freq.txt` is from [FrequencyWords](https://github.com/hermitdave/FrequencyWords) by Hermit Dave (OpenSubtitles 2018), licensed [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/), filtered to Hebrew-letter words. `src/he-freq-aosp.txt` is the Hebrew word list of the Android Open Source Project keyboard (LatinIME, `iw_wordlist.combined.gz`), licensed [Apache 2.0](src/LICENSE-he-freq-aosp.txt), filtered to Hebrew-letter words with correct final letters. `src/he-pairs.txt.gz` (word-pair counts) is built by `build/make-pairs.py` from the Hebrew 2-grams of the [Google Books Ngram](https://books.google.com/ngrams/info) dataset (books from 1948 on), licensed [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/). `src/Rubik-Medium.ttf` (the suggestions bar font, a static Medium instance of [Rubik](https://github.com/googlefonts/rubik)) is licensed under the [SIL Open Font License 1.1](src/Rubik-OFL.txt); it is loaded only by HebFix and not installed in Windows.
