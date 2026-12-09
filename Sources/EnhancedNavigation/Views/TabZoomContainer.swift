import SwiftUI

/// A full-screen tab switcher behind the tab stack, with the stack zooming
/// down onto the selected tab's card while the switcher is shown. Cards
/// report where they sit with `tabCardFrame(id:in:)`.
public struct TabZoomContainer<Root: TabRoot, Identity: TabPageIdentity, Switcher: View, Page: View>: View {

    public static var coordinateSpaceName: String { TabZoomCoordinateSpace.name }

    private let store: TabNavigationStore<Root, Identity>
    private let cardCornerRadius: CGFloat
    private let switcher: Switcher
    private let page: (CGFloat) -> Page

    /// `page` is handed the container's width.
    public init(
        store: TabNavigationStore<Root, Identity>,
        cardCornerRadius: CGFloat,
        @ViewBuilder switcher: () -> Switcher,
        @ViewBuilder page: @escaping (CGFloat) -> Page
    ) {
        self.store = store
        self.cardCornerRadius = cardCornerRadius
        self.switcher = switcher()
        self.page = page
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack {
                // Kept opaque rather than hidden: a transparent subtree is not
                // laid out, so the cards never report the frames the page
                // collapses onto.
                switcher
                    .modifier(TabSwitcherInteraction(store: store))

                // The transition's state is read in the modifier alone: read
                // here, every flip of it re-runs `page`, and with it every
                // mounted tab's content, on the frame the zoom starts.
                page(proxy.size.width)
                    .modifier(TabZoomPlacement(
                        store: store,
                        size: proxy.size,
                        origin: proxy.frame(in: .global).origin,
                        cardCornerRadius: cardCornerRadius
                    ))
            }
            .coordinateSpace(name: TabZoomCoordinateSpace.name)
        }
    }
}

private struct TabSwitcherInteraction<Root: TabRoot, Identity: TabPageIdentity>: ViewModifier {

    let store: TabNavigationStore<Root, Identity>

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(store.isShowingTabSwitcher)
            .accessibilityHidden(!store.isShowingTabSwitcher)
    }
}

private struct TabZoomPlacement<Root: TabRoot, Identity: TabPageIdentity>: ViewModifier {

    let store: TabNavigationStore<Root, Identity>
    let size: CGSize
    /// Where the container sits in the window, which is where cards report
    /// their frames: under a safe area it is not the window's origin.
    let origin: CGPoint
    let cardCornerRadius: CGFloat

    /// Where the page's top sits in the window at rest. A page run edge to
    /// edge starts under the status bar, and hands no safe area on to what
    /// is laid over it.
    @State private var restingPageTop: CGFloat = 0

    func body(content: Content) -> some View {
        content
            // Read at rest only: mid-zoom, the frame is the scaled one.
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.frame(in: .global).minY
            } action: { top in
                guard !store.isPageClipActive else { return }
                restingPageTop = top
            }
            // Hidden rather than covered: a covered page is still drawn.
            .opacity(store.isPageZoomingAsSnapshot ? 0 : 1)
            // Inside the zoom, so the snapshot takes exactly the page's place
            // on every frame and the swap back is pixel for pixel.
            .overlay {
                if let tabID = store.snapshotStandInTabID {
                    TabPageSnapshotStandIn(
                        store: store,
                        tabID: tabID,
                        top: statusBarBand
                    )
                    .transition(.opacity)
                }
            }
            .scaleEffect(pageScale, anchor: .topLeading)
            .offset(pageOffset)
            .clipShape(pageClipShape)
            // No cross-fade: the swap happens where page and
            // snapshot are pixel for pixel the same.
            .opacity(store.isPageSwappedForSnapshot ? 0 : 1)
            // Keyed on the unanimated flag: SwiftUI picks which
            // toolbar to show from what is interactive, so the
            // animated one swaps the bar mid-transition.
            .allowsHitTesting(!store.isShowingTabSwitcher)
            .accessibilityHidden(store.isShowingTabSwitcher)
    }

    private var zoomProgress: CGFloat {
        if let drag = store.overviewDragProgress {
            return drag
        }
        return store.isPageCollapsed ? 1 : 0
    }

    private var collapseTarget: CGRect? {
        store.collapseTarget?.offsetBy(dx: -origin.x, dy: -origin.y)
    }

    private var collapsedScale: CGFloat {
        guard let card = collapseTarget, size.width > 0 else { return 0.48 }
        return card.width / size.width
    }

    private var pageScale: CGFloat {
        guard zoomProgress > 0 else { return 1 }
        return 1 + (collapsedScale - 1) * zoomProgress
    }

    /// A live page shrunk off the status bar loses its top safe area, so its
    /// content starts at its origin, as the card's crop does: the card's
    /// origin is the whole offset. The snapshot standing in for it keeps the
    /// status bar band above it, which rides up out of the clip instead, so
    /// the band narrows away over the zoom rather than all at once.
    ///
    /// During an interactive overview drag, the shrinking page follows the
    /// finger continuously in 2D instead of riding a fixed rail to the card.
    private var pageOffset: CGSize {
        if let progress = store.overviewDragProgress {
            let scale = pageScale
            let translation = store.overviewDragTranslation
            let x = size.width * (1 - scale) * 0.5 + translation.width
            let y: CGFloat
            if store.overviewDragEdge == .bottom {
                let vertical = translation.height <= 0
                    ? translation.height * 0.75
                    : TabNavigationStore<Root, Identity>.rubberBanded(translation.height, reach: 20)
                y = size.height * (1 - scale) + vertical
            } else {
                y = translation.height >= 0
                    ? translation.height * 0.75
                    : TabNavigationStore<Root, Identity>.rubberBanded(translation.height, reach: 20)
            }
            let band = store.isPageZoomingAsSnapshot ? statusBarBand * scale * progress : 0
            return CGSize(width: x, height: y - band)
        }
        if store.isPageCollapsed, let card = collapseTarget {
            let band = store.isPageZoomingAsSnapshot ? statusBarBand * pageScale : 0
            return CGSize(width: card.minX, height: card.minY - band)
        }
        return CGSize(width: 0, height: store.overviewBounceOffset)
    }

    /// What of the status bar the page runs under at rest, which its snapshot
    /// leaves out.
    private var statusBarBand: CGFloat {
        max(DisplayMetrics.safeAreaInsets.top - restingPageTop, 0)
    }

    private var pageClipShape: CollapsingPageClipShape {
        let screenHeight = max(size.height, DisplayMetrics.windowHeight)
        let screen = CGRect(origin: .zero, size: CGSize(width: size.width, height: screenHeight))
        let expandedRadius = DisplayMetrics.displayCornerRadius

        if let progress = store.overviewDragProgress {
            let scale = pageScale
            let band = store.isPageZoomingAsSnapshot ? statusBarBand * scale * progress : 0
            let origin = CGPoint(x: pageOffset.width, y: pageOffset.height + band)
            let floatingRect = CGRect(
                origin: origin,
                size: CGSize(width: size.width * scale, height: max(size.height * scale - band, 0))
            )
            let radius = expandedRadius + (cardCornerRadius - expandedRadius) * progress
            return CollapsingPageClipShape(
                rect: floatingRect,
                cornerRadius: radius,
                isActive: store.isPageClipActive
            )
        }

        if store.isPageCollapsed, let card = collapseTarget {
            return CollapsingPageClipShape(
                rect: card,
                cornerRadius: cardCornerRadius,
                isActive: store.isPageClipActive
            )
        }

        return CollapsingPageClipShape(
            rect: screen,
            cornerRadius: expandedRadius,
            isActive: store.isPageClipActive
        )
    }
}

/// A tab's snapshot over the page below the status bar, which is the region
/// it was captured from. The status bar band it leaves out is filled with its
/// own top row, so it carries on the page's background rather than flashing a
/// flat one until the swap.
private struct TabPageSnapshotStandIn<Root: TabRoot, Identity: TabPageIdentity>: View {

    let store: TabNavigationStore<Root, Identity>
    let tabID: UUID
    let top: CGFloat

    var body: some View {
        if let snapshot = store.snapshots[tabID] {
            GeometryReader { proxy in
                VStack(spacing: 0) {
                    edge(of: snapshot, row: .top)
                        .frame(height: top)
                    Image(platformImage: snapshot)
                        .resizable()
                        .frame(
                            width: proxy.size.width,
                            height: proxy.size.width / snapshot.widthToHeightRatio
                        )
                    // Only for a snapshot from before the home indicator band
                    // was captured: the corner rather than the whole row, as
                    // the row runs through the bottom bar's glass.
                    edge(of: snapshot, row: .bottom)
                        .frame(maxHeight: .infinity)
                }
            }
            .background(Color.platformBackground)
            // Faded as one picture: faded piece by piece, its backing fades
            // in a layer of its own and washes the live page out with white.
            .compositingGroup()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private enum Row {
        case top, bottom
    }

    @ViewBuilder
    private func edge(of snapshot: PlatformImage, row: Row) -> some View {
        if let image = snapshot.platformCGImage, let strip = image.cropping(to: CGRect(
            x: 0,
            y: row == .top ? 0 : image.height - 1,
            width: row == .top ? image.width : 1,
            height: 1
        )) {
            Image(decorative: strip, scale: snapshot.scale)
                .resizable()
        }
    }
}

enum TabZoomCoordinateSpace {
    static let name = "EnhancedNavigation.TabZoom"
}

public extension View {
    /// Reports the rect the page collapses onto, before the switcher is ever
    /// shown.
    func tabCardFrame<Root, Identity>(
        id: UUID,
        in store: TabNavigationStore<Root, Identity>
    ) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear
                    // In the window rather than the container's named space,
                    // which does not reach through the switcher's
                    // `NavigationStack`.
                    .onChange(
                        of: proxy.frame(in: .global),
                        initial: true
                    ) { _, frame in
                        store.setCardFrame(frame, for: id)
                    }
            }
        }
    }
}
