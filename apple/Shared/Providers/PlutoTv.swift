// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import Foundation

final class PlutoTv: Provider, LiveTuner
{
    private static let bootAddress = "https://boot.pluto.tv/v4/start"

    private static let guideAddress = "https://service-channels.clusters.pluto.tv/v2/guide/"

    private static let channelAddress = "https://service-stitcher.clusters.pluto.tv/v2/stitch/hls/channel/"

    private static let renewSeconds = 28800

    private static let guideMinutes = 1440

    private static let guideBatch = 100

    private static let exactTime: ISO8601DateFormatter =
    {
        let formatter = ISO8601DateFormatter()

        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        return formatter
    }()

    private static let wholeTime = ISO8601DateFormatter()

    private struct Session
    {
        var token: String?

        var stitcher: String?

        var parameters: String?
    }

    private let session = Renewed<Session>()

    private let clientId = UUID().uuidString.lowercased()

    let id = "pluto"

    let title = "Pluto TV"

    let fields = [ProviderParts.regionField()]

    var data: [String: String] = [:]

    var progress = ProviderProgress()

    func process() async throws -> Lineup
    {
        progress.channels(0)

        let headers = try await signedHeaders()
        let list = try Json.parse(try await Web.getString(PlutoTv.guideAddress + "channels?channelIds=&offset=0&limit=1000&sort=number%3Aasc", headers: headers))["data"].array
        let categories = try Json.parse(try await Web.getString(PlutoTv.guideAddress + "categories", headers: headers))["data"].array
        var groups: [String: String] = [:]

        for category in categories
        {
            for member in category["channelIDs"].array
            {
                if let key = member.text, groups[key] == nil, let name = category["name"].text
                {
                    groups[key] = name
                }
            }
        }

        var channels: [Channel] = []

        for item in list
        {
            guard let key = item["id"].text, !key.isEmpty, !ProviderParts.isUnwanted(item["name"].text) else
            {
                continue
            }

            let group = groups[key] ?? ""

            channels.append(Channel(index: item["number"].text?.wholeNumber ?? 0, id: key, name: item["name"].text ?? key, group: group.isBlank ? title : group, logo: PlutoTv.logo(item), stream: URL(string: PlutoTv.channelAddress + key + "/master.m3u8")))
        }

        progress.channels(100)

        Log.info("[\(title)] \(channels.count) channels")

        let numbered = ProviderParts.numbered(channels)

        progress.lineup(numbered)

        let programmes = try await guide(numbered.map { $0.id }, headers)

        return (numbered, programmes)
    }

    func tune(_ channel: Channel) async throws -> URL?
    {
        if channel.id.isEmpty
        {
            return nil
        }

        let held = try await currentSession()

        return Web.absolute("\(held.stitcher ?? "")/v2/stitch/hls/channel/\(channel.id)/master.m3u8?\(held.parameters ?? "")&jwt=\(held.token ?? "")&masterJWTPassthrough=true")
    }

    private func guide(_ ids: [String], _ headers: [String: String]) async throws -> [Programme]
    {
        let stamp = DateFormatter()

        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.timeZone = TimeZone(secondsFromGMT: 0)
        stamp.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'.000Z'"

        let halfHour: TimeInterval = 1800
        let start = stamp.string(from: Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / halfHour).rounded(.down) * halfHour))
        var programmes: [Programme] = []

        for first in stride(from: 0, to: ids.count, by: PlutoTv.guideBatch)
        {
            let batch = ids[first ..< min(first + PlutoTv.guideBatch, ids.count)].joined(separator: ",")
            let address = "\(PlutoTv.guideAddress)timelines?start=\(start)&channelIds=\(batch)&duration=\(PlutoTv.guideMinutes)"
            let rows = try Json.parse(try await Web.getString(address, headers: headers))["data"].array

            for row in rows
            {
                for entry in row["timelines"].array
                {
                    if let from = PlutoTv.time(entry["start"].text), let to = PlutoTv.time(entry["stop"].text), to > from
                    {
                        programmes.append(ProviderParts.programme(row["channelId"].text, from, to, entry["title"].text, entry["episode"]["description"].text))
                    }
                }
            }

            progress.guide(min(100, (first + PlutoTv.guideBatch) * 100 / max(1, ids.count)))
        }

        return programmes
    }

    private func signedHeaders() async throws -> [String: String]
    {
        let held = try await currentSession()

        return ["Origin": "https://pluto.tv", "Referer": "https://pluto.tv/", "Authorization": "Bearer " + (held.token ?? "")]
    }

    private func currentSession() async throws -> Session
    {
        let client = clientId
        let name = title
        let wanted = ProviderParts.setting(data, "Region", "us").lowercased()

        return try await session.value
        {
            let query = ["appName=web", "appVersion=9.1.2", "deviceVersion=128.0.0", "deviceModel=web", "deviceMake=chrome", "deviceType=web", "clientID=" + client, "clientModelNumber=1.0.0", "serverSideAds=false", "drmCapabilities=", "blockingMode=", "notificationVersion=1", "appLaunchCount=0", "lastAppLaunchDate="].joined(separator: "&")
            let boot = try Json.parse(try await Web.getString(PlutoTv.bootAddress + "?" + query, headers: ["Origin": "https://pluto.tv", "Referer": "https://pluto.tv/"]))
            let renew = min(Int(boot["refreshInSec"].integer ?? Int64(PlutoTv.renewSeconds)), PlutoTv.renewSeconds)
            let active = boot["session"]["activeRegion"].text?.lowercased() ?? ""

            if !active.isEmpty && wanted != active
            {
                Log.info("[\(name)] Region '\(wanted)' not offered by this source, using '\(active)'")
            }

            Log.info("[\(name)] Session started, region \(active)")

            return (Session(token: boot["sessionToken"].text, stitcher: boot["servers"]["stitcher"].text, parameters: boot["stitcherParams"].text), Date().addingTimeInterval(TimeInterval(renew)))
        }
    }

    static func time(_ text: String?) -> Date?
    {
        guard let text else
        {
            return nil
        }

        return exactTime.date(from: text) ?? wholeTime.date(from: text)
    }

    private static func logo(_ channel: Json) -> URL?
    {
        let images = channel["images"].array
        let chosen = images.first { $0["type"].text == "colorLogoPNG" } ?? images.first

        return Web.absolute(chosen?["url"].text)
    }
}
