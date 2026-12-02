// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import Foundation

final class PlexTv: Provider
{
    private static let loginAddress = "https://clients.plex.tv/api/v2/users/anonymous"

    private static let epgAddress = "https://epg.provider.plex.tv/"

    private static let guideDays = 2

    private static let guideCacheHours: Double = 6

    private final class Login
    {
        let clientId = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()

        var token: String?
    }

    private let guideLogin = Login()

    private let playLogin = Login()

    let id = "plex"

    let title = "Plex"

    let fields = [ProviderParts.regionField()]

    var data: [String: String] = [:]

    var progress = ProviderProgress()

    func process() async throws -> Lineup
    {
        progress.channels(0)

        let headers = try await PlexTv.signed(guideLogin)
        let playToken = try await PlexTv.token(playLogin)
        let list = try Json.parse(try await Web.getString(PlexTv.epgAddress + "lineups/plex/channels", headers: headers))["MediaContainer"]["Channel"].array
        var channels: [Channel] = []
        var gridKeys: [(id: String, key: String)] = []

        for item in list
        {
            guard let key = item["id"].text, !key.isEmpty, item["hidden"].flag != true, !ProviderParts.isUnwanted(item["title"].text) else
            {
                continue
            }

            channels.append(Channel(id: key, name: item["title"].text ?? key, group: title, logo: Web.absolute(item["thumb"].text), stream: URL(string: "\(PlexTv.epgAddress)library/parts/\(key)/?X-Plex-Token=\(playToken ?? "")")))

            if let gridKey = item["gridKey"].text, !gridKey.isEmpty
            {
                gridKeys.append((key, gridKey))
            }
        }

        progress.channels(100)

        Log.info("[\(title)] \(channels.count) channels for this connection's region; the Region setting is \(ProviderParts.setting(data, "Region", "us"))")

        let numbered = ProviderParts.numbered(channels)

        progress.lineup(numbered)

        let programmes = await guide(gridKeys, headers)

        return (numbered, programmes)
    }

    private func guide(_ gridKeys: [(id: String, key: String)], _ headers: [String: String]) async -> [Programme]
    {
        let stamp = DateFormatter()

        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd"

        var requests: [(id: String, address: String)] = []

        for day in 0 ..< PlexTv.guideDays
        {
            let date = stamp.string(from: Date().addingTimeInterval(TimeInterval(day) * 86400))

            for gridKey in gridKeys
            {
                requests.append((gridKey.id, "\(PlexTv.epgAddress)grid?channelGridKey=\(gridKey.key)&date=\(date)"))
            }
        }

        let pages = await ProviderParts.guidePages(requests.map { $0.address }, cachePrefix: "plex-", hours: PlexTv.guideCacheHours, headers: headers, progress: progress.guide, title: title)
        var programmes: [Programme] = []

        for (index, page) in pages.enumerated()
        {
            guard let page, let parsed = try? Json.parse(page) else
            {
                continue
            }

            for item in parsed["MediaContainer"]["Metadata"].array
            {
                for media in item["Media"].array
                {
                    if let begins = media["beginsAt"].integer, let ends = media["endsAt"].integer, ends > begins
                    {
                        programmes.append(ProviderParts.programme(requests[index].id, Date(timeIntervalSince1970: TimeInterval(begins)), Date(timeIntervalSince1970: TimeInterval(ends)), item["grandparentTitle"].text ?? item["title"].text, item["summary"].text))
                    }
                }
            }
        }

        return programmes
    }

    private static func signed(_ login: Login) async throws -> [String: String]
    {
        var signedHeaders = headers(login)

        signedHeaders["X-Plex-Token"] = try await token(login)

        return signedHeaders
    }

    private static func token(_ login: Login) async throws -> String?
    {
        if login.token == nil
        {
            let answer = try await Web.postString("\(loginAddress)?X-Plex-Product=Plex%20Web&X-Plex-Client-Identifier=\(login.clientId)", body: "", contentType: "application/json", headers: headers(login))

            login.token = try Json.parse(answer)["authToken"].text
        }

        return login.token
    }

    private static func headers(_ login: Login) -> [String: String]
    {
        return ["Accept": "application/json", "X-Plex-Product": "Plex Web", "X-Plex-Version": "4.150.0", "X-Plex-Client-Identifier": login.clientId, "X-Plex-Platform": "Web"]
    }
}
