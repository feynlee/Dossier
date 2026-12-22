# Report from the Mac (not for merge)

Tested: `c8cf351` = `59cbe09` + my three commits (`0991f7a`, `4041123`, `c579e9a`). Simulator iPhone 17, iOS 27.0, `-SampleVault`, light mode. I did not fix anything in the new look.

## Build

- The Dossier scheme builds at the first try: 0 errors. No commit "Fix build of the Folders look" was necessary.
- 1 warning: `Dossier/Features/Vault/DocumentActions.swift:21`, `@Entry var leavesPage`: "Storing a closure in '@Entry var leavesPage' may invalidate dependents on every update because closures may not be comparable."

## VaultNavigationTests: 17 run, 8 passed, 9 failed

| Test | Line | Message | Cause |
|---|---|---|---|
| testAFoldersMenu | 100 | The category's settings didn't open | A |
| testAPullPutsTheFolderBack | 90 | Couldn't find "document Mei · EAD card C09 · 2024-05-01 to 2026-04-30" | A |
| testOpeningADocumentInAFolderAndGoingBack | 28 | Couldn't find "document Mei · EAD card C09 · 2024-05-01 to 2026-04-30" | A |
| testVaultShowsEveryonesDocumentsTogether | 75 | Li · Passport · 2019-03-14 to 2029-03-14 isn't in Identity | A |
| testWhatADocumentSaysShowsUnderItsPage | 45 | Couldn't find "document Li · Medical exam I-693 · 2024-02-10" | A |
| testTheWholeFileOpensFromThePaper | 60 | Couldn't find "document Household · Lease 88 Pine Ave · 2023-06-01 to 2024-05-31" | A |
| testPullingDownOpensSearch | 192 | Failed to scroll to visible: "Cancel" at {342, -67.3} | B |
| testSearchIsNotInTheToolbar | 179 | The search field shows before you ask for it | C |
| testSearchResultsAndExpiredDocumentsOpen | 290 | A folder without a match still shows | D |

**A. The accessibility frame of a folder is as large as the whole folder.**
- Closed: `category Immigration` is 386 x 210 pt, but only 55 pt show. A test taps the center, and there lies a folder two places further down. "Immigration" and "Health" opened Home. "Identity" opened Immigration.
- Open: the heading `category Home` is 386 x 707 pt and lies over the papers. A paper exists, but it is not hittable (testTheWholeFileOpensFromThePaper).
- A finger on the visible part opens the right folder. I checked this by hand. With VoiceOver, a finger that moves over the papers can find the heading and not the paper. I did not test this with VoiceOver.
- Idea, not tried: `.contentShape(.accessibility, …)` on the button in `FolderFront`, only as high as the label.

**B. With the keyboard up, the whole Vault moves up 134 pt. This is the most important fault.** See `search.jpg`.
- The search field and Cancel are above the screen (y = -67 pt). You do not see what you type. A scroll puts the keyboard away, and then all is right (`search-results.jpg`).
- It occurs with a pull and with the menu.
- The numbers agree with this: the view of 874 pt is centered in the area between the status bar (62) and the keyboard (545). (62 + 545) / 2 - 874 / 2 = -133.5. So `.ignoresSafeArea()` after the fixed `.frame` in `VaultHome.body` has no effect for the keyboard.
- Idea, not tried: put a flexible frame with `alignment: .top` between the fixed frame and `.ignoresSafeArea()`.

**C. The hidden search field stays in the accessibility tree**, also in an open folder, at {16, 66, 370 x 44}, over the Back button. `.accessibilityHidden(!isOn)` does not remove it. Idea, not tried: make the `TextField` only while the search is open or pulled.

**D. What a search does not find stays in the accessibility tree**, with "Identity, 0 documents" and so on. The passport's card also stays. They are only transparent.

## Crashes and runtime warnings

- No crash. No runtime warning in the test result, and none in the log (runtime-issues, AttributeGraph, "view update", invalid frames, unsatisfiable constraints).

## What I saw on the screen

- The Vault, a folder, a page, the whole file, an open card and the results of a search look right and work by hand.
- **The picture of a letter covers the title of its card** (`deck-two-cards.jpg`, `card-open-letter.jpg`). Cause: `scaledToFill` in `PagePicture` makes the picture larger than the paper, and `clipShape` in `PaperPicture` cuts at that larger size. The passport shows the same fault as a thin line in the picture.
- The ⋯ button of an open folder goes 2 pt over the folder's top edge. On a page, its top is cut off (`paper-page.jpg`).
- VoiceOver reads the icon of "Expired" as "Close" (`xmark.circle` without its own label).
- While the search is open, the tab bar shows through the bottom of the keyboard (`search.jpg`).

## Films of the movements (`c8cf351`, Debug build)

Sheets with 30 pictures per second: `motion-card-open`, `motion-card-close`, `motion-folder-open`, `motion-paper-open`, `motion-page-pull`, `motion-folder-close`, `motion-search-pull`, `motion-search-cancel` (.jpg).

Slit pictures: `motion-slits.jpg` and `motion-slit-search.jpg`. One thin column of the screen for each 1/60 s, from left to right. A smooth movement is a smooth curve. A flat part followed by a step is a standstill. `motion-slits.jpg` shows: folder opens, folder closes / card opens, card closes.

The movements make sense: each part comes from its place and goes back there. Smooth: card opens, card closes, folder opens, paper opens, page follows the finger and flies back.

Faults, the largest first:

1. **The search opens with two standstills and jumps.** Warm: 330 ms, the stack jumps up 55 pt and the field lies over the passport's card, 250 ms, then two more jumps. The first time: 750 ms and 390 ms. The keyboard comes at once, without its slide. Probable cause, not measured: the keyboard starts in the middle of the movement and blocks the main thread. Idea: set the focus when the movement is done.
2. **The folder closes with a standstill.** It makes one step, stands still for about 80 ms (5 frames), then jumps. The bars come back at that moment.
3. The edges of the papers change their color. At rest they are white (`PaperEdges`). In flight they show the real top of each paper, dark green for these cards. They go back to white 1.3 s after the tap that closes the folder.
4. The front of the folder is see-through for about 100 ms when it opens or closes. The folder behind it shows, and "Immigration" lies over "EAD card".
5. When a card or a folder opens, the Siri tip below the stack jumps up for 2 frames.
6. When a card opens, a strip of its page shows below the last folder for 1 or 2 frames.

## My step before this one

**Speed of the OLD look** (optimized build of `059fff0`, simulator, `-SampleVaultLarge`, about 160 documents). Main thread:

| What | Time |
|---|---|
| Launch to first frame, warm | 590–640 ms (first time 990 ms) |
| Open the database, in `DossierApp.init()` | 56–89 ms |
| Vault, first time on the screen | 480–560 ms of work, longest part 325–474 ms |
| Open a folder | first 122 ms, then 66 ms |
| Open a document | first 142 + 162 ms, then 39–71 ms |
| Go back | 39–76 ms |
| Search: tap on the field | 228 + 197 + 225 ms, most of it UIKit's keyboard |
| Search: first letters | longest part 259 ms. Dossier's own search is 84 ms, then 2–15 ms |
| Timeline, first time | 189 + 159 ms |

- XCTest: launch until responsive 3.0–3.15 s, scrolling the Vault 2.55–2.58 s.
- Unit tests of `fe41b9f`: 431 passed, 0 failed, 3 skipped.

**Safari (Debug build).** One tap and one Face ID filled 9 of 9 fields. Undo emptied all of them. The popup and "Filling for" Anna filled Anna's values. I fixed these:

- `0991f7a`: the Fill button had the wrong colors in its first frames, uneven ends, and cut its words with "…" while it grew.
- `4041123`: "Filling" in Settings was blank when iOS did not answer about AutoFill. Safari's row now shows its state.
- `c579e9a`: SpeedTests scrolls to the document before the tap. This one has not run yet.

**Check on an iPhone, because the simulator can't show it:**

- The guide's link to Safari's extension page. In the simulator, Settings opens but stays at its first page.
- "Other apps" says "On" after you turn it on. The simulator does not have the part of iOS that answers this.

**Small findings, not changed:**

- The popup asked for Face ID again about 25 s after the last check on the same site. A check should count for 120 s. The cause is not confirmed.
- The extension's icon (a sheet of paper) is not the same as the app's icon ("D").
- "Family members" and "Family members' details" have nearly the same name.
- The guide says "AutoFill From". iOS says "AutoFill from:".
- The tick below the guide's drawing follows the drawing. You can read it as "done".
