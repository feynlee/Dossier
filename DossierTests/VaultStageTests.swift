import CoreGraphics
import Foundation
import SwiftData
import Testing
@testable import Dossier

/// What opens and closes in the Vault, and where Back goes.
@MainActor
struct VaultStageTests {
    private let context: ModelContext
    private let stage = VaultStage()
    private let metrics = VaultMetrics(screen: CGSize(width: 402, height: 874), top: 62)
    private let identity = VaultStage.Front.folder("Identity")

    init() throws {
        let container = try ModelContainer(
            for: SourceDocument.self, Fact.self, TravelEvent.self, ProfileOverride.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        context = ModelContext(container)
    }

    private func add(_ hash: String, _ kind: DocumentKind, in category: String) -> SourceDocument {
        let document = SourceDocument(contentHash: hash, fileName: "\(hash).pdf", kind: kind, title: kind.displayName, engine: .privateCloudCompute, pageCount: 1)
        context.insert(document)
        document.placement = LibraryPlacement(person: "Li", category: category, folder: category, name: hash)
        return document
    }

    private func library(_ documents: [SourceDocument]) -> VaultLibrary {
        VaultLibraryMaker().library(of: documents, keys: KeyDocuments().json, categories: "")
    }

    /// Opens a folder, or one of its papers, as after the first frame of it.
    private func open(_ front: VaultStage.Front, page: PersistentIdentifier? = nil) {
        stage.open(front, page: page)
        stage.arrive()
    }

    @Test func aFolderOpensAfterItsFirstFrame() {
        stage.open(identity)
        #expect(!stage.isOpen && stage.fronts == [identity], "It's still drawn as it lay in the stack")
        stage.arrive()
        #expect(stage.front == identity && !stage.showsPage && stage.closesAll)
        stage.back()
        #expect(!stage.isOpen)
    }

    @Test func backGoesFromAPageToItsFolder() {
        let paper = add("a", .passport, in: "Identity").persistentModelID
        open(identity)
        stage.open(page: paper)
        #expect(stage.page == nil && stage.pages == [paper])
        stage.arrive()
        #expect(stage.page == paper && stage.showsPage && !stage.closesAll)
        stage.back()
        #expect(stage.page == nil && stage.front == identity, "The folder stays open")
        stage.back()
        #expect(!stage.isOpen)
    }

    @Test func backFromASearchResultSkipsTheFolder() {
        let paper = add("a", .passport, in: "Identity").persistentModelID, field = add("b", .visa, in: "Immigration").persistentModelID
        stage.open(identity, page: paper, focus: field)
        stage.arrive()
        #expect(stage.front == identity && stage.page == paper && stage.isDirect && stage.closesAll)
        #expect(stage.focus(of: paper) == field)
        stage.back()
        #expect(!stage.isOpen && stage.page == nil, "You didn't open the folder, so Back doesn't show it")

        open(identity)
        stage.open(page: paper)
        stage.arrive()
        #expect(!stage.closesAll && stage.focus(of: paper) == nil, "The next time, you did")
    }

    @Test func onlyTheLastOfTwoQuickTapsOpens() {
        let home = VaultStage.Front.folder("Home")
        stage.open(identity)
        stage.open(home)
        #expect(stage.fronts == [home])
        stage.arrive()
        #expect(stage.front == home)
        stage.open(identity)
        #expect(stage.front == home && stage.fronts == [home], "Something is open already")
    }

    @Test func whatIsOnItsWayBackTurnsAround() throws {
        let window = try showWhatMoves { [stage] in CGSize(width: stage.page == nil ? 0 : 100, height: stage.isOpen ? 100 : 0) }
        defer { window.isHidden = true }
        open(identity)
        stage.close()
        #expect(!stage.isOpen && stage.fronts == [identity], "Its papers still go in")
        stage.open(identity)
        #expect(stage.front == identity, "It has its papers, so it needs no first frame")

        let paper = add("a", .passport, in: "Identity").persistentModelID
        stage.open(page: paper)
        stage.arrive()
        stage.back()
        #expect(stage.page == nil && stage.pages == [paper], "It still flies to its place")
        stage.open(page: paper)
        #expect(stage.page == paper && stage.pages == [paper])
    }

    @Test func aCardThatWentBackGoesDownWithTheOthers() throws {
        let window = try showWhatMoves { [stage] in CGSize(width: 0, height: stage.isOpen ? 100 : 0) }
        defer { window.isHidden = true }
        let first = VaultStage.Front.card(add("a", .passport, in: "Identity").persistentModelID)
        let second = VaultStage.Front.card(add("b", .visa, in: "Immigration").persistentModelID)
        open(first)
        stage.back()
        #expect(stage.fronts == [first], "Its page draws it on its way back")
        stage.open(second)
        #expect(stage.fronts == [first, second], "Until the other one moves")
        stage.arrive()
        #expect(stage.fronts == [second], "Else it would stay at the top, behind the one that opens")
    }

    @Test func onlyTheLastOfTwoPapersGetsAPage() {
        let first = add("a", .passport, in: "Identity").persistentModelID, second = add("b", .passport, in: "Identity").persistentModelID
        open(identity)
        stage.open(page: first)
        stage.open(page: second)
        #expect(stage.pages == [second], "The other one stays in the folder")
        stage.arrive()
        #expect(stage.page == second && stage.pages == [second])
    }

    @Test func theSameTapTwiceWaitsForTheFirstFrame() {
        stage.open(identity)
        stage.open(identity)
        #expect(!stage.isOpen && stage.fronts == [identity])
        stage.arrive()
        #expect(stage.front == identity)
    }

    @Test func aPullGoesOneStepBackOrNowhere() {
        let paper = add("a", .passport, in: "Identity").persistentModelID
        open(identity)
        stage.open(page: paper)
        stage.arrive()
        let start = CGPoint(x: 200, y: 300)
        #expect(stage.canPull(from: start, metrics: metrics))
        #expect(!stage.canPull(from: CGPoint(x: 200, y: metrics.screen.height - 20), metrics: metrics), "The stack at the bottom isn't what you pull")

        stage.startPull(at: start, metrics: metrics)
        stage.pull(to: CGSize(width: 0, height: 20))
        #expect(stage.isPulling && stage.pull?.offset.height == 20)
        stage.letGo(velocity: .zero)
        #expect(!stage.isPulling && stage.pull == nil && stage.page == paper, "Not far enough")

        stage.startPull(at: start, metrics: metrics)
        stage.pull(to: CGSize(width: 0, height: 320))
        stage.letGo(velocity: CGPoint(x: 0, y: 400))
        #expect(stage.pull == nil && stage.page == nil && stage.front == identity)
    }

    @Test func aScrolledPageScrollsBeforeItCloses() {
        open(identity)
        let scroll = ScrollSpot()
        stage.folderScroll = scroll
        let papers = CGPoint(x: 200, y: 500), name = CGPoint(x: 200, y: metrics.openFolderY + 20)
        #expect(stage.canPull(from: papers, metrics: metrics))
        scroll.y = 120
        #expect(!stage.canPull(from: papers, metrics: metrics) && stage.canPull(from: name, metrics: metrics))
    }

    @Test func itFollowsTheDocuments() {
        let passport = add("a", .passport, in: "Identity"), visa = add("b", .visa, in: "Immigration")
        let id = passport.persistentModelID
        open(identity)
        stage.open(page: id)
        stage.arrive()
        stage.follow(library([passport, visa]))
        #expect(stage.page == id, "Nothing changed for what is open")

        let licence = add("c", .driversLicense, in: "Identity")
        passport.placement = LibraryPlacement(person: "Li", category: "Travel", folder: "Travel", name: "a")
        stage.follow(library([passport, visa, licence]))
        #expect(stage.page == nil && stage.front == identity, "The paper went to another folder, and this one stays open")

        stage.follow(library([visa]))
        #expect(!stage.isOpen && stage.fronts.isEmpty, "The folder is gone")
    }

    @Test func anActionWaitsUntilEverythingIsBack() async {
        open(identity)
        await withCheckedContinuation { done in
            stage.close { done.resume() }
        }
        #expect(!stage.isOpen)
        await withCheckedContinuation { done in
            stage.close { done.resume() }
        }
    }
}
