# Report from the Mac (not for merge)

Tested: `157c86b` = `fd3ed16` + my two fixes (`e8ae46e`, `4efb9c9`). Simulator iPhone 17, iOS 27.0, `-SampleVault`, light mode, Debug build.

## 1. Build

- 0 errors, 0 warnings.
- `ac815a2` had not fixed two of the causes. I fixed them, each in its own commit:
  - `e8ae46e`: the keyboard still moved the Vault up by 134 pt. A frame with only a largest size takes the height of its content as its smallest size. With `minHeight: 0` the Vault stays in its place. My first idea (only `maxHeight`) was not enough.
  - `4efb9c9`: UI tests could not tap a paper in an open folder. `FolderInStack` was one accessibility container, and its front lies over the papers. The papers and the bar are containers of their own now. VoiceOver's gesture to go back is on each part.

## 2. VaultNavigationTests: 17 run, 17 passed

No crash report. (`f7e40ac` had 12 passed and 5 failed, `c8cf351` had 8 passed and 9 failed.)

## 3. Films of the movements

For each movement: a sheet with 30 pictures per second (`motion-….jpg`) and a slit picture (`motion-…-slit.jpg`: one thin column of the screen for each 1/60 s, from left to right). In a slit picture, a red line separates opening and closing. I filmed each movement twice. "First" is the first time after a launch.

| Movement | Files | In its place (within 4 pt) after | Longest time between two steps |
|---|---|---|---|
| a. Immigration opens | `motion-folder-open`, `motion-folder-slit` | 390 ms, 370 ms | 37 ms (first, at its end), 22 ms |
| a. Immigration closes | `motion-folder-close` | 353 ms, 355 ms | 18 ms, 25 ms |
| b. Home opens | `motion-last-folder-open`, `motion-last-folder-slit` | 372 ms, 370 ms | 23 ms, 22 ms |
| b. Home closes | `motion-last-folder-close` | 355 ms, 368 ms | 20 ms, 22 ms |
| c. Pull opens the search | `motion-search-pull`, `motion-search-pull-slit` | field: 335 ms, 275 ms after the finger lifts | **103 ms (first)**, 40 ms |
| d. Menu opens the search | `motion-search-menu`, `motion-search-menu-slit` | 247 ms, 230 ms | 22 ms, 20 ms |
| d. Cancel | `motion-search-cancel` | 240 ms, 238 ms | 18 ms, 22 ms |
| e. Passport's card opens | `motion-card-open`, `motion-card-slit` | 387 ms, 373 ms | 32 ms, 23 ms |
| e. Passport's card closes | `motion-card-close` | 355 ms, 348 ms | 35 ms, 33 ms |
| f. Pull closes a folder | `motion-folder-pull`, `motion-folder-pull-slit` | about 370 ms after the finger lifts | 47 ms when the finger lifts. Before that, it follows the finger with 8–9 pt per frame |

**What must be true now**

| | Answer | Numbers |
|---|---|---|
| Nothing is see-through when a folder opens or closes | Yes | The strip with the name is there from the first frame and covers all that is behind it. |
| The paper edges stay white in the closed folder | Yes | In all frames. |
| No name lies over a paper | Folder's name: yes. **Paper's own name: no** | "Lease for 88 Pine Ave" lies on the lower edge of its paper, up to about 20 pt, for about 120 ms when the folder opens and 80 ms when it closes. |
| The folder moves without a standstill | Yes | See the table. Before: a standstill of 80 ms and a jump. |
| Title and tab bar come back about 0.4 s after it starts to close | Yes | Folders 430–454 ms, card 495 ms, Cancel 423 ms. They do not stop the stack. |
| The search opens in one movement without a jump | Menu: yes. Pull: yes the second time, **no the first time after a launch** | First: it stands still for 103 ms when the finger lifts, then the stack jumps 83 pt and the field 43 pt. Second: 40 ms and 33 pt. |
| The keyboard comes when the field is in its place | Yes | It starts 320 ms after that (first time 1180 ms) and slides up in 350–370 ms. |
| Siri's tip does not jump and keeps its text | Yes | At 683.0–723.3 pt in each frame. In the search it moves with the stack. |
| No strip of the card's page below the last folder | Opening: yes. Closing: a faint one | About 10 % strong, 39 pt high, for about 50 ms. |

**Faults, the largest first**

1. **Cancel: the keyboard disappears in one frame** (4 of 4 times), without its slide. Probable cause: `ac815a2` removes the text field at the moment of the tap, and iOS does not move a keyboard that has no field.
2. The first pull after a launch: 103 ms standstill, see above. I will look for the cause in the optimized build (step 5).
3. The falling front of Immigration shows below Home: up to 48 pt for about 80 ms when a pull closes the folder, 3–14 pt for about 50 ms when the folder opens. Cause: the front falls without the delay of the folders that lie on it, and it is as high as they are.
4. The paper's own name lies on the paper, see above. Cause: the name is at its last place at once, but the paper is still larger.
5. After a pull, the search field lies over the top of the passport's card for about 60 ms (21 pt), the first time about 100 ms (31 pt). The card shows through the glass.

## 4. Screenshots (version `0e44c00`)

`still-light`, `still-dark`, `still-text` (text size accessibility-large) and `still-many` (`-SampleVaultLarge`: 16 key documents, 13 folders, 28 papers in Immigration). Each one also has a `…-search.jpg`. They show the version with these fixes:

| Commit | What I saw | Now |
|---|---|---|
| `fc6a09e` | Many cards: the shadows of 13 edges added up to black on both sides of the thin stack. | Six edges show. The others go out of the screen. |
| `0e44c00` | Large text: the card cut its date ("14 Mar 2…"). In a deck, the labels of the lower part would show above the next card. | The small picture is left out with large text. The top row grows with the text. The date is complete. |
| `0e44c00` | Large text: the name of an open folder was 9 pt lower than the buttons beside it. | On one line. |
| `2c4352d` | Search: the tops of "Name" and "Expires" showed above the papers of the first folder. | They lie behind the papers. |
| `20e9709` | VoiceOver: the page of a paper had an element without a name, and the search field one for its symbol. | `accessibilityHidden(while:)` only hides. |

Dark mode has no fault that I can see.

**Not changed, please decide:**

- With 16 key documents, the deck is 1,000 pt high. No folder shows until you scroll. A limit (for example the 4 cards that you used last, and "All 16") would keep the folders on the first screen.
- When you scroll, the title bar gets a grey-blue background with a hard lower edge (`still-many`, second picture). A soft edge (`scrollEdgeEffectStyle(.soft, for: .top)`) could fit the look better.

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
