# EnhancedNavigation

Safari-style tabs for SwiftUI, each tab with its own `NavigationPath`.

| API | What it does |
| --- | --- |
| `TabNavigationStore<Root, Identity>` | Tabs, selection, live-tab LRU, back history, persistence and restoration, switcher zoom state. |
| `TabRoot` | What a tab is parked on, stored as a string token. |
| `TabPageIdentity` | What a page reports about itself. Its `pathToken` re-pushes the page after a relaunch. |
| `LiveTabStack` | Mounts recently used tabs and hides the rest. |
| `TabZoomContainer`, `TabSwitcher` | A full-screen tab grid the page zooms down onto. |
| `AdaptiveTabContainer` | Keeps the iPhone zoom UI and adds a Safari-style tab strip and card overview on iPad and Mac. |
| `.tabBottomBar { }` | A custom bottom bar laid out like the system `.bottomBar`. |
| `TabCommands` | Safari's tab commands and keyboard shortcuts in the iPad and Mac menu bar. |
| `.tabOmniboxEditing`, `.tabOmniboxPopup` | An editable wide-layout omnibox with a suggestions panel beneath it. |
| `.interactivePopGesture(for:)` | Keeps swipe back working with the navigation bar hidden. |

Also: `.tabCardFrame(id:in:)`, `TabSnapshotView`, `TabSnapshotHeaderBlur`, `TabBottomBarMetrics`, `.reorderableTab(id:in:)`, `PageSlot`, `OverlayPage`, `FrameClock`, `DisplayMetrics`.

## Tabs

```swift
let store = TabNavigationStore<Location, PageIdentity>.restored(
    configuration: TabStoreConfiguration(
        persistenceKeyPrefix: "Browser",
        snapshotDirectoryName: "TabSnapshots"
    )
)

LiveTabStack(store: store) { tab in
    NavigationStack(path: store.pathBinding(for: tab.id)) {
        RootView(root: tab.root)
    }
    .interactivePopGesture(for: store)
}
.task { store.loadPersistedSnapshots() }
```

- Pages report themselves with `store.setPageIdentity(_:for:)`.
- `restorePathIfNeeded(for:rebuilding:)` restores pushed pages, handing back each saved path token for the app to turn into a value.

## Tab switcher

```swift
TabZoomContainer(store: store, cardCornerRadius: TabSwitcherCardMetrics.cornerRadius) {
    TabSwitcher(store: store, placeholderIcon: .systemImage("safari"), rebuildingPath: rebuildPath) { tab in
        Text(tab.pageIdentity?.title ?? "New Tab")
    } topTrailingItem: {
        Button("Profile", systemImage: "person.crop.circle") { isShowingProfile = true }
    }
} page: { _ in
    LiveTabStack(store: store) { tab in ... }
}
```

- `placeholderIcon` is `.systemImage(_:)` or `.asset(_:bundle:)`, shown for tabs with no snapshot yet.
- `topTrailingItem` is optional.

For a shell that adapts between iPhone and iPad, use `AdaptiveTabContainer` in
place of `TabZoomContainer` and provide a short label for each tab:

```swift
AdaptiveTabContainer(store: store, cardCornerRadius: TabSwitcherCardMetrics.cornerRadius) {
    TabSwitcher(store: store, rebuildingPath: rebuildPath) { tab in
        Text(tab.pageIdentity?.title ?? "New Tab")
    }
} page: { _ in
    LiveTabStack(store: store) { tab in ... }
} tabLabel: { tab in
    Text(tab.pageIdentity?.title ?? "New Tab")
}
```

The wide layout shows a tab strip after a second tab opens. Its page zooms into
the selected overview card with the same transition as iPhone. Overview cards
follow the iPad or Catalyst window's aspect ratio as it rotates or resizes.
Mac Catalyst and native macOS use the wide layout. On iPad and Mac, register
each tab's page controls with `.registersTabBarItems(for:in:)` so the top bar
shows them. The bottom bar remains the iPhone presentation.

On native macOS the touch gestures (omnibox swipes, swiping a card closed,
swipe back) are left out, and the overview's top bar is drawn in the window
content rather than its toolbar. Web views and other content drawn out of
process come out blank in a window snapshot; hand those cards in with
`setSnapshot(_:for:)`. To leave the overview out of the wide layout, so the tab
strip is the only way between tabs, apply `.tabOverviewDisabled()`.

To let people type into the wide layout's omnibox, attach
`.tabOmniboxEditing(isEditing:field:)`. Tapping the omnibox, or pressing
Command-L, sets `isEditing`, and your field replaces the tab label. Escape,
switching tabs, or tapping the page sets it back. Add
`.tabOmniboxPopup(isPresented:maxHeight:content:)` for a Safari-style panel
beneath the field while it is editing. Give the panel content that hugs its
height; it scrolls once it reaches `maxHeight` or the keyboard.

```swift
AdaptiveTabContainer(store: store, cardCornerRadius: TabSwitcherCardMetrics.cornerRadius) {
    ...
}
.tabOmniboxEditing(isEditing: $isEditingAddress) {
    TextField("Search or enter address", text: $query)
}
.tabOmniboxPopup(isPresented: !suggestions.isEmpty) {
    SuggestionList(suggestions)
}
```

Both have no effect on iPhone, where the omnibox lives in your own bottom bar.

For Safari's tab commands in the menu bar, with their hardware keyboard
shortcuts, add `TabCommands` to your scene. They act on the focused window's
`AdaptiveTabContainer`. Their titles, such as `New Tab` and `Show Tab %lld`, are
looked up in your app's string catalog:

```swift
WindowGroup { ... }
    .commands { TabCommands() }
```

| Shortcut | Action |
| --- | --- |
| ⌘T | New tab, from the page or the overview |
| ⌘W | Close the selected tab, or the window when it is the last |
| ⌘⇧] | Next tab, wrapping past the last |
| ⌘⇧[ | Previous tab, wrapping past the first |
| ⌘1 to ⌘8 | The tab at that position |
| ⌘9 | The last tab |
| ⌘[ | Back |
| ⌘⇧\ | Show or hide the overview |

While the overview is showing, only ⌘T, ⌘W and ⌘⇧\ respond. To expose the same
moves in your own UI, call `selectAdjacentTab(offset:)` and
`selectTab(atPosition:)` on the store.

## Bottom bar

Attach a bar to each tab's `NavigationStack`. It stays put while pages push and pop, and keeps the soft scroll edge effect.

```swift
NavigationStack(path: store.pathBinding(for: tab.id)) { ... }
    .tabBottomBar(for: tab.id, in: store) { items in
        BackButton()
        HStack {
            PageName()
            items.omniboxAccessory
        }
        .glassEffect(in: .capsule)
        TabsButton()
    }
```

To add Safari-style omnibox gestures, apply `.tabSwitchingGesture(for: tab.id,
in: store, isEnabled: !isEditingAddress)` to your omnibox. Swiping left selects
the next tab, or opens a new tab when past the last one; swiping right selects
the previous tab and rubber-bands at the first. Swiping up from a bottom omnibox
(or down from a top omnibox with `edge: .top`) interactively zooms into the tab
overview, while the opposite vertical direction bounces gently. The iPad and
Catalyst omnibox in `AdaptiveTabContainer` includes this gesture automatically
with `edge: .top`. The modifier has no effect on visionOS.

Pages add their own controls to it:

```swift
ArticleView(article)
    .tabOmniboxAccessory {
        Menu("More", systemImage: "ellipsis") { ... }
    }
    .tabPage(pathToken: .article(article.id))
```

- `.tabOmniboxAccessory` takes a `Button` or `Menu` and shows only its symbol.
- `.tabBottomBarItem(.leading)` / `.tabBottomBarItem(.trailing)` add items beside the omnibox.
- A page's items belong to that page and disappear when it leaves the stack.
- **Mark every page under the bar with `.tabPage(pathToken:)`**, even pages with no items, so their content scrolls clear of the bar.
- For a bar that ignores page items, use `.tabBottomBar { }` without `for:in:`.

## Example app

```sh
cd Examples/EnhancedNavigationDemo
xcodegen generate
```

Launch with `-BarStyle system` to compare against the system bar.

## Testing

Unit tests need UIKit, so run them on a simulator:

```sh
xcodebuild test -scheme EnhancedNavigation -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

`Examples/EnhancedNavigationHarness` has a page for every feature, a live inspector of the store's state, and UI tests covering each feature end to end:

```sh
cd Examples/EnhancedNavigationHarness
xcodegen generate
xcodebuild test -scheme EnhancedNavigationHarness -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

Launch arguments: `-ResetState YES` starts fresh; `-LiveTabLimit <n>` sets how many tabs stay mounted (default 3).
