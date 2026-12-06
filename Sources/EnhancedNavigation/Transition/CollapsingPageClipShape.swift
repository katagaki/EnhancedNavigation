import SwiftUI

/// Clips a page as it collapses onto a card or floats under an interactive 2D
/// overview drag. A shape rather than a frame: animating a frame re-lays the
/// page out on every tick.
nonisolated struct CollapsingPageClipShape: Shape {

    var rect: CGRect
    var cornerRadius: CGFloat
    var isActive: Bool = true

    var animatableData: AnimatablePair<
        AnimatablePair<CGFloat, CGFloat>,
        AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat>
    > {
        get {
            AnimatablePair(
                AnimatablePair(rect.origin.x, rect.origin.y),
                AnimatablePair(AnimatablePair(rect.size.width, rect.size.height), cornerRadius)
            )
        }
        set {
            rect = CGRect(
                x: newValue.first.first,
                y: newValue.first.second,
                width: max(newValue.second.first.first, 0),
                height: max(newValue.second.first.second, 0)
            )
            cornerRadius = max(newValue.second.second, 0)
        }
    }

    func path(in bounds: CGRect) -> Path {
        // Keep the modifier and page identity stable when the transition ends.
        // An oversized rect leaves safe-area and hosted content uncropped.
        guard isActive else {
            return Path(CGRect(x: -1_000_000, y: -1_000_000, width: 2_000_000, height: 2_000_000))
        }
        return Path(
            roundedRect: rect,
            cornerRadius: cornerRadius,
            style: .continuous
        )
    }
}
