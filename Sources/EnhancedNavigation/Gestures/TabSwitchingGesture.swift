import SwiftUI

/// Which edge of the screen the omnibox sits on, determining which vertical
/// swipe opens the tab overview.
public enum TabOmniboxEdge: Sendable {
    /// Bottom bar (iPhone): swipe up opens the tab overview, swipe down bounces.
    case bottom
    /// Top toolbar (iPad / Mac Catalyst): swipe down opens the tab overview, swipe up bounces.
    case top
}

public extension View {
    /// Safari-style omnibox gesture navigation in all directions:
    /// - Swipe left for the next tab, or to open a new tab past the last one.
    /// - Swipe right for the previous tab (rubber-bands at the first tab).
    /// - Swipe up from a bottom omnibox (or down from a top omnibox) to open
    ///   the tab overview interactively; the opposite vertical direction bounces.
    ///
    /// Apply to the omnibox rather than the page, so navigation and scrolling
    /// gestures keep their own touch area. Disable while editing an address.
    @ViewBuilder
    func tabSwitchingGesture<Root, Identity>(
        for tabID: UUID,
        in store: TabNavigationStore<Root, Identity>,
        edge: TabOmniboxEdge = .bottom,
        isEnabled: Bool = true
    ) -> some View {
        #if os(visionOS)
        self
        #else
        modifier(TabSwitchingGestureModifier(store: store, tabID: tabID, edge: edge, isEnabled: isEnabled))
        #endif
    }
}

#if !os(visionOS)
/// Reads the store in its own body rather than in whatever builds the bar,
/// which is usually a tab's whole page: the selection a swipe commits would
/// otherwise rebuild it on the frame the pages start to settle.
private struct TabSwitchingGestureModifier<Root: TabRoot, Identity: TabPageIdentity>: ViewModifier {
    let store: TabNavigationStore<Root, Identity>
    let tabID: UUID
    let edge: TabOmniboxEdge
    let isEnabled: Bool

    /// How far a drag along the omnibox can reach, which on a bar crowded
    /// with buttons is well short of the page.
    @State private var omniboxWidth: CGFloat = 0

    func body(content: Content) -> some View {
        let canSwipe = isEnabled && tabID == store.selectedTabID
            && !store.isInteractivelyPopping
            && !store.isShowingTabSwitcher && !store.isPageClipActive
        content
            .contentShape(Rectangle())
            .gesture(TabSwitchingPanGesture(
                isEnabled: canSwipe,
                edge: edge,
                // Rechecked as the pan begins: the tab could have closed, been
                // selected elsewhere, or entered a navigation transition.
                shouldBegin: { [store, tabID, isEnabled] in
                    isEnabled && store.selectedTabID == tabID && store.canBeginTabSwipe
                },
                onHorizontalChange: { [store] in store.updateTabSwipe(translation: $0) },
                onHorizontalEnd: { [store, omniboxWidth] in
                    store.endTabSwipe(velocity: $0, omniboxWidth: omniboxWidth)
                },
                onHorizontalCancel: { [store] in store.cancelTabSwipe() },
                onOverviewChange: { [store, edge] in store.updateOverviewDrag(translation: $0, edge: edge) },
                onOverviewEnd: { [store, edge] in store.endOverviewDrag(velocity: $0, edge: edge) },
                onOverviewCancel: { [store] in store.cancelOverviewDrag() }
            ))
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { width in
                omniboxWidth = width
            }
    }
}
#endif

#if !os(visionOS)
/// Continuous 2D pan gesture on the omnibox:
/// - Tracks horizontal drags for switching tabs (and opening a new tab past the last).
/// - Tracks vertical/diagonal drags continuously in 2D for lifting into the tab overview,
///   including smoothly transitioning from a horizontal drag into an overview lift if the
///   finger pulls toward the overview mid-gesture.
private struct TabSwitchingPanGesture: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let edge: TabOmniboxEdge
    let shouldBegin: () -> Bool
    let onHorizontalChange: (CGFloat) -> Void
    let onHorizontalEnd: (CGFloat) -> Void
    let onHorizontalCancel: () -> Void
    let onOverviewChange: (CGSize) -> Void
    let onOverviewEnd: (CGFloat) -> Void
    let onOverviewCancel: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.name = tabSwitchingPanGestureName
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = context.coordinator
        recognizer.isEnabled = isEnabled
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        // Left alone mid-swipe: the selection or clip state changes as it runs,
        // and disabling a recognizer cancels it.
        guard !context.coordinator.isTracking else { return }
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let coordinator = context.coordinator
        switch recognizer.state {
        case .began:
            coordinator.isTracking = shouldBegin()
            guard coordinator.isTracking else { return }
            let translation = recognizer.translation(in: nil)
            let velocity = recognizer.velocity(in: nil)
            let isVertical = abs(velocity.y) > abs(velocity.x)
                || (velocity == .zero && abs(translation.y) > abs(translation.x))
            coordinator.mode = isVertical ? .overview : .horizontal
            // The pan is recognised some way into the drag. Measured from
            // there, so the pages pick up the finger rather than jumping
            // that far on the first frame. Only the recogniser's own slop is
            // taken off: a fast flick can be recognised far further in, and
            // that distance belongs to the swipe.
            coordinator.slop = CGPoint(
                x: copysign(min(abs(translation.x), 12), translation.x),
                y: copysign(min(abs(translation.y), 12), translation.y)
            )
            if isVertical {
                onOverviewChange(.zero)
            } else {
                onHorizontalChange(0)
            }
        case .changed:
            guard coordinator.isTracking else { return }
            let raw = recognizer.translation(in: nil)
            let dx = raw.x - coordinator.slop.x
            let dy = raw.y - coordinator.slop.y
            let towardOverview = edge == .bottom ? -dy : dy
            if coordinator.mode == .horizontal, towardOverview > 32 {
                // Seamlessly lift out of a horizontal tab swipe into the 2D
                // interactive overview drag when the finger pulls up (or down
                // from a top omnibox).
                onHorizontalCancel()
                coordinator.mode = .overview
            }
            switch coordinator.mode {
            case .horizontal:
                onHorizontalChange(dx)
            case .overview:
                onOverviewChange(CGSize(width: dx, height: dy))
            }
        case .ended:
            guard coordinator.isTracking else { return }
            let mode = coordinator.mode
            coordinator.isTracking = false
            // In the window, like the translation: the omnibox moves with
            // its page, so its own coordinates would slide under the finger.
            let velocity = recognizer.velocity(in: nil)
            switch mode {
            case .horizontal:
                onHorizontalEnd(velocity.x)
            case .overview:
                onOverviewEnd(velocity.y)
            }
        case .cancelled, .failed:
            guard coordinator.isTracking else { return }
            let mode = coordinator.mode
            coordinator.isTracking = false
            switch mode {
            case .horizontal:
                onHorizontalCancel()
            case .overview:
                onOverviewCancel()
            }
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        enum Mode {
            case horizontal, overview
        }

        var isTracking = false
        var mode: Mode = .horizontal
        var slop: CGPoint = .zero

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: nil)
            return velocity.x != 0 || velocity.y != 0
        }
    }
}

/// Shared with the navigation gesture delegate so it can yield only to this
/// omnibox gesture, without changing how page scroll views behave.
let tabSwitchingPanGestureName = "EnhancedNavigation.TabSwitchingPan"
#endif
