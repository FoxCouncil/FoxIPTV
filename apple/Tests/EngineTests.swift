// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import FoxIPTVEngine
import Network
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

final class ClipServer
{
    private static let readyWaitSeconds = 5

    private let listener: NWListener

    private let folder: URL

    private let queue = DispatchQueue(label: "clip server")

    var port: UInt16
    {
        return listener.port?.rawValue ?? 0
    }

    init(folder: URL) throws
    {
        self.folder = folder

        let parameters = NWParameters.tcp

        parameters.requiredInterfaceType = .loopback

        listener = try NWListener(using: parameters)

        let ready = DispatchSemaphore(value: 0)

        listener.stateUpdateHandler =
        { state in
            if case .ready = state
            {
                ready.signal()
            }
        }

        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
        listener.start(queue: queue)

        if ready.wait(timeout: .now() + .seconds(ClipServer.readyWaitSeconds)) == .timedOut
        {
            throw URLError(.cannotConnectToHost)
        }
    }

    deinit
    {
        listener.cancel()
    }

    private func serve(_ connection: NWConnection)
    {
        connection.start(queue: queue)

        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536)
        { [weak self] data, _, _, _ in
            let request = String(decoding: data ?? Data(), as: UTF8.self)
            let path = request.split(separator: " ").dropFirst().first.map { String($0) } ?? "/"
            let body = self?.body(path)
            let head = body == nil ? "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" : "HTTP/1.1 200 OK\r\nContent-Type: \(path.hasSuffix(".m3u8") ? "application/vnd.apple.mpegurl" : "video/mp2t")\r\nContent-Length: \(body?.count ?? 0)\r\nConnection: close\r\n\r\n"

            connection.send(content: Data(head.utf8) + (body ?? Data()), completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    private func body(_ path: String) -> Data?
    {
        let relative = String(path.split(separator: "?").first ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        if relative == "list.m3u"
        {
            let lines = ["#EXTM3U",
                         "#EXTINF:-1 tvg-id=\"one\" tvg-chno=\"101\" group-title=\"News\",Channel One", "http://127.0.0.1:\(port)/low/index.m3u8",
                         "#EXTINF:-1 tvg-id=\"two\" tvg-chno=\"102\" group-title=\"Films\",Channel Two", "http://127.0.0.1:\(port)/high/index.m3u8",
                         "#EXTINF:-1 tvg-id=\"three\" tvg-chno=\"103\" group-title=\"Films\",Channel Three", "http://127.0.0.1:\(port)/low/index.m3u8", ""]

            return Data(lines.joined(separator: "\n").utf8)
        }

        if relative.hasSuffix("index.m3u8")
        {
            let clip = folder.appendingPathComponent((relative as NSString).deletingLastPathComponent)
            let pieces = ((try? FileManager.default.contentsOfDirectory(atPath: clip.path)) ?? []).filter { $0.hasSuffix(".ts") }.sorted { (Int(($0 as NSString).deletingPathExtension) ?? 0) < (Int(($1 as NSString).deletingPathExtension) ?? 0) }

            if pieces.isEmpty
            {
                return nil
            }

            let lines = ["#EXTM3U", "#EXT-X-VERSION:3", "#EXT-X-TARGETDURATION:1", "#EXT-X-MEDIA-SEQUENCE:0", "#EXT-X-PLAYLIST-TYPE:VOD"] + pieces.flatMap { ["#EXTINF:1.0,", $0] } + ["#EXT-X-ENDLIST", ""]

            return Data(lines.joined(separator: "\n").utf8)
        }

        return try? Data(contentsOf: folder.appendingPathComponent(relative))
    }
}
