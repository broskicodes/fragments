# fragments

A quiet, single-window writing app for macOS. Inspired by [Freewrite](https://github.com/farzaa/freewrite) and Marinara. Built with SwiftUI and AppKit, with no external dependencies.

Start typing to leave just your text in the system sans serif on the page. Move the pointer to the bottom of the window to bring back the date, word count, timer, history, appearance and full-screen controls.

| Action | Shortcut |
| --- | --- |
| New entry | ⌘N |
| History | ⇧⌘H |
| Toggle full screen | ⇧⌘Space |
| Start or pause the timer | ⇧⌘T |
| Start or end a check | ⇧⌘; |
| Save now | ⌘S |

## Timer

The first edit starts a 15-minute session. Click the time to pause or resume. Scroll over the timer to adjust it in five-minute steps, up to 45 minutes and then ∞. Double-click the time to reset to 15 minutes. The end of a session never interrupts typing.

## Review

Spelling, grammar and autocorrect are off while you write. Choose **Check** to underline possible issues. Hover over an underlined word to see suggestions from the [macOS spell checker](https://developer.apple.com/documentation/appkit/nsspellchecker). Grammar coverage varies by language.

- Click a suggestion to apply it, or edit the text yourself.
- **Resolve** keeps the original text and dismisses that occurrence in the current entry. The dismissal follows edits before the word and persists across launches.
- **Done** ends review and clears the underlines. Review also ends when you switch entries.

## Local files

Entries autosave as UTF-8 text in `~/Library/Application Support/fragments/Entries/`. History lists them by last edit and lets you search their first lines. Choose **File → Show Entries in Finder** to open the folder. Hidden JSON files next to the entries remember resolved issues. Include them if you back up the folder.

## Build

Open `fragments.xcodeproj` with Xcode 16 or later, select the **fragments** scheme, then press ⌘R. The deployment target is macOS 14. Debug builds keep a separate library in `~/Library/Application Support/fragments-dev/Entries/`. Run tests with ⌘U.

For a local release build, run the following from the project directory.

```sh
xcodebuild -scheme fragments -configuration Release -derivedDataPath build build
open build/Build/Products/Release/fragments.app
```
