import XCTest

/// The page zooms down onto its card and back, wherever the container sits
/// in the window and whatever navigation bar the page has.
@MainActor
class TabZoomUITests: HarnessUITestCase {

    /// "top" keeps the pages below the status bar; nil runs them edge to edge.
    var safeArea: String? { nil }

    /// "inline" or "large"; nil hides the navigation bar.
    var navigationTitle: String? { nil }

    override var extraLaunchArguments: [String] {
        var arguments = ["-ZoomProbe", "YES"]
        if let safeArea { arguments += ["-ZoomSafeArea", safeArea] }
        if let navigationTitle { arguments += ["-NavigationTitle", navigationTitle] }
        return arguments
    }

    func testThePageZoomsOntoItsCardAndBack() throws {
        let resting = try XCTUnwrap(pageFrame())
        XCTAssertEqual(resting.frame.minY, safeArea == "top" ? resting.statusBar : 0, accuracy: 1)

        showTabs()
        let card = element("switcher.card")
        XCTAssertTrue(card.waitForExistence(timeout: 5))

        // The snapshot leaves out whatever of the status bar the page ran
        // under, so that much of the zoomed page hangs above the card.
        let scale = card.frame.width / resting.frame.width
        let band = max(resting.statusBar - resting.frame.minY, 0) * scale
        let collapsed = CGRect(
            x: card.frame.minX,
            y: card.frame.minY - band,
            width: card.frame.width,
            height: resting.frame.height * scale
        )
        expectPageFrame(collapsed)

        card.tap()
        expectPageFrame(resting.frame)
    }

    private func pageFrame() -> (frame: CGRect, statusBar: CGFloat)? {
        let readOut = element("zoom.pageFrame")
        guard readOut.waitForExistence(timeout: 5) else { return nil }
        let values = readOut.label.split(separator: " ").compactMap { Double($0) }
        guard values.count == 5 else { return nil }
        return (CGRect(x: values[0], y: values[1], width: values[2], height: values[3]), values[4])
    }

    private func expectPageFrame(_ expected: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(5)
        var last: CGRect?
        while Date() < deadline {
            last = pageFrame()?.frame
            if let last, isClose(last, expected) { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTFail("The page sits at \(String(describing: last)), expected \(expected)", file: file, line: line)
    }

    private func isClose(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) <= 1 && abs(lhs.minY - rhs.minY) <= 1
            && abs(lhs.width - rhs.width) <= 1 && abs(lhs.height - rhs.height) <= 1
    }
}

final class TabZoomInlineTitleUITests: TabZoomUITests {
    override var navigationTitle: String? { "inline" }
}

final class TabZoomLargeTitleUITests: TabZoomUITests {
    override var navigationTitle: String? { "large" }
}

final class TabZoomBelowStatusBarUITests: TabZoomUITests {
    override var safeArea: String? { "top" }
}

final class TabZoomBelowStatusBarInlineTitleUITests: TabZoomUITests {
    override var safeArea: String? { "top" }
    override var navigationTitle: String? { "inline" }
}

final class TabZoomBelowStatusBarLargeTitleUITests: TabZoomUITests {
    override var safeArea: String? { "top" }
    override var navigationTitle: String? { "large" }
}
