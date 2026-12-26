#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

public enum DisplayMetrics {
    /// Whether tabs get the strip and top bar rather than the iPhone zoom UI.
    static var usesWideTabs: Bool {
        #if targetEnvironment(macCatalyst) || os(macOS)
        true
        #else
        UIDevice.current.userInterfaceIdiom == .pad
        #endif
    }

#if canImport(UIKit)

    /// The key window's safe area, which is the region a tab snapshot covers.
    public static var safeAreaInsets: UIEdgeInsets {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.safeAreaInsets }
            .first ?? .zero
    }

    /// The window's full height, which the keyboard does not shrink. A page's
    /// clip rect has to stay the size of the display, or its bottom corners
    /// round inside the shrunken layout while the keyboard is up.
    public static var windowHeight: CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.bounds.height }
            .max() ?? 0
    }

    /// Approximate display corner radius. UIKit only exposes this privately, so
    /// it is inferred for iPhone from the top inset: models with a notch or
    /// Dynamic Island have rounded displays. The iPad page fills a rectangular
    /// window even when its top safe area is tall.
    public static var displayCornerRadius: CGFloat {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return 0 }
        let topInset = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.safeAreaInsets.top }
            .max() ?? 0
        return topInset > 20 ? 55 : 0
    }
#else
    /// A Mac window's content has no safe area to leave out of a snapshot.
    public static var safeAreaInsets: NSEdgeInsets { NSEdgeInsetsZero }

    public static var windowHeight: CGFloat {
        NSApp.keyWindow?.contentView?.bounds.height ?? 0
    }

    public static var displayCornerRadius: CGFloat { 0 }
#endif
}
