// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import Foundation

final class RokuTv: Provider, LiveTuner
{
    private static let siteAddress = "https://therokuchannel.roku.com"

    private static let newlyAddedCategory = "roku.epg.cat-epg-newly-added"

    private static let tokenSeconds: TimeInterval = 1800

    private static let guideBlockHours = 6

    private static let guideCacheHours: Double = 6

    private struct Play
    {
        var playId: String

        var providerId: String
    }

    private let token = Renewed<String?>()

    private let playsLock = NSLock()

    private var plays: [String: Play] = [:]

    let id = "roku"

    let title = "Roku"

    let fields = [ProviderParts.regionField()]

    var data: [String: String] = [:]

    var progress = ProviderProgress()

    func process() async throws -> Lineup
    {
        progress.channels(0)

        let channels = lineup(try Json.parse(try await Web.getString(RokuTv.siteAddress + "/api/v4/epg?include=viewOptions")))

        progress.channels(100)

        Log.info("[\(title)] \(channels.count) channels for this connection's region; the Region setting is \(ProviderParts.setting(data, "Region", "us"))")

        let numbered = ProviderParts.numbered(channels)

        progress.lineup(numbered)

        let programmes = await guide(numbered.map { $0.id })

        return (numbered, programmes)
    }

    func lineup(_ page: Json) -> [Channel]
    {
        var groups: [String: (size: Int, title: String?)] = [:]

        for category in page["categoryMapping"].array
        {
            if category["type"].text != "Genre" || category["id"].text == RokuTv.newlyAddedCategory
            {
                continue
            }

            let members = category["collectionIds"].array

            for member in members
            {
                guard let key = member.text else
                {
                    continue
                }

                if let held = groups[key], members.count >= held.size
                {
                    continue
                }

                groups[key] = (members.count, category["title"].text)
            }
        }

        var channels: [Channel] = []
        var found: [String: Play] = [:]

        for collection in page["collections"].array
        {
            let station = collection["features"]["station"]

            guard let key = station["meta"]["id"].text, !key.isEmpty, station["meta"]["mediaType"].text == "livefeed", !ProviderParts.isUnwanted(station["title"].text) else
            {
                continue
            }

            guard let view = station["viewOptions"].array.first(where: { !($0["playId"].text ?? "").isEmpty && $0["media"]["videos"].array.contains(where: RokuTv.isOpenHls) }), let playId = view["playId"].text else
            {
                continue
            }

            let group = groups[key]?.title ?? ""

            channels.append(Channel(index: station["displayNumber"].text?.wholeNumber ?? 0, id: key, name: station["title"].text ?? key, group: group.isBlank ? title : group, logo: Web.absolute(station["imageMap"]["epgLogo"]["path"].text), stream: URL(string: "\(RokuTv.siteAddress)/watch/\(key)")))

            found[key] = Play(playId: playId, providerId: view["providerId"].text ?? "rokuavod")
        }

        playsLock.withLock { plays = found }

        return channels
    }

    func tune(_ channel: Channel) async throws -> URL?
    {
        let play = playsLock.withLock { plays[channel.id] }

        guard !channel.id.isEmpty, let play else
        {
            return nil
        }

        let body = "{\"rokuId\":\(Json.encoded(channel.id)),\"playId\":\(Json.encoded(play.playId)),\"mediaFormat\":\"m3u\",\"drmType\":\"widevine\",\"quality\":\"fhd\",\"bifUrl\":null,\"adPolicyId\":\"\",\"providerId\":\(Json.encoded(play.providerId))}"
        let headers = ["csrf-token": try await currentToken() ?? ""]
        let answer = try Json.parse(try await Web.postString(RokuTv.siteAddress + "/api/v3/playback", body: body, contentType: "application/json", headers: headers))

        return Web.absolute(answer["url"].text)
    }

    private func guide(_ ids: [String]) async -> [Programme]
    {
        var calendar = Calendar(identifier: .gregorian)

        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone

        let now = calendar.dateComponents([.year, .month, .day, .hour], from: Date())
        let block = String(format: "tpl_date=%04d-%02d-%02d&tpl_hour=%d", now.year ?? 0, now.month ?? 0, now.day ?? 0, (now.hour ?? 0) / RokuTv.guideBlockHours * RokuTv.guideBlockHours)
        let addresses = ids.map { "\(RokuTv.siteAddress)/api/v4/epg/\($0)?\(block)&include=title,description,series.title&expand=series" }
        let pages = await ProviderParts.guidePages(addresses, cachePrefix: "roku-", hours: RokuTv.guideCacheHours, headers: nil, progress: progress.guide, title: title)
        var programmes: [Programme] = []

        for (index, page) in pages.enumerated()
        {
            guard let page, let parsed = try? Json.parse(page) else
            {
                continue
            }

            for item in parsed["view"].array
            {
                let content = item["content"]
                let slot = content["otaOptions"][0]

                if let begins = slot["start"].integer, let ends = slot["end"].integer, ends > begins
                {
                    programmes.append(ProviderParts.programme(ids[index], Date(timeIntervalSince1970: TimeInterval(begins)), Date(timeIntervalSince1970: TimeInterval(ends)), content["series"]["title"].text ?? content["title"].text, content["description"].text))
                }
            }
        }

        return programmes
    }

    private func currentToken() async throws -> String?
    {
        return try await token.value
        {
            let csrf = try Json.parse(try await Web.getString(RokuTv.siteAddress + "/api/v1/csrf"))["csrf"].text

            return (csrf, Date().addingTimeInterval(RokuTv.tokenSeconds))
        }
    }

    private static func isOpenHls(_ video: Json) -> Bool
    {
        return video["videoType"].text == "HLS" && !(video["url"].text ?? "").isEmpty && video["drmAuthentication"].isNull
    }
}
