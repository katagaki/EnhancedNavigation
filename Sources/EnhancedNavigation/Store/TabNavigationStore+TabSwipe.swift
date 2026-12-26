import SwiftUI

public extension TabNavigationStore {
    var isSwipingBetweenTabs: Bool {
        tabSwipeNeighbour != nil || isSwipingToNewTab || tabSwipeTranslation != 0
    }
}

extension TabNavigationStore {

    var shouldPreloadNewTab: Bool {
        configuration.preloadsNewTab && preparedTab == nil && tabs.last?.id == selectedTabID
            && canBeginTabSwipe && !isSwipingBetweenTabs
    }

    var canBeginTabSwipe: Bool {
        !isFinishingNewTabSwipe && !isInteractivelyPopping && !isShowingTabSwitcher && !isPageClipActive
    }

    func updateTabSwipe(translation: CGFloat) {
        guard !isFinishingNewTabSwipe else { return }
        // A new swipe takes over from one still settling, whose completion
        // would otherwise take the page it uncovers away mid-swipe.
        tabSwipeGeneration += 1
        guard let index = tabs.firstIndex(where: { $0.id == selectedTabID }) else { return }
        let isNext = translation < 0
        let destination = index + (isNext ? 1 : -1)
        let opensNewTab = isNext && destination == tabs.count
        let neighbour = !opensNewTab && translation != 0 && tabs.indices.contains(destination)
            ? TabSwipeNeighbour(tabID: tabs[destination].id, isNext: isNext)
            : nil
        if neighbour != tabSwipeNeighbour {
            tabSwipeNeighbour = neighbour
        }
        if opensNewTab != isSwipingToNewTab {
            isSwipingToNewTab = opensNewTab
        }
        tabSwipeTranslation = (neighbour == nil && !opensNewTab) ? Self.rubberBanded(translation) : translation
    }

    /// Commits when the swipe, carried on by its release velocity, would have
    /// covered nearly a third of the page, or half the omnibox if that is
    /// less: a bar crowded with buttons leaves the omnibox too short to drag
    /// a third of the page along.
    func endTabSwipe(velocity: CGFloat, omniboxWidth: CGFloat = .infinity) {
        let width = tabSwipePageWidth
        guard width > 0 else {
            // Past the first tab the page only gives a little, so the finger's
            // speed is not the page's.
            cancelTabSwipe()
            return
        }
        let projected = tabSwipeTranslation + velocity * 0.2
        let threshold = min(width * 0.3, omniboxWidth > 0 ? omniboxWidth * 0.5 : .infinity)

        if isSwipingToNewTab {
            guard abs(projected) > threshold, projected < 0 else {
                cancelTabSwipe(velocity: velocity)
                return
            }
            if configuration.preloadsNewTab {
                settleTabSwipe(velocity: velocity, openingFrom: selectedTabID)
                return
            }
            let outgoingTabID = selectedTabID
            setWithoutAnimation {
                isSwipingToNewTab = false
                openTab()
                tabSwipeNeighbour = TabSwipeNeighbour(tabID: outgoingTabID, isNext: false)
                tabSwipeTranslation += width
            }
            settleTabSwipe(velocity: velocity)
            return
        }

        guard let neighbour = tabSwipeNeighbour else {
            cancelTabSwipe()
            return
        }
        guard abs(projected) > threshold, (projected < 0) == neighbour.isNext else {
            cancelTabSwipe(velocity: velocity)
            return
        }
        // Selected on release rather than once settled, so the incoming page
        // takes touches straight away and the next swipe can start from it.
        // The outgoing tab becomes the neighbour, placed where it already is.
        let outgoingTabID = selectedTabID
        setWithoutAnimation {
            select(neighbour.tabID)
            tabSwipeNeighbour = TabSwipeNeighbour(tabID: outgoingTabID, isNext: !neighbour.isNext)
            tabSwipeTranslation += neighbour.isNext ? width : -width
        }
        settleTabSwipe(velocity: velocity)
    }

    func cancelTabSwipe(velocity: CGFloat = 0) {
        guard !isFinishingNewTabSwipe, isSwipingBetweenTabs else { return }
        settleTabSwipe(velocity: velocity)
    }

    /// Puts the page straight back in place, with no spring to wait for.
    func resetTabSwipe() {
        tabSwipeGeneration += 1
        setWithoutAnimation {
            tabSwipeTranslation = 0
            tabSwipeNeighbour = nil
            isSwipingToNewTab = false
        }
    }

    #if os(iOS)
    /// Hands a sideways swipe over to an overview drag, which `begin` starts.
    /// The page is put back in place first, or its snapshot shows it
    /// mid-slide, with the screen held still over the frames that takes.
    func liftTabSwipe(begin: () -> Void) async {
        let cover = WindowSnapshotter.coverScreen()
        defer { cover?.isHidden = true }
        // Once the cover is up: put back sooner, the page flashes at rest.
        await FrameClock.waitForSettledFrames()
        resetTabSwipe()
        await FrameClock.waitForSettledFrames()
        begin()
    }
    #endif

    /// Springs from the speed the finger let go at, so a flick carries on
    /// into the settle rather than stopping dead and starting again.
    private func settleTabSwipe(velocity: CGFloat, openingFrom origin: UUID? = nil) {
        let target = origin == nil ? 0 : -tabSwipePageWidth
        if origin != nil {
            isFinishingNewTabSwipe = true
        }
        tabSwipeGeneration += 1
        let generation = tabSwipeGeneration
        // A spring's initial velocity is a fraction of the distance it covers
        // per second. Bounded, as a page released just short of rest would
        // otherwise be flung off it.
        let distance = target - tabSwipeTranslation
        let relativeVelocity = abs(distance) < 1 ? 0 : min(max(velocity / distance, -12), 12)
        withAnimation(.interpolatingSpring(duration: 0.35, bounce: 0, initialVelocity: relativeVelocity)) {
            tabSwipeTranslation = target
        } completion: { [self] in
            guard generation == tabSwipeGeneration else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                tabSwipeNeighbour = nil
                isSwipingToNewTab = false
                guard let origin else { return }
                isFinishingNewTabSwipe = false
                tabSwipeTranslation = 0
                guard origin == selectedTabID, tabs.last?.id == origin else { return }
                let incoming = preparedTab ?? Tab()
                preparedTab = nil
                _ = appendTab(incoming, inBackground: false)
            }
        }
    }

    /// With no destination past the end, the page gives a little and then resists.
    static func rubberBanded(_ translation: CGFloat, reach: CGFloat = 48) -> CGFloat {
        copysign(reach * log1p(abs(translation) / reach), translation)
    }
}
