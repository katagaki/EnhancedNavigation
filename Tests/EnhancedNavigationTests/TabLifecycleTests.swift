import Foundation
import Testing
@testable import EnhancedNavigation

@Suite("Tab lifecycle")
struct TabLifecycleTests {

    @Test func startsWithOneSelectedLiveTab() {
        let store = makeStore()
        #expect(store.tabs.count == 1)
        #expect(store.selectedTabID == store.tabs[0].id)
        #expect(store.liveTabIDs == [store.selectedTabID])
        #expect(!store.canCloseTabs)
    }

    @Test func openingATabSelectsItUnlessInBackground() {
        let store = makeStore()
        let first = store.selectedTabID

        let background = store.openTab(inBackground: true)
        #expect(store.selectedTabID == first)
        #expect(!store.isLive(background))

        let foreground = store.openTab(at: .library)
        #expect(store.selectedTabID == foreground)
        #expect(store.isLive(foreground))
        #expect(store.selectedTab.root == .library)
        #expect(store.tabs.map(\.id) == [first, background, foreground])
    }

    @Test func openingATabPushingAValueLandsOnIt() {
        let store = makeStore()
        store.openTab(pushing: 7)
        #expect(store.tabs.count == 2)
        #expect(store.selectedTab.path.count == 1)
        #expect(store.selectedTab.canGoBack)
    }

    @Test func closingTheSelectedTabSelectsItsNeighbour() {
        let store = makeStore()
        let first = store.selectedTabID
        let second = store.openTab()
        let third = store.openTab()
        var closed: [UUID] = []
        store.onTabsClosed = { closed += $0 }

        store.select(second)
        store.close(second)
        #expect(store.tabs.map(\.id) == [first, third])
        #expect(store.selectedTabID == third)
        #expect(!store.liveTabIDs.contains(second))
        #expect(closed == [second])

        store.close(third)
        #expect(store.selectedTabID == first)
    }

    @Test func steppingThroughTabsWrapsAround() {
        let store = makeStore()
        let a = store.selectedTabID
        let b = store.openTab()
        let c = store.openTab()

        store.selectAdjacentTab(offset: 1)
        #expect(store.selectedTabID == a)
        store.selectAdjacentTab(offset: 1)
        #expect(store.selectedTabID == b)
        store.selectAdjacentTab(offset: -1)
        store.selectAdjacentTab(offset: -1)
        #expect(store.selectedTabID == c)
    }

    @Test func selectingByPositionIgnoresMissingTabs() {
        let store = makeStore()
        let a = store.selectedTabID
        let b = store.openTab()

        store.selectTab(atPosition: 0)
        #expect(store.selectedTabID == a)
        store.selectTab(atPosition: 5)
        #expect(store.selectedTabID == a)
        store.selectTab(atPosition: 1)
        #expect(store.selectedTabID == b)
    }

    @Test func theLastTabCannotBeClosed() {
        let store = makeStore()
        let only = store.selectedTabID
        store.close(only)
        #expect(store.tabs.map(\.id) == [only])
    }

    @Test func closingAllLeavesOneFreshTab() {
        let store = makeStore()
        let ids = [store.selectedTabID, store.openTab(), store.openTab()]
        var closed: [UUID] = []
        store.onTabsClosed = { closed = $0 }

        store.closeAll()
        #expect(store.tabs.count == 1)
        #expect(!ids.contains(store.selectedTabID))
        #expect(store.liveTabIDs == [store.selectedTabID])
        #expect(closed == ids)
    }

    @Test func movingATabTakesTheDestinationsPlace() {
        let store = makeStore()
        let a = store.selectedTabID
        let b = store.openTab()
        let c = store.openTab()

        store.moveTab(a, to: c)
        #expect(store.tabs.map(\.id) == [b, c, a])

        store.moveTab(a, to: b)
        #expect(store.tabs.map(\.id) == [a, b, c])

        store.moveTab(b, to: b)
        #expect(store.tabs.map(\.id) == [a, b, c])
    }

    @Test func liveTabsAreEvictedLeastRecentlyUsedFirst() {
        let store = makeStore(liveTabLimit: 2)
        let a = store.selectedTabID
        let b = store.openTab()
        let c = store.openTab()
        #expect(store.liveTabIDs == [b, c])

        store.select(b)
        store.select(a)
        #expect(store.liveTabIDs == [b, a])
    }

    @Test func aSwipeMountsItsNeighbourAndItsCommitKeepsTheMountedSet() {
        let store = makeStore(liveTabLimit: 2)
        let a = store.selectedTabID
        let b = store.openTab()
        let c = store.openTab()
        store.select(b)
        #expect(store.mountedTabIDs == [b, c])

        store.tabSwipePageWidth = 400
        store.updateTabSwipe(translation: 40)
        #expect(store.mountedTabIDs == [a, b, c])

        store.updateTabSwipe(translation: -200)
        #expect(store.mountedTabIDs == [b, c])
        store.endTabSwipe(velocity: 0)
        #expect(store.selectedTabID == c)
        #expect(store.liveTabIDs == [b, c])
        #expect(store.mountedTabIDs == [b, c])
    }

    @Test func aDragAcrossHalfAShortOmniboxCommits() {
        let store = makeStore()
        let a = store.selectedTabID
        let b = store.openTab(inBackground: true)
        store.tabSwipePageWidth = 400

        store.updateTabSwipe(translation: -60)
        store.endTabSwipe(velocity: 0)
        #expect(store.selectedTabID == a)

        store.updateTabSwipe(translation: -60)
        store.endTabSwipe(velocity: 0, omniboxWidth: 100)
        #expect(store.selectedTabID == b)
    }

    @Test func preparedTabIsPrivateUntilTheSwipeCommits() async {
        var configuration = makeConfiguration(liveTabLimit: 1)
        configuration.preloadsNewTab = true
        let store = TestStore(configuration: configuration)
        let first = store.selectedTabID
        store.tabSwipePageWidth = 400
        #expect(store.shouldPreloadNewTab)
        let prepared = TestStore.Tab()
        store.preparedTab = prepared
        store.setPageIdentity(.home, for: prepared.id)
        store.updateTabSwipe(translation: -40)
        store.endTabSwipe(velocity: 0)
        await store.flushPersistence()
        #expect(store.preparedTab?.id == prepared.id)
        #expect(store.liveTabIDs == [first])
        #expect(TestStore.restored(configuration: configuration).tabs.map(\.id) == [first])

        store.updateTabSwipe(translation: -180)
        store.endTabSwipe(velocity: 0)
        await store.flushPersistence()
        #expect(store.preparedTab == nil)
        #expect(store.selectedTabID == prepared.id)
        #expect(store.selectedTab.pageIdentity == .home)
        #expect(store.liveTabIDs == [prepared.id])
        await store.flushPersistence()
        #expect(TestStore.restored(configuration: configuration).selectedTabID == prepared.id)
    }

    @Test func swipingLeftPastTheLastTabOpensANewTab() {
        let store = makeStore()
        let first = store.selectedTabID
        store.tabSwipePageWidth = 400

        // Short drag does not create a tab.
        store.updateTabSwipe(translation: -40)
        #expect(store.isSwipingToNewTab)
        #expect(store.tabSwipeTranslation == -40)
        store.endTabSwipe(velocity: 0)
        #expect(store.tabs.count == 1)
        #expect(store.selectedTabID == first)

        // Past threshold opens and selects a new tab.
        store.updateTabSwipe(translation: -160)
        #expect(store.isSwipingToNewTab)
        store.endTabSwipe(velocity: 0)
        #expect(store.tabs.count == 2)
        #expect(store.selectedTabID == store.tabs[1].id)
        #expect(!store.isSwipingToNewTab)
        #expect(store.liveTabIDs == [first, store.tabs[1].id])
    }

    @Test func swipingRightAtTheFirstTabRubberBandsWithoutSwitching() {
        let store = makeStore()
        let first = store.selectedTabID
        store.openTab(inBackground: true)
        store.tabSwipePageWidth = 400

        store.updateTabSwipe(translation: 200)
        #expect(store.tabSwipeNeighbour == nil)
        #expect(!store.isSwipingToNewTab)
        #expect(store.tabSwipeTranslation > 0 && store.tabSwipeTranslation < 200)
        store.endTabSwipe(velocity: 500)
        #expect(store.selectedTabID == first)
        #expect(store.tabs.count == 2)
    }

    @Test func verticalOmniboxDragOpensOverviewOrBounces() {
        let store = makeStore()

        // Bottom omnibox: dragging down bounces.
        store.updateOverviewDrag(translation: CGSize(width: 0, height: 60), edge: .bottom)
        #expect(store.overviewDragProgress == nil)
        #expect(store.overviewBounceOffset > 0)
        store.endOverviewDrag(velocity: 0, edge: .bottom)
        #expect(!store.isShowingTabSwitcher)

        // Bottom omnibox: dragging up past threshold opens overview.
        store.updateOverviewDrag(translation: CGSize(width: 0, height: -120), edge: .bottom)
        #expect(store.isInteractivelyOpeningOverview)
        #expect(store.isPageClipActive)
        store.endOverviewDrag(velocity: 0, edge: .bottom)
        #expect(store.isShowingTabSwitcher)
        #expect(store.isPageCollapsed)
        #expect(store.overviewDragProgress == nil)

        // Top omnibox: dragging up bounces, dragging down opens overview.
        let padStore = makeStore()
        padStore.updateOverviewDrag(translation: CGSize(width: 0, height: -60), edge: .top)
        #expect(padStore.overviewDragProgress == nil)
        #expect(padStore.overviewBounceOffset < 0)
        padStore.endOverviewDrag(velocity: 0, edge: .top)
        #expect(!padStore.isShowingTabSwitcher)

        padStore.updateOverviewDrag(translation: CGSize(width: 0, height: 120), edge: .top)
        #expect(padStore.isInteractivelyOpeningOverview)
        padStore.endOverviewDrag(velocity: 0, edge: .top)
        #expect(padStore.isShowingTabSwitcher)
        #expect(padStore.isPageCollapsed)
    }

    @Test func withTheOverviewOffTheOmniboxOnlyBounces() {
        let store = makeStore()
        store.updateOverviewDrag(translation: CGSize(width: 0, height: 200), edge: .top, opensOverview: false)
        #expect(store.overviewDragProgress == nil)
        #expect(store.overviewBounceOffset > 0)
        store.endOverviewDrag(velocity: 2000, edge: .top)
        #expect(!store.isShowingTabSwitcher)
        #expect(!store.isPageCollapsed)
    }

    @Test func liftingASidewaysSwipePutsThePageBackFirst() {
        let store = makeStore()
        store.openTab(inBackground: true)
        store.tabSwipePageWidth = 400
        store.updateTabSwipe(translation: -150)
        #expect(store.isSwipingBetweenTabs)

        store.resetTabSwipe()
        #expect(!store.isSwipingBetweenTabs)
        store.updateOverviewDrag(translation: CGSize(width: -150, height: -40), edge: .bottom)
        #expect(store.isInteractivelyOpeningOverview)
        #expect(store.overviewDragTranslation.width == -150)
    }

    @Test func aTabPlayingMediaIsNeverEvicted() {
        let store = makeStore(liveTabLimit: 2)
        let a = store.selectedTabID
        let player = FakePlayer()
        store.registerMediaPage(1, in: a, ownsMedia: { player.isPlaying }, stop: player.stop)

        let b = store.openTab()
        let c = store.openTab()
        #expect(store.hasPlayingMedia(in: a))
        #expect(store.liveTabIDs == [a, c])
        #expect(!store.isLive(b))
    }

    @Test func frequentlyVisitedRootsCountOpensAndNavigations() {
        let store = makeStore()
        store.openTab(at: .settings)
        store.openTab(at: .library)
        store.navigate(to: TestRoot.library)
        store.openTab(at: .home)

        #expect(store.frequentlyVisitedRoots == [.library, .settings])
        #expect(store.visitCounts["home"] == nil)
    }
}
