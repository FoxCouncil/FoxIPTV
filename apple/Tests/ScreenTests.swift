// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import XCTest
@testable import FoxIPTV

@MainActor
final class ScreenTests: XCTestCase
{
    private static let settleNanoseconds: UInt64 = 1_500_000_000

    private static let pollNanoseconds: UInt64 = 50_000_000

    private static let longestWaitSeconds: TimeInterval = 10

    private static let guideWaitSeconds = 6

    #if os(tvOS)
    private static let platform = "appletv"
    #else
    private static let platform = "iphone"
    #endif

    func testScreensDrawWithALocalPlaylist() async throws
    {
        let media = try XCTUnwrap(Bundle(for: ScreenTests.self).url(forResource: "Media", withExtension: nil))
        let server = try ClipServer(folder: media)
        let shots = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("shots")
        let core = TvCore.shared

        try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)

        if core.state != .none
        {
            PlayerModel.shared.switchProvider()
        }

        try await save("provider", shots)

        XCTAssertTrue(core.selectService("m3u"))

        core.currentService.data = ["Playlist URL": "http://127.0.0.1:\(server.port)/list.m3u", "Cache Hours": "0"]

        await core.start()

        XCTAssertEqual(core.state, .running)
        XCTAssertEqual(core.channels.map { $0.index }, [0, 101, 102, 103])
        XCTAssertEqual(core.channels.first?.name, "My Media")

        core.setChannel(1)

        PlayerModel.shared.showOsd()

        try await save("player", shots)

        XCTAssertEqual(core.currentChannel?.name, "Channel One")
        XCTAssertEqual(PlayerModel.shared.playerState, "Playing")

        AppRouter.shared.guideShown = true

        try await save("guide", shots)

        AppRouter.shared.guideShown = false
        AppRouter.shared.settingsShown = true

        try await save("settings", shots)

        AppRouter.shared.settingsShown = false

        try await Task.sleep(nanoseconds: ScreenTests.settleNanoseconds)

        PlayerModel.shared.switchProvider()

        XCTAssertEqual(core.state, .none)
    }

    func testFavoriteModeTunesFavoritesOnlyAndIsRemembered() async throws
    {
        let media = try XCTUnwrap(Bundle(for: ScreenTests.self).url(forResource: "Media", withExtension: nil))
        let server = try ClipServer(folder: media)
        let shots = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("shots")
        let core = TvCore.shared

        try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)

        if core.state != .none
        {
            PlayerModel.shared.switchProvider()
        }

        Storage.setList("fcdata-m3u", [])

        core.setFavoriteMode(false)

        XCTAssertTrue(core.selectService("m3u"))

        core.currentService.data = ["Playlist URL": "http://127.0.0.1:\(server.port)/list.m3u", "Cache Hours": "0"]

        await core.start()

        core.toggleFavorite(core.channels[1])
        core.toggleFavorite(core.channels[3])
        core.setFavoriteMode(true)
        core.setChannel(1)

        AppRouter.shared.guideShown = true

        try await save("favorites", shots)

        AppRouter.shared.guideShown = false

        XCTAssertTrue(core.favoriteMode)

        core.changeChannel(up: true)

        XCTAssertEqual(core.currentChannel?.index, 103)

        core.changeChannel(up: true)

        XCTAssertEqual(core.currentChannel?.index, 101)

        core.changeChannel(up: false)

        XCTAssertEqual(core.currentChannel?.index, 103)

        PlayerModel.shared.switchProvider()

        await core.start()

        XCTAssertTrue(core.favoriteMode)
        XCTAssertTrue(Storage.favoritesOnly)
        XCTAssertEqual(core.channels.filter { core.isFavorite($0) }.map { $0.index }, [101, 103])

        core.toggleFavorite(core.channels[1])

        XCTAssertTrue(core.favoriteMode)

        core.toggleFavorite(core.channels[3])

        XCTAssertFalse(core.favoritesOnly)

        core.changeChannel(up: true)

        XCTAssertNotNil(core.currentChannel)

        PlayerModel.shared.switchProvider()

        XCTAssertEqual(core.state, .none)
    }

    func testVideoPlaysWhileTheGuideLoads() async throws
    {
        let media = try XCTUnwrap(Bundle(for: ScreenTests.self).url(forResource: "Media", withExtension: nil))
        let server = try ClipServer(folder: media)
        let shots = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("shots")
        let core = TvCore.shared

        try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)

        if core.state != .none
        {
            PlayerModel.shared.switchProvider()
        }

        Storage.channel = 1

        XCTAssertTrue(core.selectService("m3u"))

        core.currentService.data = ["Playlist URL": "\(server.address)/list.m3u", "Guide URL": "\(server.address)/guide.xml?wait=\(ScreenTests.guideWaitSeconds)", "Cache Hours": "0"]

        let started = Task { await core.start() }

        try await waitFor { core.state == .running }

        XCTAssertFalse(core.guideReady)
        XCTAssertEqual(core.currentChannel?.name, "Channel One")
        XCTAssertNil(core.currentProgramme)

        try await waitFor { PlayerModel.shared.playerState == "Playing" }

        XCTAssertFalse(core.guideReady)

        AppRouter.shared.guideShown = true

        try await save("guide-loading", shots)

        AppRouter.shared.guideShown = false

        await started.value

        XCTAssertTrue(core.guideReady)
        XCTAssertEqual(core.currentProgramme?.title, ClipServer.programmeTitles["one"])
        XCTAssertEqual(core.onNow(core.channels[2])?.title, ClipServer.programmeTitles["two"])

        AppRouter.shared.guideShown = true

        try await save("guide-loaded", shots)

        AppRouter.shared.guideShown = false

        PlayerModel.shared.switchProvider()

        XCTAssertEqual(core.state, .none)
        XCTAssertFalse(core.guideReady)
    }

    private func waitFor(_ done: () -> Bool) async throws
    {
        let deadline = Date().addingTimeInterval(ScreenTests.longestWaitSeconds)

        while !done()
        {
            if Date() > deadline
            {
                throw URLError(.timedOut)
            }

            try await Task.sleep(nanoseconds: ScreenTests.pollNanoseconds)
        }
    }

    private func save(_ name: String, _ folder: URL) async throws
    {
        try await Task.sleep(nanoseconds: ScreenTests.settleNanoseconds)

        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        let window = try XCTUnwrap(windows.first { $0.isKeyWindow } ?? windows.first)

        let image = UIGraphicsImageRenderer(bounds: window.bounds).image
        { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }

        try XCTUnwrap(image.jpegData(compressionQuality: 0.8)).write(to: folder.appendingPathComponent("\(ScreenTests.platform)-\(name).jpg"))
    }
}
