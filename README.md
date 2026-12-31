# fragments

A quiet, single-window writing app for macOS. Inspired by [Freewrite](https://github.com/farzaa/freewrite) and Marinara. Built with SwiftUI and AppKit, with no external dependencies.

The entry date sits above the first line. The date and bottom bar fade only while the countdown runs. Move the pointer to the bottom of the window to bring both back. Pausing the timer keeps them visible.

| Action | Shortcut |
| --- | --- |
| New entry | ⌘N |
| History | ⇧⌘H |
| Toggle full screen | ⇧⌘Space |
| Start or pause the timer | ⇧⌘T |
| Start or end a check | ⇧⌘; |
| Save now | ⌘S |

## Timer

The first edit starts a 15-minute session. Click the time to pause or resume. Scroll up over the timer to add five minutes or down to subtract five. After 30 minutes, the next step is ∞. Double-click the time to reset to 15 minutes. The end of a session never interrupts typing.

## Review

Spelling, grammar and autocorrect are off while you write. Choose **Check** to underline possible issues. Hover over an underlined word to see suggestions from the [macOS spell checker](https://developer.apple.com/documentation/appkit/nsspellchecker). Grammar coverage varies by language.

- Click a suggestion to apply it, or edit the text yourself.
- **Resolve** keeps the original text and dismisses that occurrence in the current entry. The dismissal follows edits before the word and persists across launches.
- **Done** ends review and clears the underlines. Review also ends when you switch entries.

## Local files

Entries autosave as UTF-8 text in `~/Library/Application Support/fragments/Entries/`. History shows the creation date, newest first. Hover over a row for the last update. Both timestamps use your Mac’s current time zone. Previews show the first sentence on one line. Search still matches the opening line. Choose **File → Show Entries in Finder** to open the folder. Hidden JSON files next to the entries preserve the original creation time and remember resolved issues. Include them if you back up the folder.

## Using two Macs

1. Use the same Apple Account with iCloud Drive enabled on both Macs.
2. Open the Release build of **fragments** on each Mac. Choose **File → iCloud Drive → Enable Sync…** and confirm on each one.
3. Open History (⇧⌘H) to see entries from both Macs. Use **File → iCloud Drive → Sync Now** to check for changes. This menu also shows the last check or any delay. iCloud controls when a transfer reaches the other Mac.

Sync is optional. Turning it off on one Mac keeps the files already on that Mac and in iCloud. The editor, History and autosave always use local text files. Changes are checked after saving, on launch, when returning to the app, when opening History and periodically while the app is open. If Drive is unavailable or you quit before a transfer, reopen fragments on that Mac to retry.

The app keeps its own JSON records under `iCloud Drive/fragments/Entries-v1`. They contain your writing, dates and review dismissals in plain text. Keep this folder private and use the editor to make changes. Each Mac writes its own records. A small local sync folder next to Entries holds the last reconciled versions. If you edit the same entry on both Macs offline, History keeps both versions and labels the extra entry **Conflict copy**. A missing cloud file never deletes a local entry.

Debug builds use a separate `fragments-dev` folder in iCloud Drive. The automated tests use temporary directories, with no access to your iCloud entries.

## Build

Open `fragments.xcodeproj` with Xcode 16 or later, select the **fragments** scheme, then press ⌘R. This build targets Apple silicon Macs running macOS 14 or later. Debug builds keep a separate library in `~/Library/Application Support/fragments-dev/Entries/`. Run tests with ⌘U.

For a local release build, run the following from the project directory.

```sh
xcodebuild -scheme fragments -configuration Release -derivedDataPath build build
open build/Build/Products/Release/fragments.app
```
