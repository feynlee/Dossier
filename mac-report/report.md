# Report from the Mac (not for merge)

Tested: `21b3712` on `claude/project-thread-8cnzr9-mac` = your `f1221c4` + four commits. Simulator iPhone 17, iOS 27.0, sample data only.

| New commit | What it does |
|---|---|
| `2de55fd` | Each card moves as one layer. Before, SwiftUI painted 14 cards again in every frame. |
| `88071d8` | `VaultStageTests.whatIsOnItsWayBackTurnsAround` failed the first time that it ran: without a view, SwiftUI ends the animation at once. The test now shows a view that moves. What it expects is the same. |
| `9bf80f0` | A tap on a paper or a card in the first second after Back was lost: the app counted it as "away" until the spring had ended completely. Its empty place now takes the tap, and the page turns around. |
| `21b3712` | The first page asked iOS for the name "Face ID" on the main thread, in the first frame of its movement. Dossier now asks right after its first frame, on another thread. |

## 1. Build

0 errors, 0 warnings.

## 2. VaultNavigationTests

17 of 17 passed with version `2de55fd`. I run them again with the last version in step 6.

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

**Not changed, please decide:**

- With 14 key documents, the deck is 888 pt high. The first folder starts below the screen, so no folder shows until you scroll. A limit (for example the 4 cards that you used last, and "All 14") would keep the folders on the first screen.
- When you scroll, the title bar gets a grey-blue background with a hard lower edge (`still-many`, second picture). A soft edge (`scrollEdgeEffectStyle(.soft, for: .top)`) could fit the look better.

## My step before this one

The speed table of the new look comes with step 5: the Mac is too busy now to measure (see the end).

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

It has 16 GB. At 10:18 on 22 December, a Blender job of another Claude session needed 10 GB of it. The start of the app under test then took more than 7 minutes instead of a few seconds. I run the tests and the measurements when that job is over.
