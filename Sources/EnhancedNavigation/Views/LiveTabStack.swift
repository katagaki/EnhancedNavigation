import SwiftUI

/// Keeps the recent tabs mounted so switching back is instant, and hides the
/// ones that are not on screen rather than tearing their stacks down.
public struct LiveTabStack<Root: TabRoot, Identity: TabPageIdentity, Content: View>: View {

    private let store: TabNavigationStore<Root, Identity>
    private let content: (NavigationTab<Root, Identity>) -> Content

    /// `content` should read as little of the store as it can: anything it
    /// reads re-runs it, in every mounted tab.
    public init(
        store: TabNavigationStore<Root, Identity>,
        @ViewBuilder content: @escaping (NavigationTab<Root, Identity>) -> Content
    ) {
        self.store = store
        self.content = content
    }

    public var body: some View {
        // Reads only which tabs are mounted: the selection and the swipe are
        // read per tab below, so neither re-runs `content` for every tab.
        let mountedTabIDs = store.mountedTabIDs
        var pages = store.tabs.filter { mountedTabIDs.contains($0.id) }
        if let prepared = store.preparedTab {
            pages.append(prepared)
        }
        return ZStack {
            ForEach(pages) { tab in
                // A swipe mounts the tab beside the selected one, so the page
                // it uncovers is the real one and stays put once selected.
                content(tab)
                    .modifier(TabSwipePlacement(store: store, tabID: tab.id))
            }
            NewTabSwipePreview(store: store)
        }
        .background(Color.platformBackground.ignoresSafeArea())
        .modifier(NewTabPreloader(store: store))
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            store.tabSwipePageWidth = width
        }
    }
}

private struct NewTabPreloader<Root: TabRoot, Identity: TabPageIdentity>: ViewModifier {
    let store: TabNavigationStore<Root, Identity>

    func body(content: Content) -> some View {
        let shouldPrepare = store.shouldPreloadNewTab
        content.task(id: shouldPrepare) {
            guard shouldPrepare else { return }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, store.shouldPreloadNewTab else { return }
            store.preparedTab = .init()
        }
    }
}

/// Reads the selection and the swipe on its own, so a frame of the swipe, or
/// the selection it commits, moves and reveals the pages without re-running
/// every mounted tab's content.
private struct TabSwipePlacement<Root: TabRoot, Identity: TabPageIdentity>: ViewModifier {

    let store: TabNavigationStore<Root, Identity>
    let tabID: UUID

    func body(content: Content) -> some View {
        let isSelected = tabID == store.selectedTabID
        let isNeighbour = store.tabSwipeNeighbour?.tabID == tabID
        let isPrepared = store.preparedTab?.id == tabID
        content
            .offset(x: offset(isSelected: isSelected, isPrepared: isPrepared))
            .opacity(isSelected || isNeighbour || isPrepared ? 1 : 0)
            .allowsHitTesting(isSelected && !store.isFinishingNewTabSwipe)
            // A zero-opacity tab still publishes its accessibility
            // elements; collapsing the subtree takes them out.
            .accessibilityElement(children: isSelected ? .contain : .ignore)
            .accessibilityHidden(!isSelected)
    }

    private func offset(isSelected: Bool, isPrepared: Bool) -> CGFloat {
        if isPrepared {
            return store.tabSwipePageWidth + (store.isSwipingToNewTab ? store.tabSwipeTranslation : 0)
        }
        // Checked before the translation is read, so the tabs left out of
        // the swipe are not invalidated on every frame of it.
        if isSelected {
            return store.tabSwipeTranslation
        }
        guard let neighbour = store.tabSwipeNeighbour, neighbour.tabID == tabID else { return 0 }
        let width = store.tabSwipePageWidth
        return store.tabSwipeTranslation + (neighbour.isNext ? width : -width)
    }
}

/// Uncovered beside the last tab while swiping left on the omnibox to open a
/// new tab. Reads `tabSwipeTranslation` only while active, so regular tab
/// swipes never invalidate it.
private struct NewTabSwipePreview<Root: TabRoot, Identity: TabPageIdentity>: View {

    let store: TabNavigationStore<Root, Identity>

    var body: some View {
        if store.isSwipingToNewTab && store.preparedTab == nil {
            let width = store.tabSwipePageWidth
            let progress = width > 0 ? min(max(-store.tabSwipeTranslation / (width * 0.3), 0), 1) : 0
            ZStack {
                Color.platformBackground
                    .ignoresSafeArea()
                Image(systemName: "plus")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 64, height: 64)
                    .background(.thinMaterial, in: .circle)
                    .scaleEffect(0.85 + 0.15 * progress)
                    .opacity(0.4 + 0.6 * progress)
            }
            .offset(x: store.tabSwipeTranslation + width)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
