// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import XCTest

#if os(iOS)
final class ControlTests: XCTestCase
{
    private static let launchWaitSeconds: TimeInterval = 20

    private static let stepWaitSeconds: TimeInterval = 5

    private static let stageTapAbove: CGFloat = 120

    private var server: ClipServer!

    override func setUpWithError() throws
    {
        continueAfterFailure = false

        let media = try XCTUnwrap(Bundle(for: ControlTests.self).url(forResource: "Media", withExtension: nil))

        server = try ClipServer(folder: media)

        if UIDevice.current.userInterfaceIdiom == .pad
        {
            XCUIDevice.shared.orientation = .landscapeLeft
        }
    }

    override func tearDown()
    {
        server = nil
    }

    func testStarsAndFavoriteModeTuneOnlyFavorites() throws
    {
        let app = launch(guideWait: 0)

        star(app, 101)
        star(app, 103)

        pickFilter(app, "Favorite Channels")

        XCTAssertTrue(app.staticTexts["2 stations"].waitForExistence(timeout: ControlTests.stepWaitSeconds))
        XCTAssertTrue(app.buttons["channel-101"].exists)
        XCTAssertTrue(app.buttons["channel-103"].exists)
        XCTAssertFalse(app.buttons["channel-102"].exists)

        shot(app, "favorite-mode")

        expectPlaying(app, 101)

        press(app, "Channel Up")
        expectPlaying(app, 103)

        press(app, "Channel Up")
        expectPlaying(app, 101)

        press(app, "Channel Down")
        expectPlaying(app, 103)

        pickFilter(app, "Films")

        XCTAssertTrue(app.staticTexts["2 stations"].waitForExistence(timeout: ControlTests.stepWaitSeconds))

        press(app, "Channel Down")
        expectPlaying(app, 102)

        app.terminate()
    }

    func testCategoryFilterShowsOnlyThatCategory() throws
    {
        let app = launch(guideWait: 0)

        XCTAssertTrue(app.staticTexts["4 stations"].waitForExistence(timeout: ControlTests.stepWaitSeconds))

        pickFilter(app, "Films")

        XCTAssertTrue(app.staticTexts["2 stations"].waitForExistence(timeout: ControlTests.stepWaitSeconds))
        XCTAssertTrue(app.buttons["channel-102"].exists)
        XCTAssertTrue(app.buttons["channel-103"].exists)
        XCTAssertFalse(app.buttons["channel-101"].exists)

        shot(app, "category-films")

        pickFilter(app, "News")

        XCTAssertTrue(app.staticTexts["1 station"].waitForExistence(timeout: ControlTests.stepWaitSeconds))
        XCTAssertTrue(app.buttons["channel-101"].exists)
        XCTAssertFalse(app.buttons["channel-102"].exists)

        pickFilter(app, "All Channels")

        XCTAssertTrue(app.staticTexts["4 stations"].waitForExistence(timeout: ControlTests.stepWaitSeconds))

        app.terminate()
    }

    func testPlaceholdersShowUntilChannelsAndGuideArrive() throws
    {
        let app = launch(guideWait: 8, listWait: 3, waitForChannels: false)

        XCTAssertTrue(app.otherElements["channel-placeholder"].firstMatch.waitForExistence(timeout: ControlTests.launchWaitSeconds))
        XCTAssertTrue(app.progressIndicators["load-bar"].exists)

        shot(app, "loading-channels")

        let one = app.buttons["channel-101"]

        XCTAssertTrue(one.waitForExistence(timeout: ControlTests.launchWaitSeconds))
        XCTAssertFalse(app.otherElements["channel-placeholder"].exists)
        XCTAssertTrue(app.progressIndicators["load-bar"].exists)
        XCTAssertFalse(one.label.contains(ClipServer.programmeTitles["one"] ?? "-"))

        expectPlaying(app, 101)

        shot(app, "loading-guide")

        XCTAssertTrue(wait(ControlTests.launchWaitSeconds) { one.label.contains(ClipServer.programmeTitles["one"] ?? "-") })
        XCTAssertTrue(wait(ControlTests.stepWaitSeconds) { !app.progressIndicators["load-bar"].exists })

        shot(app, "guide-loaded")

        app.terminate()
    }

    private func launch(guideWait: Int, listWait: Int = 0, waitForChannels: Bool = true) -> XCUIApplication
    {
        let app = XCUIApplication()
        let fields = "{ \"Playlist URL\" = \"\(server.address)/list.m3u?wait=\(listWait)\"; \"Guide URL\" = \"\(server.address)/guide.xml?wait=\(guideWait)\"; \"Cache Hours\" = \"0\"; }"

        app.launchArguments = ["-Provider", "m3u", "-fields-m3u", fields, "-Channel", "1", "-FavoritesOnly", "NO", "-fcdata-m3u", "()", "-drmdata-m3u", "()"]
        app.launchEnvironment = ["SDL_AUDIO_DRIVER": "dummy"]
        app.launch()

        if waitForChannels
        {
            XCTAssertTrue(app.buttons["channel-101"].waitForExistence(timeout: ControlTests.launchWaitSeconds))
        }

        return app
    }

    private func star(_ app: XCUIApplication, _ number: Int)
    {
        let row = app.buttons["channel-\(number)"]

        XCTAssertTrue(row.waitForExistence(timeout: ControlTests.stepWaitSeconds))

        row.swipeRight()

        let toggle = app.buttons["favorite-toggle"]

        XCTAssertTrue(toggle.waitForExistence(timeout: ControlTests.stepWaitSeconds))

        toggle.tap()

        XCTAssertTrue(wait(ControlTests.stepWaitSeconds) { !toggle.exists })
    }

    private func pickFilter(_ app: XCUIApplication, _ name: String)
    {
        let filter = app.buttons["channel-filter"]

        XCTAssertTrue(filter.waitForExistence(timeout: ControlTests.stepWaitSeconds))

        filter.tap()

        let choice = app.buttons[name]

        XCTAssertTrue(choice.waitForExistence(timeout: ControlTests.stepWaitSeconds), "\(name) is not in the filter menu")

        choice.tap()
    }

    private func press(_ app: XCUIApplication, _ name: String)
    {
        let control = app.buttons[name]

        tapStage(app)

        if !wait(ControlTests.stepWaitSeconds, { control.isHittable })
        {
            XCTFail("\(name) did not show\n\(app.debugDescription)")

            return
        }

        control.tap()
    }

    private func tapStage(_ app: XCUIApplication)
    {
        let window = app.frame
        let list = app.collectionViews.firstMatch

        if list.frame.width < window.width / 2
        {
            list.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: (window.width - list.frame.width) / 2, dy: 0)).tap()
        }
        else
        {
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: -ControlTests.stageTapAbove)).tap()
        }
    }

    private func expectPlaying(_ app: XCUIApplication, _ number: Int)
    {
        let row = app.buttons["channel-\(number)"]

        XCTAssertTrue(wait(ControlTests.stepWaitSeconds) { row.exists && row.isSelected }, "Channel \(number) is not the one playing")
    }

    private func wait(_ seconds: TimeInterval, _ done: () -> Bool) -> Bool
    {
        let deadline = Date().addingTimeInterval(seconds)

        while !done()
        {
            if Date() > deadline
            {
                return false
            }

            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }

        return true
    }

    private func shot(_ app: XCUIApplication, _ name: String)
    {
        let attachment = XCTAttachment(screenshot: app.screenshot())

        attachment.name = "\(UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")-\(name)"
        attachment.lifetime = .keepAlways

        add(attachment)
    }
}
#endif
