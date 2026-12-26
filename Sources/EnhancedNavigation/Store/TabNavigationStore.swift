import Observation
import SwiftUI

/// A browser-style set of tabs, each with its own `NavigationPath`, that
/// remembers what every page called itself so the chrome can label stacks it
/// cannot read, restores each tab down to the page it was left on, and runs a
/// zoom transition into a tab switcher.
@Observable
public final class TabNavigationStore<Root: TabRoot, Identity: TabPageIdentity> {

    public typealias Tab = NavigationTab<Root, Identity>
    public typealias PathToken = Identity.PathToken

    @ObservationIgnored public let configuration: TabStoreConfiguration

    public internal(set) var tabs: [Tab]
    public internal(set) var selectedTabID: UUID
    public internal(set) var liveTabIDs: [UUID] {
        didSet { updateMountedTabIDs() }
    }
    public internal(set) var visitCounts: [String: Int]

    /// Drives the chrome. Changed without an animation, or the toolbars
    /// cross-fade across the whole transition.
    public internal(set) var isShowingTabSwitcher = false

    /// Drives the geometry, and is what the transition animates.
    public internal(set) var isPageCollapsed = false

    /// Keeps the zoom crop in place until the page has finished expanding.
    public internal(set) var isPageClipActive = false

    /// Hands the card's snapshot the collapsed page's place. Flipped only once
    /// the spring has settled: swapping on a fraction of the duration leaves
    /// the page a few points short of the snapshot, and the two cross-fade
    /// visibly out of register.
    public internal(set) var isPageSwappedForSnapshot = false

    /// Hides the live page while it zooms into or out of its card, with its
    /// snapshot drawn in its place, so the zoom only ever moves a picture.
    /// Drawn live, the page re-renders its content, bars and glass at every
    /// scale of the spring, a tab mounted by the selection is still settling
    /// on its first frames, and the page loses its top safe area the moment
    /// it shrinks off the status bar, which jumps its content up a bar.
    public var isPageZoomingAsSnapshot: Bool { snapshotStandInTabID != nil }

    /// The tab whose snapshot is laid over the page while it zooms into or out
    /// of its card. Cleared immediately once the expand lands so the live view
    /// is interactable right away.
    public internal(set) var snapshotStandInTabID: UUID?

    /// Progress (`0...1`) of an interactive vertical omnibox drag toward the
    /// tab overview, or `nil` when not dragging.
    public internal(set) var overviewDragProgress: CGFloat?

    /// Live 2D finger translation during an interactive overview drag so the
    /// shrinking page follows the finger continuously in both axes.
    public internal(set) var overviewDragTranslation: CGSize = .zero

    /// Which edge started the current interactive overview drag.
    public internal(set) var overviewDragEdge: TabOmniboxEdge = .bottom

    /// Vertical rubber-band offset when dragging the omnibox in a direction
    /// that has no destination (e.g. down on a bottom bar).
    public internal(set) var overviewBounceOffset: CGFloat = 0

    /// While a swipe-back is in flight the path has already popped, so the
    /// chrome would flip to the previous page before the gesture is
    /// committed, and stay wrong if the swipe is cancelled.
    public internal(set) var isInteractivelyPopping = false
    var frozenCanGoBack: Bool?
    var frozenPageIdentity: Identity?

    /// Kept apart from the translation, which changes every frame of a
    /// swipe, so only the pages read it and not the whole stack.
    public internal(set) var tabSwipeNeighbour: TabSwipeNeighbour? {
        didSet { updateMountedTabIDs() }
    }
    /// True while swiping left past the last tab to open a new tab.
    public internal(set) var isSwipingToNewTab = false
    public internal(set) var tabSwipeTranslation: CGFloat = 0
    var tabSwipePageWidth: CGFloat = 0
    @ObservationIgnored var tabSwipeGeneration = 0

    /// The live tabs and a swipe's neighbour: what `LiveTabStack` keeps
    /// mounted. A set rather than the live order, which every selection
    /// reshuffles, so a swipe that starts or commits on tabs already
    /// mounted does not rebuild every tab's content mid-swipe.
    var mountedTabIDs: Set<UUID> = []
    var preparedTab: Tab?
    var isFinishingNewTabSwipe = false

    /// Routed through the store rather than a preference: a switcher's
    /// NavigationStack does not propagate preferences out to the shell.
    public internal(set) var cardFrames: [UUID: CGRect] = [:]

    /// Frozen when a transition starts: cards keep reporting frames while the
    /// grid lays out, and a target that moves mid-flight makes the page jump.
    public internal(set) var collapseTarget: CGRect?

    /// The tab being dragged to a new place, whose card stands in for where
    /// it will land. Set once the drag reaches a card rather than on lift, so
    /// the lift preview is taken of the card and not of its placeholder.
    public internal(set) var reorderingTabID: UUID?
    @ObservationIgnored var draggedTabID: UUID?
    @ObservationIgnored var reorderDropTarget: TabReorderDropTarget?

    /// What each tab has visited, indexed by depth in its path. A
    /// NavigationPath cannot be read back, so the store keeps its own record
    /// to offer a back history.
    public internal(set) var pageHistories: [UUID: [Identity]] = [:]

    /// Pages a tab is showing that never entered its path, newest last.
    public internal(set) var overlayPages: [UUID: [OverlayPage<Identity>]] = [:]

    /// Tabs whose stack has been read back from last session but not yet
    /// rebuilt: the pages behind it are looked up when the tab is first shown.
    public internal(set) var tabsAwaitingPathRestore: Set<UUID> = []

    public internal(set) var snapshots: [UUID: PlatformImage] = [:]

    /// Called with the identifiers of tabs that have just been closed, so
    /// state kept alongside the store can be let go of too.
    @ObservationIgnored public var onTabsClosed: (([UUID]) -> Void)?

    @ObservationIgnored var isPersistenceScheduled = false
    @ObservationIgnored var hasLoadedPersistedSnapshots = false
    @ObservationIgnored var mediaPages: [UUID: [PathToken: MediaPage]] = [:]
    /// Observed on its own, so a page handing its bar new items does not
    /// invalidate everything that reads the store.
    @ObservationIgnored let barItems = TabBarItemRegistry()

    /// Side-effect free, so a store made by a view's `@State` initialiser,
    /// which runs on every init of the view, costs nothing when discarded.
    /// Call `loadPersistedSnapshots()` once the store is the one in use.
    public init(
        configuration: TabStoreConfiguration,
        tabs: [Tab] = [],
        selectedTabID: UUID? = nil,
        pageHistories: [UUID: [Identity]] = [:]
    ) {
        self.configuration = configuration
        // The label a tab card shows comes from the tab, not from its history,
        // so a tab that has not been rebuilt yet would call itself by its root.
        var restored = tabs.isEmpty ? [Tab()] : tabs
        for index in restored.indices {
            restored[index].pageIdentity = pageHistories[restored[index].id]?.last
        }
        self.tabs = restored
        let selected = selectedTabID.flatMap { candidate in
            restored.contains { $0.id == candidate } ? candidate : nil
        }
        let resolved = selected ?? restored[0].id
        self.selectedTabID = resolved
        self.liveTabIDs = [resolved]
        self.mountedTabIDs = [resolved]
        self.visitCounts = Self.loadVisitCounts(configuration: configuration)
        self.pageHistories = pageHistories
        self.tabsAwaitingPathRestore = Set(
            pageHistories.filter { $0.value.count > 1 }.keys
        )
    }

    public var selectedTab: Tab {
        // Never subscripts, so a stale selection cannot crash mid-removal.
        tabs.first { $0.id == selectedTabID } ?? tabs.first ?? Tab()
    }

    public var canCloseTabs: Bool {
        tabs.count > 1
    }

    public func isLive(_ tabID: UUID) -> Bool {
        liveTabIDs.contains(tabID)
    }

    /// Written only when the set changes: an equal assignment still
    /// notifies its observers.
    private func updateMountedTabIDs() {
        var mounted = Set(liveTabIDs)
        if let neighbour = tabSwipeNeighbour {
            mounted.insert(neighbour.tabID)
        }
        if mounted != mountedTabIDs {
            mountedTabIDs = mounted
        }
    }

    func tab(_ tabID: UUID) -> Tab? {
        tabs.first { $0.id == tabID } ?? (preparedTab?.id == tabID ? preparedTab : nil)
    }
}
