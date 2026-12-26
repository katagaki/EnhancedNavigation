import SwiftUI
import UniformTypeIdentifiers

public extension View {
    /// Lets tabs be dragged around one another to reorder them. The others
    /// make way as the drag passes over them, and the dragged tab's own place
    /// shows a placeholder for where it will land.
    func reorderableTab<Root, Identity>(
        id tabID: UUID,
        in store: TabNavigationStore<Root, Identity>,
        animation: Animation = .smooth
    ) -> some View {
        modifier(ReorderableTabModifier(tabID: tabID, store: store, animation: animation))
    }
}

extension View {
    /// Ends a reorder dropped between tabs rather than on one, which would
    /// otherwise leave the placeholder standing.
    func endsTabReordering<Root, Identity>(
        in store: TabNavigationStore<Root, Identity>
    ) -> some View {
        onDrop(of: [.plainText], delegate: TabReorderEndDropDelegate(store: store))
    }
}

enum TabReorderDropTarget: Equatable {
    case tab(UUID)
    case container
}

extension TabNavigationStore {
    func endReordering() {
        draggedTabID = nil
        reorderingTabID = nil
        reorderDropTarget = nil
    }

    func enterReorderDropTarget(_ target: TabReorderDropTarget) {
        guard let draggedTabID, tabs.contains(where: { $0.id == draggedTabID }) else { return }
        reorderDropTarget = target
        reorderingTabID = draggedTabID
        if case .tab(let tabID) = target {
            moveTab(draggedTabID, to: tabID)
        }
    }

    /// Off every target, the tab goes back to being itself: before iOS 27
    /// nothing reports a drag let go of out there. Left alone if the drag is
    /// already on another target, as that may be entered first.
    func exitReorderDropTarget(_ target: TabReorderDropTarget) {
        guard reorderDropTarget == target else { return }
        reorderDropTarget = nil
        reorderingTabID = nil
    }
}

/// A modifier rather than inline in the extension, so only the card that
/// changes redraws when the placeholder moves, not the whole grid.
private struct ReorderableTabModifier<Root: TabRoot, Identity: TabPageIdentity>: ViewModifier {

    let tabID: UUID
    let store: TabNavigationStore<Root, Identity>
    let animation: Animation

    private var isPlaceholder: Bool {
        store.reorderingTabID == tabID
    }

    func body(content: Content) -> some View {
        content
            .opacity(isPlaceholder ? 0 : 1)
            .overlay {
                if isPlaceholder {
                    RoundedRectangle(cornerRadius: TabSwitcherCardMetrics.cornerRadius, style: .continuous)
                        .fill(.fill.tertiary)
                        .transition(.opacity)
                }
            }
            .onDrag {
                store.draggedTabID = tabID
                return NSItemProvider(object: tabID.uuidString as NSString)
            }
            .onDrop(
                of: [.plainText],
                delegate: TabReorderDropDelegate(tabID: tabID, store: store, animation: animation)
            )
            .modifier(TabReorderSessionObserver(tabID: tabID, store: store, animation: animation))
    }
}

private struct TabReorderDropDelegate<Root: TabRoot, Identity: TabPageIdentity>: DropDelegate {

    let tabID: UUID
    let store: TabNavigationStore<Root, Identity>
    let animation: Animation

    /// Only drags that started on a tab: anything else dropped here has no
    /// place in the grid.
    func validateDrop(info: DropInfo) -> Bool {
        store.draggedTabID != nil
    }

    func dropEntered(info: DropInfo) {
        withAnimation(animation) {
            store.enterReorderDropTarget(.tab(tabID))
        }
    }

    func dropExited(info: DropInfo) {
        withAnimation(animation) {
            store.exitReorderDropTarget(.tab(tabID))
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    /// The tab is already where it lands; all that is left is to put it back.
    func performDrop(info: DropInfo) -> Bool {
        withAnimation(animation) {
            store.endReordering()
        }
        return true
    }
}

private struct TabReorderEndDropDelegate<Root: TabRoot, Identity: TabPageIdentity>: DropDelegate {

    let store: TabNavigationStore<Root, Identity>

    func validateDrop(info: DropInfo) -> Bool {
        store.draggedTabID != nil
    }

    func dropEntered(info: DropInfo) {
        withAnimation(.smooth) {
            store.enterReorderDropTarget(.container)
        }
    }

    func dropExited(info: DropInfo) {
        withAnimation(.smooth) {
            store.exitReorderDropTarget(.container)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        withAnimation(.smooth) {
            store.endReordering()
        }
        return true
    }
}

/// A drag let go of outside any drop target is only reported from iOS 27.
private struct TabReorderSessionObserver<Root: TabRoot, Identity: TabPageIdentity>: ViewModifier {

    let tabID: UUID
    let store: TabNavigationStore<Root, Identity>
    let animation: Animation

    func body(content: Content) -> some View {
        if #available(iOS 27, macOS 27, visionOS 27, *) {
            content.onDragSessionUpdated { session in
                // A tab dragged again after a canceled drag skips onDrag.
                if case .initial = session.phase {
                    store.draggedTabID = tabID
                }
                guard case .ended = session.phase else { return }
                withAnimation(animation) {
                    store.endReordering()
                }
            }
        } else {
            content
        }
    }
}
