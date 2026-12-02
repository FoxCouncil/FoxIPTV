// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import FoxIPTVEngine
import XCTest
@testable import FoxIPTV

final class EngineTests: XCTestCase
{
    private static let clipFrames = 100

    private static let longestWaitSeconds: TimeInterval = 30

    func testEnginePlaysALocalClipToTheEnd() throws
    {
        let media = try XCTUnwrap(Bundle(for: EngineTests.self).url(forResource: "Media", withExtension: nil))
        let server = try ClipServer(folder: media)

        XCTAssertTrue(Engine.isReady)

        let witness = Witness()
        var callbacks = FoxIPTVCallbacks()

        callbacks.context = Unmanaged.passUnretained(witness).toOpaque()

        callbacks.state =
        { context, state, _ in
            if let context
            {
                Unmanaged<Witness>.fromOpaque(context).takeUnretainedValue().add(state)
            }
        }

        let player = try XCTUnwrap(foxiptv_player_create(&callbacks))

        foxiptv_player_play(player, "http://127.0.0.1:\(server.port)/low/index.m3u8", 0, 0, 0, "test clip")

        var frames = 0
        var onGpu = 0
        var copied = 0
        let deadline = Date().addingTimeInterval(EngineTests.longestWaitSeconds)

        while Date() < deadline && !witness.saw(FoxIPTVPlayerEnded) && !witness.saw(FoxIPTVPlayerFailed)
        {
            var frame = FoxIPTVFrame()

            while foxiptv_player_take_frame(player, 1.0 / 60, &frame) != 0
            {
                frames += 1

                if frame.pixelBuffer != nil
                {
                    onGpu += 1
                }
                else if copies(player, frame)
                {
                    copied += 1
                }

                foxiptv_frame_free(frame.frame)
            }

            Thread.sleep(forTimeInterval: 0.016)
        }

        let tags = foxiptv_player_tags(player).map { String(cString: $0) } ?? ""

        foxiptv_player_stop(player)
        foxiptv_player_destroy(player)

        print("ENGINE RESULT frames \(frames), on the GPU \(onGpu), copied \(copied), states \(witness.all), tags \(tags.replacingOccurrences(of: "\n", with: " "))")

        XCTAssertTrue(witness.saw(FoxIPTVPlayerPlaying))
        XCTAssertTrue(witness.saw(FoxIPTVPlayerEnded))
        XCTAssertFalse(witness.saw(FoxIPTVPlayerFailed))
        XCTAssertGreaterThanOrEqual(frames, EngineTests.clipFrames * 9 / 10)
        XCTAssertEqual(onGpu + copied, frames)
        XCTAssertTrue(tags.contains("H264"), tags)
    }

    private func copies(_ player: UnsafeMutableRawPointer, _ frame: FoxIPTVFrame) -> Bool
    {
        let width = Int(frame.width)
        let height = Int(frame.height)
        var luma = [UInt8](repeating: 0, count: width * height)
        var chroma = [UInt8](repeating: 0, count: width * ((height + 1) / 2 * 2) / 2 + width)

        return foxiptv_frame_copy_nv12(player, frame.frame, &luma, Int32(width), &chroma, Int32(width)) != 0 && luma.contains { $0 != 0 }
    }
}

private final class Witness
{
    private let lock = NSLock()

    private var states: [Int32] = []

    var all: [Int32]
    {
        return lock.withLock { states }
    }

    func add(_ state: Int32)
    {
        lock.withLock { states.append(state) }
    }

    func saw(_ state: Int) -> Bool
    {
        return lock.withLock { states.contains(Int32(state)) }
    }
}
