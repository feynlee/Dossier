# Dossier

A private iOS 27 vault that reads your identity, immigration and housing documents from an iCloud Drive
folder, extracts the facts with Apple's Private Cloud Compute, verifies them, and stores them encrypted on
the device. It answers questions through Siri, draws your history on a timeline and map, and fills
forms: on websites, in PDFs, and one field at a time in any app.
Design system and architecture: https://claude.ai/artifact/5s2cvvfakSxCnfqp95FNkW

## Features

| Tab or surface | What it does |
| --- | --- |
| Vault | One stack: your Key documents as a deck of cards, then a folder for each category. A tap opens a folder where it lies, and its papers come out. A tap on a paper or a card grows it into the document's page. What isn't open lies at the bottom as a thin stack; a tap there puts everything back. Pull down to go one step back. A new file shows under "Not sorted yet" while it's read, then flies to its folder. Drag a paper to another folder to move it |
| Adding documents | + opens the Files picker: open any folder (iCloud Drive included) and select several files. Only added files are read; a changed file is read again and its result replaced. A file that's already in the vault, byte for byte, isn't added again |
| Scanning | + › Scan Documents: the page is outlined live and taken automatically once steady (Auto, the default, set in Settings) or with the shutter (Manual). Keep taking pages; review to retake, crop, rotate or delete any page. Saved as one PDF to a folder in iCloud Drive (the default from Settings, else the last folder used, changeable for each scan), then read like any added file |
| Editing a file | On a document's page (••• or Source): Edit Pages shows the pages in a grid to select, drag into a new order, rotate, delete, or insert pages from a scan; a PDF is saved in place, a photo becomes a new PDF in iCloud Drive (the photo isn't changed). Replace File swaps in a new scan (written over the PDF after confirming) or another file you choose. Pages that show a number need Face ID first. The document is read again afterwards |
| From other apps | Dossier is in the share sheet and Open In for PDFs and photos. A file already in iCloud Drive is added where it is ("Added Passport.pdf from iCloud Drive › IDs"); anything else is saved to an iCloud Drive folder you choose (same default as scans), keeping its type, then added. Files wait until Dossier is unlocked |
| Personal information | Name, birth date, sex, place of birth, nationality, A-Number, current passport and licence numbers, and current address, reconciled across documents. Agreeing values are accepted automatically; any value can be edited |
| More details and family | Besides each kind's important fields, documents are read for other useful details (height, phone, employer…) and the holder's family named on them (parents, spouse, children, siblings, with their own details), plus anything listed in Settings › Also look for. They show on each document under More details and per person, and in Personal information under More about you and Family, merged across documents. Identification numbers among them are sealed behind Face ID |
| Deleting fields | Swipe or touch and hold a field to delete it; it isn't read back when the document is read again (••• › Restore Deleted Fields brings them back). Details can be edited or deleted from Personal information for every document at once |
| Checking fields | Each document's page. Fields Dossier wasn't sure about show Edit and Looks Right in the row; two readings that differ show both to pick from. Any field can be edited (a date picker for dates, with the line it was read from). Confirming a name, birth date, sex, place of birth, nationality or A-Number confirms the same reading on your other documents and on documents you add later. Documents that disagree are resolved in Personal information |
| Document page | The first page as a sheet of paper, then the fields, each with a Copy button. Tap a field to see the line it was read from and to edit it; tap the paper to read the whole file, zoomable. Opening a document asks for Face ID once (or reuses the app unlock), which shows the file and every number until you leave the page or Dossier locks |
| Answers in search | Type "my passport number", "rent" or "when does Mei's EAD expire" in the Vault's search (pull the Vault down, or ••• › Search): the value is on top, with Copy and the document it's from. Rules only, on this iPhone, and only when it's clear what you ask for (`VaultAnswer`). A document's name just finds the document: the folders stay, and list what was found in them |
| Reminders | A notification at 10 in the morning before a document expires. Off until you turn it on, on the document's page or in Settings › Reminders: the best times for each kind, or the same for all. It says the kind of document and how long is left, never a number |
| Timeline › List | Year scrubber, homes, trips, statuses and address gaps (with "Add address") for the selected year |
| Timeline › Map | Homes as numbered pins joined by moves; trips with a destination as arcs; the scrubber moves the camera |
| Timeline › Overview | Swimlanes for homes, status, documents and trips, days abroad per year, and an "on this date" crosshair |
| Forms | One catalog of everything Dossier can fill (you, documents, current and previous addresses with dates, trips and arrivals, family) and one matcher for every kind of form: per-site memory, autofill hints, rules that know whose value a field wants and which history list it's in, then the model from labels only. PDF forms: check the values, then save a filled copy |
| Fill in Safari | The DossierSafari extension: on a page with a form, a button says how much it can fill ("Fill 12 fields"). One tap and Face ID fill it; the button then says "Filled 12 fields", with Undo. Tapping a field offers values for that field. It never submits. The × hides the button on that site |
| Fill a website | Forms › Fill a website: sites open in Dossier's browser. One tap on Fill enters what Dossier knows. A bar then says what it did, with Undo, and Review to check the values, choose others (remembered for the site) and attach vault files. It fills dropdowns, radios and split dates from an isolated script world, and never submits. Repeated sections fill in page order and continue after the site's Add button. Numbers need Face ID; without it the rest is still filled. Try it with `SampleDocuments/Sample web form.html` |
| AutoFill everywhere | The DossierAutoFill extension: in any app, touch and hold a field › AutoFill › Dossier, unlock, pick a value. It reads a sealed copy of the catalog from the Keychain group shared with the app; numbers need Face ID |
| Siri and Shortcuts | "What's my passport number in Dossier", expiry dates, "Where did I live", days abroad. "My passport" is the one in use; a family member's says whose it is ("When does Mei's passport expire in Dossier") |
| App lock | Face ID (passcode fallback) on launch, when the iPhone locks, and after 1 minute in the background (Immediately, 1, 5 or 15 minutes in Settings). The lock covers open sheets too |
| Managing documents | All in the Vault. One document: touch and hold it, or use the ••• menu on its page (Read Again, Remove from Vault). Several: ••• › Select, then Read Again, Move or Remove in the bottom bar. All: ••• › Read All Again or Remove All Documents (documents, edits, timeline and keys), which leaves the empty Vault ready to add files again. Removing never deletes the file itself |
| Settings | Preferences only: Private Cloud Compute on/off, family and other details on/off, details to also look for, scanning (auto-capture, default scan folder), app lock and its timeout |

## Layout

| Folder | What |
| --- | --- |
| `Dossier/App` | Entry point, `VaultStore` (shared SwiftData container), tabs, `AppLock` (whole-app lock and app-switcher cover) |
| `Dossier/DesignSystem` | Indigo tint tokens, `BadgedTile`, `RevealState` (the numbers that a page shows after Face ID) |
| `Dossier/Models` | SwiftData `SourceDocument`, `Fact`, `TravelEvent`; `FactKey`, `DocumentKind` |
| `Dossier/Security` | `VaultKeys` (Keychain AES key + Secure Enclave key), `Sealer`, Face ID, `VaultReader` |
| `Dossier/Scan` | Camera and live page detection (`ScanCamera`, adapted from BillSplit), `ScannedPage` (perspective-corrected pages, PDF), `ScanSession` (auto-capture, retake), `ScanFolders` (iCloud Drive folders), `DocumentScanner` screens, `PageEditor` (edit a file's pages) |
| `Dossier/Ingestion` | `FileAccess` (a bookmark per added file), folder browsing for the checklist, page rendering, Vision text (with line positions) and PDF417 |
| `Dossier/Parsing` | `MRZParser` (ICAO 9303 TD1/TD3 with check digits), `AAMVAParser`, `SimpleDate` |
| `Dossier/Extraction` | `@Generable` schema, `DocumentExtractor` (PCC with on-device fallback), `Verifier` |
| `Dossier/Import` | `ImportCoordinator`: a queue of added files → download → read → extract → verify → seal, one result per file |
| `Dossier/Profile` | `Reconciler` (pure matching rules), `Profile` (compiled personal information and your edits), `SharedConfirmation` (a confirmation reaches every document with the same reading) |
| `Dossier/Timeline` | `LifeTimeline` (pure interval logic), `TimelineLoader`, `Geocoder` |
| `Dossier/WebFill` | `WebFillSession` (browser, scan, fill, attach) and `WebFillScript` (the page scripts) |
| `Dossier/Shared` | Shared with the AutoFill extension: `FormEntry`, `AutoFillStore` |
| `DossierAutoFill` | The AutoFill extension (text insertion) |
| `DossierSafari` | The Safari extension: `content.js` reads and fills the page with the same code as `WebFillScript`, and the native handler matches fields and opens values after Face ID |
| `Dossier/Forms` | `FormCatalog` (everything fillable), `FormMatcher` and `FieldAssistant` (matching; labels only to the model), `FormFiller` (PDFKit), `AddressParts` |
| `Dossier/Intents` | App Intents, entities and App Shortcuts |
| `Dossier/Features` | SwiftUI screens |
| `SampleDocuments` | Specimen passport, two leases, an I-94 history and a fillable form, all made up |
| `Tools/make_assets.py` | Regenerates the app icon and the sample documents |

## Turning on filling

An app can't turn on its own Safari extension or AutoFill. `Dossier/Features/Setup` has a guide with drawings of
the exact switches. It opens by itself once, after the first documents are read, then from Settings › AutoFill
and from the Forms tab.

- Safari: Open Settings goes straight to Dossier's page. When you come back, the guide says which of the two
  switches (Allow Extension, then All Websites) is still off.
- Other apps: Apple's own alert turns on AutoFill in one tap. After a no, the guide shows the switch in Settings.
- Practice form: Try It in Safari opens a made-up form. Dossier serves it to this iPhone only, for 20 seconds,
  and the page can't send what you fill in.

## Launch arguments

Debug builds only. The UI tests use them.

| Argument | What it does |
| --- | --- |
| `-SampleVault` | Starts with made-up documents and nothing else, without the app lock |
| `-SampleVaultStale` | With `-SampleVault`: Dossier reads the samples again, as after an update that changes how documents are read |
| `-SampleVaultLarge` | In place of `-SampleVault`: about 160 documents in every category, to measure the speed with. They are made at the first start and stay |
| `-FillSetupPreview` | With `-SampleVault`: the filling guide opens with every switch off, and never leaves Dossier. The first Open Settings changes nothing; the second turns the switch on |

Made-up documents have a database of their own, so the documents you added stay.

## Measuring speed

- `DossierUITests/SpeedTests.swift` measures the launch, scrolling, and opening a folder and a document. A normal
  test run skips it; the comment at its top has the command.
- Dossier marks its slow steps (`Dossier/App/Speed.swift`). Instruments shows them under os_signpost, in the
  category Speed. After a run in the Simulator, this lists them:
  `xcrun simctl spawn booted log show --last 5m --signpost --predicate 'category == "Speed"'`.
- Xcode's Run makes a Debug build, which can be several times slower than the app you use every day.

## Privacy decisions

- Source files are read in place and never copied. Source crops are re-rendered from the file on demand.
- Every value is sealed. Document, A-, receipt and I-94 numbers are encrypted to a Secure Enclave key that
  needs Face ID; everything else uses a device-only Keychain AES key. Only non-birth dates are stored in the
  clear, for expiry badges.
- Private Cloud Compute sees one document per request. Form matching sends only field labels.
- The whole app locks behind Face ID. Turning the lock off or lengthening the timeout needs Face ID, so
  someone holding your unlocked phone can't weaken it. Revealing a number still asks again.
- Siri says only the last four characters of a number. Intents need the device unlocked.
- MapKit geocoding receives address strings only; coordinates stay in memory.

## Requirements

- Xcode 27, iOS 27.
- The `com.apple.developer.private-cloud-compute` entitlement (Small Business Program).

## Try it in the Simulator

Copy `SampleDocuments/*` into the Files app (On My iPhone), choose that folder on first launch, and enroll
Face ID from the Simulator's Features menu to reveal masked numbers. Use `Sample application form.pdf` in
the Forms tab.
