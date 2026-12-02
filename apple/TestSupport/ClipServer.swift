// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import Foundation
import Network

final class ClipServer
{
    static let programmeTitles = ["one": "Morning News", "two": "Feature Film", "three": "Late Movie"]

    private static let readyWaitSeconds = 5

    private static let programmeSeconds: TimeInterval = 7200

    private let listener: NWListener

    private let folder: URL

    private let queue = DispatchQueue(label: "clip server")

    var port: UInt16
    {
        return listener.port?.rawValue ?? 0
    }

    var address: String
    {
        return "http://127.0.0.1:\(port)"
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
            let type = path.contains(".m3u8") ? "application/vnd.apple.mpegurl" : path.contains(".xml") || path.contains(".m3u") ? "text/plain" : "video/mp2t"
            let head = body == nil ? "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" : "HTTP/1.1 200 OK\r\nContent-Type: \(type)\r\nContent-Length: \(body?.count ?? 0)\r\nConnection: close\r\n\r\n"
            let reply = Data(head.utf8) + (body ?? Data())

            DispatchQueue.global().asyncAfter(deadline: .now() + ClipServer.waitSeconds(path))
            {
                connection.send(content: reply, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }

    private static func waitSeconds(_ path: String) -> Double
    {
        guard let query = path.split(separator: "?").dropFirst().first else
        {
            return 0
        }

        for pair in query.split(separator: "&")
        {
            let parts = pair.split(separator: "=")

            if parts.count == 2 && parts[0] == "wait", let seconds = Double(parts[1])
            {
                return seconds
            }
        }

        return 0
    }

    private func body(_ path: String) -> Data?
    {
        let relative = String(path.split(separator: "?").first ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        if relative == "list.m3u"
        {
            let lines = ["#EXTM3U",
                         "#EXTINF:-1 tvg-id=\"one\" tvg-chno=\"101\" group-title=\"News\",Channel One", "\(address)/low/index.m3u8",
                         "#EXTINF:-1 tvg-id=\"two\" tvg-chno=\"102\" group-title=\"Films\",Channel Two", "\(address)/high/index.m3u8",
                         "#EXTINF:-1 tvg-id=\"three\" tvg-chno=\"103\" group-title=\"Films\",Channel Three", "\(address)/low/index.m3u8", ""]

            return Data(lines.joined(separator: "\n").utf8)
        }

        if relative == "guide.xml"
        {
            let stamp = DateFormatter()

            stamp.locale = Locale(identifier: "en_US_POSIX")
            stamp.timeZone = TimeZone(secondsFromGMT: 0)
            stamp.dateFormat = "yyyyMMddHHmmss '+0000'"

            let start = stamp.string(from: Date().addingTimeInterval(-ClipServer.programmeSeconds / 2))
            let stop = stamp.string(from: Date().addingTimeInterval(ClipServer.programmeSeconds / 2))
            let programmes = ClipServer.programmeTitles.keys.sorted().map { "<programme start=\"\(start)\" stop=\"\(stop)\" channel=\"\($0)\"><title>\(ClipServer.programmeTitles[$0] ?? "")</title></programme>" }

            return Data((["<?xml version=\"1.0\" encoding=\"UTF-8\"?>", "<tv>"] + programmes + ["</tv>", ""]).joined(separator: "\n").utf8)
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
