// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import Foundation

final class SamsungTvPlus: Provider
{
    let id = "samsungtvplus"

    let title = "Samsung TV Plus"

    let fields = [ProviderParts.regionField()]

    var data: [String: String] = [:]

    var progress = ProviderProgress()

    func process() async throws -> Lineup
    {
        progress.channels(0)

        let channels = try lineup()

        progress.channels(100)

        return (channels, [])
    }

    func lineup() throws -> [Channel]
    {
        let rows = try Json.parse(try ProviderParts.shippedList("samsungtvplus.json.gz")).array
        var offered: [String] = []

        for row in rows
        {
            if let code = row[0].text, !code.isEmpty, !offered.contains(code)
            {
                offered.append(code)
            }
        }

        offered.append("all")

        let region = ProviderParts.region(data, offered: offered, title: title)
        var channels: [Channel] = []

        for row in rows
        {
            if region != "all" && row[0].text != region
            {
                continue
            }

            guard let stream = Web.absolute(row[7].text), !ProviderParts.isUnwanted(row[3].text) else
            {
                continue
            }

            let group = (region == "all" ? row[5] : row[4]).text ?? ""

            channels.append(Channel(index: row[2].text?.wholeNumber ?? 0, id: row[1].text ?? "", name: row[3].text ?? stream.host ?? "", group: group.isBlank ? title : group, logo: Web.absolute(row[6].text), stream: stream))
        }

        Log.info("[\(title)] \(channels.count) channels for region \(region); no guide available for this source")

        return ProviderParts.numbered(channels)
    }
}

final class IPTVDotOrg: Provider
{
    let id = "iptv-org"

    let title = "IPTV.org"

    let fields = [ProviderParts.regionField("all")]

    var data: [String: String] = [:]

    var progress = ProviderProgress()

    func process() async throws -> Lineup
    {
        let channels = try lineup()

        progress.guide(100)

        return (channels, [])
    }

    func lineup() throws -> [Channel]
    {
        Log.debug("[\(title)] ProcessChannels() Start...")

        progress.channels(0)

        let rows = try Json.parse(try ProviderParts.shippedList("iptv-org.json.gz")).array
        let region = ProviderParts.setting(data, "Region", "all").uppercased()
        let country = region == "GB" ? "UK" : region

        progress.channels(20)

        var channels: [Channel] = []
        var number: UInt32 = 0
        var processed = 0

        for row in rows
        {
            processed += 1

            if processed % 500 == 0
            {
                progress.channels(20 + Int(Float(processed) / Float(rows.count) * 80))
            }

            if country != "ALL" && row[2].text?.uppercased() != country
            {
                continue
            }

            guard let stream = Web.absolute(row[4].text), !ProviderParts.isUnwanted(row[1].text) else
            {
                continue
            }

            number += 1

            channels.append(Channel(index: number, id: row[0].text ?? "", name: "\(row[2].text ?? ""): \(row[1].text ?? "")", group: row[3].text, stream: stream))
        }

        progress.channels(100)

        Log.debug("[\(title)] ProcessChannels() End: \(channels.count) channel(s) processed")

        return channels
    }
}

final class FreeTv: Provider
{
    private static let cacheHours: Double = 6

    private static let offeredRegions = ["all"]

    let id = "freetv"

    let title = "Free-TV"

    let fields = [ProviderParts.regionField()]

    var data: [String: String] = [:]

    var progress = ProviderProgress()

    func process() async throws -> Lineup
    {
        progress.channels(0)

        let region = ProviderParts.region(data, offered: FreeTv.offeredRegions, title: title)
        let playlist = try shippedPlaylist()
        let channels = FreeTv.lineup(playlist)

        progress.channels(100)

        guard let guideAddress = FreeTv.pickGuide(playlist.guideUrls, region) else
        {
            Log.info("[\(title)] No guide available for this source and region")

            return (channels, [])
        }

        progress.lineup(channels)

        return (channels, try await ProviderParts.xmltvGuide(guideAddress, hours: FreeTv.cacheHours, progress: progress.guide))
    }

    func shippedPlaylist() throws -> M3UFile
    {
        return M3UParser.parse(try ProviderParts.shippedList("freetv.m3u.gz"))
    }

    static func lineup(_ playlist: M3UFile) -> [Channel]
    {
        return ProviderParts.fromPlaylist(playlist).filter { !ProviderParts.isUnwanted($0.name) }
    }

    private static func pickGuide(_ addresses: [String], _ region: String) -> String?
    {
        if addresses.count <= 1
        {
            return addresses.first
        }

        let tag = "_" + region.uppercased()

        return addresses.first { $0.contains(tag + "1.") || $0.contains(tag + ".") }
    }
}

final class M3uPlaylist: Provider
{
    let id = "m3u"

    let title = "M3U Playlist"

    let fields = [ProviderField.url("Playlist URL"), ProviderField.url("Guide URL", required: false), ProviderField.text("Cache Hours", "6", required: false)]

    var data: [String: String] = [:]

    var progress = ProviderProgress()

    func process() async throws -> Lineup
    {
        progress.channels(0)

        let hours = Double(ProviderParts.setting(data, "Cache Hours", "6")) ?? 6
        let address = ProviderParts.setting(data, "Playlist URL", "")
        let playlist = M3UParser.parse(try await ProviderParts.cachedList(address, hours: hours))
        let channels = ProviderParts.fromPlaylist(playlist)

        Log.info("[\(title)] Loaded \(playlist.entries.count) playlist entries")

        progress.channels(100)

        progress.lineup(channels)

        let guide = try await ProviderParts.xmltvGuide(ProviderParts.setting(data, "Guide URL", playlist.guideUrls.first ?? ""), hours: hours, progress: progress.guide)

        return (channels, guide)
    }
}
