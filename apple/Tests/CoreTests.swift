// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import XCTest
@testable import FoxIPTV

final class CoreTests: XCTestCase
{
    func testProvidersKeepTheirIdsAndRegion()
    {
        let providers: [Provider] = [PlutoTv(), SamsungTvPlus(), PlexTv(), RokuTv(), FreeTv(), M3uPlaylist(), IPTVDotOrg()]

        XCTAssertEqual(providers.map { $0.id }, ["pluto", "samsungtvplus", "plex", "roku", "freetv", "m3u", "iptv-org"])

        for provider in providers.prefix(5)
        {
            XCTAssertTrue(provider.fields.contains { $0.key == "Region" && $0.defaultValue == "us" && $0.choices.count == 21 }, provider.id)
        }

        XCTAssertTrue(providers[6].fields.contains { $0.key == "Region" && $0.defaultValue == "all" && $0.choices.count == 21 })
        XCTAssertEqual(providers[5].fields.map { $0.key }, ["Playlist URL", "Guide URL", "Cache Hours"])
        XCTAssertTrue(providers[0] is LiveTuner)
        XCTAssertTrue(providers[3] is LiveTuner)
    }

    func testCuratedListLeavesOutTheseChannels()
    {
        let cases: [(String, Bool)] =
        [
            ("NEWSMAX2", true),
            ("US: Fox News Channel", true),
            ("LiveNOW from FOX", true),
            ("FOX LOCAL Seattle", true),
            ("The First", true),
            ("US: The First TV", true),
            ("Real America’s Voice en Español", true),
            ("The Daily Wire TV", true),
            ("OAN Plus", true),
            ("US: NTD TV English", true),
            ("MrBeast", true),
            ("America's Voice News", true),
            ("US: America's Voice", true),
            ("US: InfoWars", false),
            ("US: 30A Loomered TV", true),
            ("US: 30A Lionel Nation", true),
            ("Blaze Live", true),
            ("UK: GB News", true),
            ("US: CBN News", true),
            ("Dr. Phil's Merit TV", true),
            ("US: Merit Street", true),
            ("Sky News Now (AU)", true),
            ("UK: TalkTV", true),
            ("UK: Blaze", false),
            ("Sky News", false),
            ("CBN Family", false),
            ("VoA TV", false),
            ("The First 48", false),
            ("Firefox Live", false),
            ("BBC News", false),
            ("US: CBS News 24/7", false)
        ]

        for (name, leftOut) in cases
        {
            XCTAssertEqual(ProviderParts.isUnwanted(name), leftOut, name)
        }
    }

    func testListsMatchByAddressOrUniqueId()
    {
        let channels =
        [
            Channel(id: "A", name: "", group: nil, stream: URL(string: "https://one.example/a.m3u8")),
            Channel(id: "B", name: "", group: nil, stream: URL(string: "https://one.example/b.m3u8")),
            Channel(id: "C", name: "", group: nil, stream: URL(string: "https://one.example/c1.m3u8")),
            Channel(id: "C", name: "", group: nil, stream: URL(string: "https://one.example/c2.m3u8"))
        ]

        let unique = TvCore.uniqueIds(channels)
        let list = TvCore.listSet(["https://one.example/a.m3u8", TvCore.channelIdKey + "B", TvCore.channelIdKey + "C"])

        XCTAssertTrue(TvCore.isListed(list, channels[0], unique))
        XCTAssertTrue(TvCore.isListed(list, channels[1], unique))
        XCTAssertFalse(TvCore.isListed(list, channels[2], unique))
        XCTAssertFalse(TvCore.isListed(list, channels[3], unique))
    }

    func testRokuKeepsOnlyChannelsWithoutDrm() throws
    {
        let page = try Json.parse("""
        {
            "categoryMapping": [
                { "type": "Utility", "id": "roku.epg.category-allchannels", "title": "All Channels", "collectionIds": [ "a", "b", "c" ] },
                { "type": "Genre", "id": "roku.epg.cat-livefeed-tv", "title": "TV Shows", "collectionIds": [ "a", "b", "x", "y" ] },
                { "type": "Genre", "id": "roku.epg.cat-crime", "title": "Crime", "collectionIds": [ "a", "z" ] },
                { "type": "Genre", "id": "roku.epg.cat-epg-newly-added", "title": "Newly Added", "collectionIds": [ "a" ] }
            ],
            "collections": [
                { "features": { "station": { "title": "Open", "displayNumber": "116", "meta": { "id": "a", "mediaType": "livefeed" }, "imageMap": { "epgLogo": { "path": "https://example.com/a.png" } }, "viewOptions": [ { "playId": "s-open", "providerId": "rokuavod", "media": { "videos": [ { "videoType": "HLS", "url": "https://example.com/a?format=hls" } ] } } ] } } },
                { "features": { "station": { "title": "Locked", "displayNumber": "100", "meta": { "id": "b", "mediaType": "livefeed" }, "viewOptions": [ { "playId": "s-locked", "providerId": "rokuavod", "media": { "videos": [ { "videoType": "DASH", "url": "https://example.com/b?format=dash", "drmAuthentication": { "drmContentProvider": "roku" } }, { "videoType": "HLS", "url": "https://example.com/b?format=hls", "drmAuthentication": { "drmContentProvider": "roku" } } ] } } ] } } },
                { "features": { "station": { "title": "Playlist", "displayNumber": "6001", "meta": { "id": "c", "mediaType": "playlist" } } } }
            ]
        }
        """)

        let channels = RokuTv().lineup(page)

        XCTAssertEqual(channels.count, 1)

        let channel = try XCTUnwrap(channels.first)

        XCTAssertEqual(channel.index, 116)
        XCTAssertEqual(channel.id, "a")
        XCTAssertEqual(channel.name, "Open")
        XCTAssertEqual(channel.group, "Crime")
        XCTAssertEqual(channel.logo?.absoluteString, "https://example.com/a.png")
        XCTAssertEqual(channel.stream?.absoluteString, "https://therokuchannel.roku.com/watch/a")
    }

    func testShippedListsLoadWithoutGitHub() throws
    {
        let freeTv = FreeTv.lineup(try FreeTv().shippedPlaylist())
        let iptvOrg = try IPTVDotOrg().lineup()
        let iptvOrgUk = try provider(IPTVDotOrg(), region: "gb").lineup()
        let samsungUs = try SamsungTvPlus().lineup()
        let samsungAll = try provider(SamsungTvPlus(), region: "all").lineup()
        let samsungAu = try provider(SamsungTvPlus(), region: "au").lineup()

        XCTAssertGreaterThan(freeTv.count, 1000)
        XCTAssertGreaterThan(iptvOrg.count, 10000)
        XCTAssertTrue((100 ... 2000).contains(iptvOrgUk.count), "\(iptvOrgUk.count) IPTV.org UK channels")
        XCTAssertTrue(iptvOrgUk.allSatisfy { $0.name.hasPrefix("UK: ") })
        XCTAssertTrue((300 ... 1500).contains(samsungUs.count), "\(samsungUs.count) Samsung TV Plus US channels")
        XCTAssertGreaterThanOrEqual(samsungAll.count, samsungUs.count)
        XCTAssertEqual(samsungAll.count, samsungAu.count)
        XCTAssertTrue(samsungAll.contains { $0.group == "United States" })

        for channel in freeTv + iptvOrg + samsungAll
        {
            for host in [channel.stream?.host ?? "", channel.logo?.host ?? ""]
            {
                XCTAssertFalse(host.lowercased().contains("github") || host.lowercased().hasSuffix("jmp2.uk") || host.lowercased().hasSuffix("mjh.nz"), host)
            }
        }
    }

    func testM3UReadsHeaderGuidesAndAttributes()
    {
        let text = "#EXTM3U url-tvg=\"http://a/guide.xml, http://b/guide.xml.gz\"\n" +
            "#EXTINF:-1 tvg-id=\"one.us\" tvg-logo=\"http://a/1.png\" group-title=\"News, Weather\" tvg-chno=\"7\",Channel One\n" +
            "#EXTVLCOPT:http-user-agent=Test Agent\n" +
            "http://a/one.m3u8\n" +
            "#EXTINF:-1,Channel Two\n" +
            "#EXTGRP:Sports\n" +
            "http://a/two.m3u8\n"

        let playlist = M3UParser.parse(text)

        XCTAssertEqual(playlist.guideUrls, ["http://a/guide.xml", "http://b/guide.xml.gz"])
        XCTAssertEqual(playlist.entries.count, 2)

        let one = playlist.entries[0]

        XCTAssertEqual(one.index, 7)
        XCTAssertEqual(one.id, "one.us")
        XCTAssertEqual(one.name, "Channel One")
        XCTAssertEqual(one.group, "News, Weather")
        XCTAssertEqual(one.logo, "http://a/1.png")
        XCTAssertEqual(one.url, "http://a/one.m3u8")

        let two = playlist.entries[1]

        XCTAssertEqual(two.index, 2)
        XCTAssertEqual(two.group, "Sports")
        XCTAssertEqual(two.url, "http://a/two.m3u8")
    }

    func testXmltvReadsProgrammesAndSkipsBrokenTimes() throws
    {
        let text = "<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?><tv>" +
            "<programme start=\"20260925180000 +0000\" stop=\"20260925190000 +0000\" channel=\"one.us\"><title>News</title><desc>Tonight</desc></programme>" +
            "<programme start=\"garbage\" stop=\"20260925190000 +0000\" channel=\"one.us\"><title>Broken</title></programme>" +
            "<programme start=\"202609251900\" stop=\"202609251830\" channel=\"one.us\"><title>Backwards</title></programme>" +
            "</tv>"

        let guide = XmltvParser.parse(text)

        XCTAssertEqual(guide.count, 1)

        let programme = try XCTUnwrap(guide.first)

        XCTAssertEqual(programme.channel, "one.us")
        XCTAssertEqual(programme.title, "News")
        XCTAssertEqual(programme.description, "Tonight")
        XCTAssertEqual(programme.start, Date(timeIntervalSince1970: 1790359200))
        XCTAssertEqual(programme.stop, Date(timeIntervalSince1970: 1790362800))
    }

    func testXmltvTimesKeepTheirOffset()
    {
        XCTAssertEqual(XmltvParser.time("20260925200000 +0200"), Date(timeIntervalSince1970: 1790359200))
        XCTAssertEqual(XmltvParser.time("20260925130000 -05:00"), Date(timeIntervalSince1970: 1790359200))
        XCTAssertEqual(XmltvParser.time("202609251800"), Date(timeIntervalSince1970: 1790359200))
        XCTAssertNil(XmltvParser.time("20261325180000"))
        XCTAssertNil(XmltvParser.time(""))
    }

    func testPlutoTimesReadFastWithAndWithoutFractions()
    {
        let parses = 20000
        let text = "2026-09-25T18:00:00.000Z"

        XCTAssertEqual(PlutoTv.time(text), Date(timeIntervalSince1970: 1790359200))
        XCTAssertEqual(PlutoTv.time("2026-09-25T18:00:00Z"), Date(timeIntervalSince1970: 1790359200))
        XCTAssertNil(PlutoTv.time("not a time"))
        XCTAssertNil(PlutoTv.time(nil))

        let shared = Date()

        for _ in 0 ..< parses
        {
            _ = PlutoTv.time(text)
        }

        let sharedSeconds = Date().timeIntervalSince(shared)
        let fresh = Date()

        for _ in 0 ..< parses
        {
            let formatter = ISO8601DateFormatter()

            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

            _ = formatter.date(from: text)
        }

        let freshSeconds = Date().timeIntervalSince(fresh)

        print("Pluto times: \(parses) reads took \(String(format: "%.3f", sharedSeconds)) s, \(String(format: "%.3f", freshSeconds)) s with a new formatter each time")

        XCTAssertLessThan(sharedSeconds * 3, freshSeconds)
    }

    func testSharedOrMissingIdsStarOneChannelOnly()
    {
        let channels = [made("same", "1"), made("same", "2"), made("", "3"), made("", "4"), made("own", "5")]
        let shared = Favorites.sharedIds(channels)
        var favorites = Set<String>()

        for index in [1, 2, 4]
        {
            Favorites.toggle(&favorites, channels[index], channels, shared)
        }

        XCTAssertEqual(channels.map { Favorites.contains(favorites, $0) }, [false, true, true, false, true])
        XCTAssertTrue(favorites.contains("own"))

        for index in [1, 2, 4]
        {
            Favorites.toggle(&favorites, channels[index], channels, shared)
        }

        XCTAssertTrue(favorites.isEmpty)
    }

    func testOldSharedStarStaysOnTheOthersWhenOneIsRemoved()
    {
        for id in ["same", ""]
        {
            let channels = [made(id, "1"), made(id, "2"), made(id, "3")]
            var favorites: Set<String> = [id]

            XCTAssertEqual(channels.map { Favorites.contains(favorites, $0) }, [true, true, true])

            Favorites.toggle(&favorites, channels[1], channels, Favorites.sharedIds(channels))

            XCTAssertEqual(channels.map { Favorites.contains(favorites, $0) }, [true, false, true])
        }
    }

    func testNextSkipsWhatIsNotAllowedAndWraps()
    {
        let allowed: Set<Int> = [1, 4]

        XCTAssertEqual(Favorites.next(count: 6, from: 1, up: true) { allowed.contains($0) }, 4)
        XCTAssertEqual(Favorites.next(count: 6, from: 4, up: true) { allowed.contains($0) }, 1)
        XCTAssertEqual(Favorites.next(count: 6, from: 2, up: false) { allowed.contains($0) }, 1)
        XCTAssertEqual(Favorites.next(count: 6, from: 0, up: false) { _ in true }, 5)
        XCTAssertNil(Favorites.next(count: 6, from: 0, up: true) { _ in false })
        XCTAssertNil(Favorites.next(count: 0, from: 0, up: true) { _ in true })
    }

    private func made(_ id: String, _ stream: String) -> Channel
    {
        return Channel(id: id, name: "", group: nil, stream: URL(string: "https://one.example/\(stream).m3u8"))
    }

    func testLicenseTextsShipInTheApp()
    {
        XCTAssertEqual(License.all.map { $0.name }, ["FFMPEG-LICENSE.txt", "LICENSE.txt", "THIRD-PARTY-NOTICES.txt"])

        for license in License.all
        {
            XCTAssertFalse(license.paragraphs.isEmpty, license.name)
        }

        XCTAssertTrue(License.all[0].paragraphs.joined().contains("GNU LESSER GENERAL PUBLIC LICENSE"))
    }

    func testMosaicFillsTheScreen()
    {
        let cells = MosaicLayout.arrange([1.5, 0.75, 1.78, 1, 1.33], width: 1920, height: 1080)

        XCTAssertEqual(cells.count, 5)
        XCTAssertEqual(cells.reduce(0) { $0 + Double($1.width * $1.height) }, 1920 * 1080, accuracy: 1)
        XCTAssertTrue(cells.allSatisfy { $0.minX >= -0.001 && $0.maxX <= 1920.001 && $0.minY >= -0.001 && $0.maxY <= 1080.001 })
        XCTAssertTrue(MosaicLayout.arrange([], width: 1920, height: 1080).isEmpty)
    }

    func testHashAndCacheNamesMatchTheDesktopApp()
    {
        XCTAssertEqual("".md5, "D41D8CD98F00B204E9800998ECF8427E")
        XCTAssertEqual("abc".md5, "900150983CD24FB0D6963F7D28E17F72")
        XCTAssertEqual(Web.safeFilename("list-AB/12"), "list-AB_12")
    }

    private func provider<Kind: Provider>(_ provider: Kind, region: String) -> Kind
    {
        provider.data = ["Region": region]

        return provider
    }
}
