// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import XCTest
@testable import FoxIPTV

@MainActor
final class ScreenTests: XCTestCase
{
    private static let settleNanoseconds: UInt64 = 1_500_000_000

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
