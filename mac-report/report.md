# Report from the Mac

## Two stacks, drag to reorder, Vault first (23 December 2026, app code `a2f6655`)

Simulator: iPhone 17, iOS 27. Sample data only. Based on `main` (`6a5a88c`).

**Causes**

1. *A card stays at the top behind the open one.* The page of a card stays for 2 to 3 seconds after the card is back, because its animation ends slowly. If you opened another card in that time, the copy of the first card on that page did not go down. Now that page goes when the other card starts to move (`VaultStage.arrive`).
2. *Text shows on other cards.* The page of a card lies over the cards that were above it, and its text came in on them while they fell. Now the page shows only above the top edge of the falling stack (`AboveTheOthers`). There is no longer delay.
3. *Half pictures between the cards.* Each card left at another time. Now all leave together, and a card shows its lower part only when nothing lies on it.

**Tests**

| What | Result |
|---|---|
| Unit tests | 540 passed, 0 failed |
| UI tests, one full run without the speed tests, before the last small fix | 28 passed, 1 failed (`testPullingDownOnTheFoldersOpensSearch`) |
| That test again, 5 times | 5 of 5 passed. In the failed run the Vault moved, but not far enough. Probably the Mac was slow; not proved. |
| Both drag tests after the last fix | passed |

Looked at frame by frame: opening and closing in a folded and an unfolded deck (light), a short deck (light and dark), a half pull, and quick taps from card to card.

**Not checked**: a real finger on the iPhone, haptics, VoiceOver Move up and Move down by voice, very large text with the new gap, Reduce Motion, sideways, and launch speed with the Vault as the first tab. The folded deck was not filmed in dark while a card opens.

**To know**: in a search, the first folder still lies on the last card, so that more fits above the keyboard. "Other" stays the last folder, as in Settings.

Pictures: `stacks-closed.jpg`, `stacks-card-open.jpg`, `stacks-opening-frames.jpg`, `stacks-card-drag.jpg`, `stacks-folder-drag.jpg`.

## Paid unlock, folded deck and 35 bug fixes (22 December 2026, app code `5b3fdb7`)

Simulator: iPhone 17, iOS 27. Sample data only.

**Tests**

| What | Result |
|---|---|
| Build, Debug | 0 errors, 0 warnings |
| Unit tests, on `5b3fdb7` | 535 passed, 0 failed, 3 evaluation suites skipped by design |
| UI tests, one full run on `ff68883` | 23 passed, 1 failed (`testCardsStayPutWhileReading`), 4 speed tests skipped |
| UI tests after the later fixes | RereadingTapTests 3 of 3, SearchAnswerTests 2 of 2, 4 search tests of VaultNavigationTests passed. The other UI tests did not run again. |

**Purchase, with Xcode's local store**: price, purchase, new launch, refund, Ask to Buy, failed purchase, no connection and restore pass (`PurchaseTests`, 7 tests). Two UI tests tap through the app. Not tested: Apple's payment sheet (the tests turn it off), the scheme's Run in Xcode, a sandbox purchase, Family Sharing between two accounts.

**Changes**

- `530a462` The first store file served no product: the request went to Apple's sandbox. The file now has the format of the other apps. Shared scheme "Dossier" uses it for Run. It is only in the test bundle.
- `91d29ba` The price shows whole with very large text. A typed-in address does not use up a free document. No "if you don't buy" after the purchase. Chevron in Settings.
- `ff68883` Cards stay solid while the deck folds. With Reduce Motion the deck folds without a movement (this part was not filmed).
- `dd0bd60` When Dossier reads a file again on its own and finds nothing, it keeps what it read before. This is an older fault: an expired EAD card lost its date and came back as a card in use.
- `5b3fdb7` The views of the search are made once before the first pull.

**By hand**: the Read Again sheet scrolls (large text). Three fast flicks to the top did not open the search. Folding: a new frame about every 16 ms, one gap of 35 ms.

**First pull after a launch** (optimized build, first frame after the lift, 9 launches each): 82 ms before, 65 ms with the change (median); slowest 797 ms before, 132 ms after. The first keyboard still takes 410–780 ms in most launches, right after the field is in its place. That is not changed.

**Launch to first frame** (optimized, versions measured in turn, median without launches over 700 ms): old look `059fff0` 444 ms, new look `6c8cd75` 445 ms, now 455 ms. An earlier round gave 430 ms for the old look and 463 ms for the version with the merge. The "50–90 ms slower" from before was mostly the Mac.

**iPhone 17**: Debug build installed over the existing app. It was not opened by me. The free limit is off in it.

Pictures: `unlimited-light`, `unlimited-dark`, `unlimited-large-text`, `deck-folded`, `deck-fold-motion`.

---

## Before: Report from the Mac (not for merge)

## Newest: 22 December, evening (version `6c8cd75`)

| New commit | What it does |
|---|---|
| `ebc509f` | With Reduce Motion, the front of a folder that opens and the facts of a page only fade. |
| `0d8360c` | With Reduce Motion, a folder that closes only fades. Before, its front came up from the bottom. |
| `6c8cd75` | The 1-pixel line at the tab of an open folder is gone. One new unit test. |

- Build: 0 errors, 0 warnings.
- FillSetupUITests: 4 of 4 passed. FolderLayoutTests and VaultStageTests: 24 of 24 passed. The full set did not run on this version.
- With Reduce Motion, small shifts of a few points remain when a paper opens in a folder.

### Speed, new look next to old look

Optimized build, simulator, `-SampleVaultLarge`. "Longest" is the longest time without a pause on the main thread. A pause is 6 ms or more. The work of XCTest is left out. I do not know how the old numbers were split into parts, so compare the parts with care. The steps in the lower part were measured one or two times.

| What | Old look (`059fff0`) | New look (`6c8cd75`) |
|---|---|---|
| Launch to first frame, warm | 590–640 ms | 663–707 ms (5 launches, average 684) |
| Open the database | 56–89 ms | 61–71 ms |
| Launch until responsive (XCTest) | 3.0–3.15 s | 3.17–3.34 s |
| Scroll the Vault (XCTest) | 2.55–2.58 s | 2.57–2.58 s |
| Vault, first time | 480–560 ms of work, longest 325–474 ms | 522 ms of work, longest 91 ms |
| Open a folder | first 122 ms, then 66 ms | first 57 ms, then 71 ms |
| Open a document | first 142 + 162 ms, then 39–71 ms | first 49 + 46 ms, then 99 ms |
| Go back | 39–76 ms | 21–57 ms |
| Search opens | 228 + 197 + 225 ms (tap) | longest 71 ms (pull), most of it the keyboard |
| Search: first letters | longest 259 ms | longest 96 ms |
| Timeline, first time | 189 + 159 ms | 121 + 40 ms |

The launch is about 50–90 ms slower than in the old numbers. The cause is not known: it can be the new version or the Mac (10 of 11 GB of swap were in use).

### The first pull for the search after a launch

On film, the gap after the finger lifts was about 137 ms (jump of 75 pt) for the first pull, and about 65 ms (35 pt) for the second.

**Measured:** the first frame after the lift takes about 120 ms in the first pull and about 38 ms in the second. The renderer gets its first work about 80 ms after the lift, and about 20 ms in the second pull. The spring starts at the lift, so the Vault jumps to where the spring is by then. In this one frame, SwiftUI makes the views of the search (the row of questions, the glass Cancel button), and iOS hides both bars. In the first pull, Swift also looks up types that were not used before, and SwiftUI works out their memory layouts on a second thread for about 600 ms. The main thread does not wait for a lock.

**Not proved:** how much of the 120 ms comes from the type lookups, and how much from memory that comes back from the disk.

**Possible fix, not made:** make the views of the search one time, hidden, when the Vault lies still (as `makePictures` does for the pictures). Then the first pull should be like the second. This needs a test.

# Earlier report

Tested: `2e85e1c` on `claude/project-thread-8cnzr9-mac` = your `f1221c4` + eight commits. Simulator iPhone 17, iOS 27.0, sample data only.

| New commit | What it does |
|---|---|
| `2de55fd` | Each card moves as one layer. Before, SwiftUI painted 14 cards again in every frame. |
| `88071d8` | `VaultStageTests.whatIsOnItsWayBackTurnsAround` failed the first time that it ran: without a view, SwiftUI ends the animation at once. The test now shows a view that moves. What it expects is the same. |
| `9bf80f0` | A tap on a paper or a card in the first second after Back was lost: the app counted it as "away" until the spring had ended completely. Its empty place now takes the tap, and the page turns around. |
| `21b3712` | The first page asked iOS for the name "Face ID" on the main thread, in the first frame of its movement. Dossier now asks right after its first frame, on another thread. |
| `4ff9e10` | The unit test `theKeyboardWaitsForTheField` failed for the same reason as in `88071d8`: no view showed the search field. It shows a view that moves now. What it expects is the same. |
| `abf4e76` | A fast scroll up to the top of the Vault opened the search and the keyboard, because the list bounces past 70 pt after the finger has left. Now the search opens only if the finger pulls that far, or if the movement started at the top. Two new unit tests. |
| `8e854e7` | iPhone held sideways: the title stood 4 pt above the first card, and the search's questions started beside the camera. The Vault now keeps at least 24 pt at the top, and these rows have the width of the stack. Portrait does not change. |
| `2e85e1c` | Removes three things that only the old Vault used: `MaskedValueView`, `Status.isRenewed`, `FieldValue.displayed`. |

## 1. Build

0 errors, 0 warnings.

## 2. VaultNavigationTests

17 of 17 passed with version `8e854e7`.

## 3. Films of the movements

For each movement: a sheet with 30 pictures per second (`motion-….jpg`) and a slit picture (`motion-…-slit.jpg`: one thin column of the screen for each 1/60 s, from left to right). I filmed each movement at least twice, with version `2de55fd`. The commits after it do not change how a movement looks.

| Movement | Files | In its place (within 4 pt) after | Longest time between two steps |
|---|---|---|---|
| a. Immigration opens | `motion-folder-open`, `motion-folder-slit` | 382, 368 ms | 32, 20 ms |
| a. Immigration closes | `motion-folder-close` | 353, 358 ms | 22, 22 ms |
| b. Home opens | `motion-last-folder-open`, `motion-last-folder-slit` | 370, 382 ms | 21, 35 ms |
| b. Home closes | `motion-last-folder-close` | 355, 370 ms | 18, 18 ms |
| c. Pull opens the search | `motion-search-pull`, `motion-search-pull-slit` | about 440 ms after the finger lifts | 40 ms when the finger lifts (first pull after a launch: see below) |
| d. Menu opens the search | `motion-search-menu`, `motion-search-menu-slit` | 215 ms | 32 ms |
| d. Cancel | `motion-search-cancel` | 240, 248, 248 ms | 18, 20, 22 ms |
| e. Passport's card opens | `motion-card-open`, `motion-card-slit` | 387, 372 ms | 35, 20 ms |
| e. Passport's card closes | `motion-card-close` | 348, 357 ms | 33, 33 ms |
| f. Pull closes a folder | `motion-folder-pull`, `motion-folder-pull-slit` | about 380 ms after the finger lifts | 40, 37 ms when the finger lifts |

The spring goes 2.0–2.7 pt past the end.

**What must be true now**

| | Answer | Numbers |
|---|---|---|
| Nothing is see-through when a folder opens or closes | Yes | In all frames. |
| The paper edges stay white in the closed folder | Yes | In all frames. |
| No name lies over a paper | Yes | Folder's name and paper's own name. |
| The folder moves without a standstill | Yes | At most 35 ms between two steps. Before: a standstill of 80 ms. |
| Title and tab bar come back about 0.4 s after it starts to close | A little later | Tab bar: 470–501 ms (Cancel 408–451 ms). Buttons in the title: 554–583 ms (Cancel 493–536 ms). They do not stop the stack. |
| The search opens in one movement without a jump | Yes | The first pull after a launch can stand still when the finger lifts, see below. |
| The keyboard comes when the field is in its place | Yes | 0.2–0.3 s after it. The first time after a launch 2.0–3.2 s on this Mac. With Cancel, it slides away in about 180 ms. |
| Siri's tip does not jump and keeps its text | Yes | Folder: 685.7–729.3 pt in each frame. Cancel: 1.7 pt. |
| No strip of the card's page below the last folder | Yes | Opening and closing. |

The five faults of my first films are gone.

**The first pull and the first keyboard after a launch: please check them on an iPhone.** In the simulator, the first pull stands still for 44 to 368 ms when the finger lifts. My first idea was that the Debug build does this. That was wrong: the optimized build does it too (44, 76, 368 ms). The cause that I can prove is this Mac. It has no free memory (23.5 of 24 GB of swap in use), so each first use waits until memory comes back from the disk. For the first visit of the Vault I counted 2,057 pages read back in 1.4 s.

## 4. Screenshots (made with version `0e44c00`)

`still-light`, `still-dark`, `still-text` (text size accessibility-large) and `still-many` (`-SampleVaultLarge`: 14 key documents, 13 folders, 28 papers in Immigration). Each one also has a `…-search.jpg`. They show the version with these fixes:

| Commit | What I saw | Now |
|---|---|---|
| `fc6a09e` | Many cards: the shadows of 13 edges added up to black on both sides of the thin stack. | Six edges show. The others go out of the screen. |
| `0e44c00` | Large text: the card cut its date ("14 Mar 2…"). In a deck, the labels of the lower part would show above the next card. | The small picture is left out with large text. The top row grows with the text. The date is complete. |
| `0e44c00` | Large text: the name of an open folder was 9 pt lower than the buttons beside it. | On one line. |
| `2c4352d` | Search: the tops of "Name" and "Expires" showed above the papers of the first folder. | They lie behind the papers. |
| `20e9709` | VoiceOver: the page of a paper had an element without a name, and the search field one for its symbol. | `accessibilityHidden(while:)` only hides. |

Dark mode has no fault that I can see.

**iPhone held sideways** (`still-side`, made with version `8e854e7`): the Vault, a folder, a page and the search. The stack is 540 pt wide and in the middle. I also turned the iPhone while a page was open and while the search was open. Everything went to its place, and Back closed the page and the folder as before.

**Not changed, please decide:**

- With 14 key documents, the deck is 888 pt high. The first folder starts below the screen, so no folder shows until you scroll. A limit (for example the 4 cards that you used last, and "All 14") would keep the folders on the first screen.
- When you scroll, the title bar gets a grey-blue background with a hard lower edge (`still-many`, second picture). A soft edge (`scrollEdgeEffectStyle(.soft, for: .top)`) could fit the look better.

## 6. The other tests

| Class | Version | Result |
|---|---|---|
| RereadingTapTests | `2e85e1c` | 3 of 3 passed |
| SearchAnswerTests | `2e85e1c` | 2 of 2 passed |
| FillSetupUITests | `6c8cd75` | 4 of 4 passed |
| Unit tests | `2e85e1c` | 462 tests: 459 passed, 3 skipped, 0 failed |

## My step before this one

The speed of the new look is at the top of this report.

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

## This Mac is short of memory

It has 16 GB, and 31 of 32 GB of swap are in use. Another Claude session renders a film with Blender, which holds 12 GB. On 22 December at 11:58 it had 32 of 201 pictures, with about one minute for each. So it ends at about 14:45. Until then, the app and the test tools sometimes stand still for a minute. I run the last tests and the speed table when it is over, or in between if the Mac lets me.
