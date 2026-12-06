import SwiftUI

public extension TabNavigationStore {

    /// Shows the tab grid from a layout that keeps a visible tab strip.
    func showTabOverview() {
        showTabSwitcher()
    }

    func showTabSwitcher() {
        // Only of a page at rest. Over a growth cut short the window holds the
        // zoom mid-flight, grid bar and all, and that card would then grow
        // back out of it every visit after; a page still growing has had no
        // chance to change since its last snapshot anyway.
        if !isPageClipActive {
            captureSelectedTabSnapshot()
        }
        freezeCollapseTarget()
        setWithoutAnimation {
            isPageClipActive = true
            isShowingTabSwitcher = true
            // Collapses as the snapshot just taken, or as the one a growth cut
            // short was already showing. Only a page that has never been
            // captured collapses live.
            snapshotStandInTabID = snapshots[selectedTabID] != nil ? selectedTabID : nil
            isPageZoomingAsSnapshot = snapshotStandInTabID != nil
        }
        // A tick later, as with the growth: in the same pass, the swap to the
        // snapshot is swept into the zoom's animation and cross-fades.
        Task { @MainActor in
            // Dismissed within the tick, before anything moved.
            guard self.isShowingTabSwitcher else {
                self.setWithoutAnimation {
                    self.isPageClipActive = false
                    self.isPageZoomingAsSnapshot = false
                    self.snapshotStandInTabID = nil
                }
                return
            }
            withAnimation(self.configuration.switcherAnimation, completionCriteria: .removed) {
                self.isPageCollapsed = true
            } completion: {
                // Not if the collapse was reversed while it ran: the completion
                // still fires, and the page is back at full screen by then.
                guard self.isPageCollapsed else { return }
                self.setWithoutAnimation { self.isPageSwappedForSnapshot = true }
            }
        }
    }

    /// The chrome is handed back up front, mirroring the collapse. Waiting for
    /// the page to land leaves the switcher's own navigation bar blurring over
    /// the growing page, and swaps the bars under it at the very end, which
    /// nudges the page's content as it settles.
    func hideTabSwitcher() {
        if !isPageCollapsed {
            endReordering()
            setWithoutAnimation {
                isShowingTabSwitcher = false
                isPageClipActive = false
                isPageZoomingAsSnapshot = false
                snapshotStandInTabID = nil
                overviewDragProgress = nil
                overviewDragTranslation = .zero
                overviewBounceOffset = 0
            }
            return
        }
        freezeCollapseTarget()
        // A drag let go of outside the grid is not reported before iOS 27,
        // so its placeholder would otherwise greet the next visit.
        endReordering()
        setWithoutAnimation {
            isShowingTabSwitcher = false
            // Here rather than with the growth: flipped in the same pass as
            // it, the stand-in is swept into the zoom's animation. A tab
            // opened from the switcher has no snapshot, and grows live.
            snapshotStandInTabID = snapshots[selectedTabID] != nil ? selectedTabID : nil
            isPageZoomingAsSnapshot = snapshotStandInTabID != nil
        }
        // A tick later: the page re-lays itself out around its own bars the
        // moment the chrome comes back, and doing that in the same pass as
        // the swap drops its content by a bar's height in the first frame of
        // the growth. Behind the snapshot it costs nothing.
        Task { @MainActor in
            self.setWithoutAnimation { self.isPageSwappedForSnapshot = false }
            withAnimation(self.configuration.switcherAnimation, completionCriteria: .logicallyComplete) {
                self.isPageCollapsed = false
            } completion: {
                guard !self.isPageCollapsed, !self.isShowingTabSwitcher else { return }
                self.setWithoutAnimation {
                    self.isPageClipActive = false
                    self.isPageZoomingAsSnapshot = false
                    self.snapshotStandInTabID = nil
                }
            }
        }
    }

    /// True while a vertical omnibox drag is interactively pulling the page
    /// down into the tab overview.
    var isInteractivelyOpeningOverview: Bool {
        overviewDragProgress != nil
    }

    func setCardFrame(_ frame: CGRect, for tabID: UUID) {
        guard cardFrames[tabID] != frame else { return }
        cardFrames[tabID] = frame
    }
}

extension TabNavigationStore {

    private static var overviewDragDistance: CGFloat { 300 }
    private static var overviewCommitThreshold: CGFloat { 0.25 }

    func updateOverviewDrag(translation: CGSize, edge: TabOmniboxEdge) {
        let towardOverview = edge == .bottom ? -translation.height : translation.height
        if towardOverview > 0 || overviewDragProgress != nil {
            if overviewDragProgress == nil {
                beginOverviewDrag(edge: edge)
            }
            overviewBounceOffset = 0
            overviewDragEdge = edge
            overviewDragTranslation = translation
            overviewDragProgress = min(max(towardOverview / Self.overviewDragDistance, 0), 1)
        } else {
            overviewBounceOffset = Self.rubberBanded(translation.height, reach: 20)
        }
    }

    /// Convenience for 1D vertical callers and tests.
    func updateOverviewDrag(translation: CGFloat, edge: TabOmniboxEdge) {
        updateOverviewDrag(translation: CGSize(width: 0, height: translation), edge: edge)
    }

    func endOverviewDrag(velocity: CGFloat, edge: TabOmniboxEdge) {
        guard let current = overviewDragProgress else {
            guard overviewBounceOffset != 0 else { return }
            withAnimation(.interpolatingSpring(duration: 0.35, bounce: 0)) {
                overviewBounceOffset = 0
            }
            return
        }
        let velocityTowardOverview = edge == .bottom ? -velocity : velocity
        let projected = current + (velocityTowardOverview * 0.2) / Self.overviewDragDistance
        if projected > Self.overviewCommitThreshold {
            let remaining = max(1 - current, 0.05) * Self.overviewDragDistance
            let relativeVelocity = min(max(velocityTowardOverview / remaining, -10), 10)
            setWithoutAnimation {
                isShowingTabSwitcher = true
            }
            withAnimation(
                .interpolatingSpring(duration: 0.38, bounce: 0, initialVelocity: relativeVelocity),
                completionCriteria: .removed
            ) {
                overviewDragProgress = nil
                overviewDragTranslation = .zero
                isPageCollapsed = true
            } completion: {
                guard self.isPageCollapsed else { return }
                self.setWithoutAnimation { self.isPageSwappedForSnapshot = true }
            }
        } else {
            cancelOverviewDrag(velocityTowardOverview: velocityTowardOverview)
        }
    }

    func cancelOverviewDrag(velocityTowardOverview: CGFloat = 0) {
        if overviewBounceOffset != 0 {
            withAnimation(.interpolatingSpring(duration: 0.35, bounce: 0)) {
                overviewBounceOffset = 0
            }
        }
        guard let current = overviewDragProgress else { return }
        let distance = max(current, 0.05) * Self.overviewDragDistance
        let relativeVelocity = min(max(-velocityTowardOverview / distance, -10), 10)
        withAnimation(
            .interpolatingSpring(duration: 0.36, bounce: 0, initialVelocity: relativeVelocity),
            completionCriteria: .logicallyComplete
        ) {
            overviewDragProgress = nil
            overviewDragTranslation = .zero
        } completion: {
            guard self.overviewDragProgress == nil, !self.isPageCollapsed, !self.isShowingTabSwitcher else { return }
            self.setWithoutAnimation {
                self.isPageClipActive = false
                self.isPageZoomingAsSnapshot = false
                self.snapshotStandInTabID = nil
            }
        }
    }

    private func beginOverviewDrag(edge: TabOmniboxEdge) {
        if !isPageClipActive {
            captureSelectedTabSnapshot()
        }
        freezeCollapseTarget()
        setWithoutAnimation {
            isPageClipActive = true
            snapshotStandInTabID = snapshots[selectedTabID] != nil ? selectedTabID : nil
            isPageZoomingAsSnapshot = snapshotStandInTabID != nil
            overviewDragEdge = edge
            overviewDragTranslation = .zero
            overviewDragProgress = 0
        }
    }

    /// Outside the transition: changes flushed in the same cycle are otherwise
    /// swept into it.
    private func setWithoutAnimation(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }

    private func freezeCollapseTarget() {
        // Cleared, not left alone: a tab opened from the switcher has no frame
        // yet, and a stale one zooms out of the previously selected tab.
        collapseTarget = cardFrames[selectedTabID]
    }
}
