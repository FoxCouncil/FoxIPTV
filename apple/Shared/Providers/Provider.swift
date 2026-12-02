// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import Foundation

enum ProviderFieldKind
{
    case text

    case url

    case choice
}

struct ProviderField
{
    var key: String

    var kind = ProviderFieldKind.text

    var choices: [String] = []

    var defaultValue: String?

    var required = true

    static func text(_ key: String, _ defaultValue: String? = nil, required: Bool = true) -> ProviderField
    {
        return ProviderField(key: key, kind: .text, defaultValue: defaultValue, required: required)
    }

    static func url(_ key: String, _ defaultValue: String? = nil, required: Bool = true) -> ProviderField
    {
        return ProviderField(key: key, kind: .url, defaultValue: defaultValue, required: required)
    }

    static func choice(_ key: String, _ choices: [String], _ defaultValue: String? = nil) -> ProviderField
    {
        return ProviderField(key: key, kind: .choice, choices: choices, defaultValue: defaultValue)
    }
}

struct ProviderProgress
{
    var channels: (Int) -> Void = { _ in }

    var guide: (Int) -> Void = { _ in }

    var lineup: ([Channel]) -> Void = { _ in }
}

typealias Lineup = (channels: [Channel], programmes: [Programme])

protocol Provider: AnyObject
{
    var id: String { get }

    var title: String { get }

    var fields: [ProviderField] { get }

    var data: [String: String] { get set }

    var progress: ProviderProgress { get set }

    func process() async throws -> Lineup
}

protocol LiveTuner
{
    func tune(_ channel: Channel) async throws -> URL?
}

enum ProviderError: LocalizedError
{
    case missingList(String)

    var errorDescription: String?
    {
        switch self
        {
            case .missingList(let name):
                return "Could not find file '\(name)'."
        }
    }
}

enum ProviderParts
{
    static let regions = ["us", "ca", "gb", "au", "nz", "de", "fr", "es", "it", "at", "ch", "dk", "no", "se", "in", "kr", "mx", "br", "ar", "cl", "all"]

    private static let unwantedName = Pattern(#"newsmax|america[’']?s voice|^the first( tv)?$|daily wire|salem news|\bfox\b|\boan\b|one america news|\bntd\b|\bepoch (tv|times)\b|lindell|frank speech|war room|right side broadcasting|\brsbn\b|\bblaze ?tv\b|\bthe blaze\b|\bblaze live\b|loomer|lionel nation|\bgb news\b|\bcbn news\b|merit street|merit tv|sky news australia|sky news (now )?\(au\)|\btalk ?tv\b|turning point|prageru|breitbart|daily caller|\bmr\.? ?beast\b|\bbeast games\b"#, ignoreCase: true)

    private static let countryPrefix = Pattern("^[A-Z]{2}: ")

    private static let guidePagesAtOnce = 12

    static func isUnwanted(_ name: String?) -> Bool
    {
        guard let name, !name.isBlank else
        {
            return false
        }

        return unwantedName.isMatch(countryPrefix.replacing(in: name.trimmed, with: ""))
    }

    static func shippedList(_ name: String) throws -> String
    {
        guard let file = Bundle(for: BundleToken.self).url(forResource: name, withExtension: nil, subdirectory: "Lists") else
        {
            throw ProviderError.missingList(name)
        }

        return String(decoding: try Gzip.inflate(try Data(contentsOf: file)), as: UTF8.self)
    }

    static func cachedList(_ address: String, hours: Double) async throws -> String
    {
        return try await Web.getStringCached(address, cacheKey: "list-" + address.md5, cacheHours: hours)
    }

    static func xmltvGuide(_ address: String?, hours: Double, progress: ((Int) -> Void)?) async throws -> [Programme]
    {
        guard let address, !address.isBlank else
        {
            return []
        }

        return XmltvParser.parse(try await cachedList(address, hours: hours), progress: progress)
    }

    static func guidePages(_ addresses: [String], cachePrefix: String, hours: Double, headers: [String: String]?, progress: ((Int) -> Void)?, title: String) async -> [String?]
    {
        var pages = [String?](repeating: nil, count: addresses.count)
        var done = 0
        var next = 0

        await withTaskGroup(of: (Int, String?).self)
        { group in
            while next < min(guidePagesAtOnce, addresses.count)
            {
                let index = next

                group.addTask { await guidePage(index, addresses[index], cachePrefix, hours, headers, title) }

                next += 1
            }

            for await (index, page) in group
            {
                pages[index] = page
                done += 1

                if done % 25 == 0
                {
                    progress?(done * 100 / addresses.count)
                }

                if next < addresses.count
                {
                    let index = next

                    group.addTask { await guidePage(index, addresses[index], cachePrefix, hours, headers, title) }

                    next += 1
                }
            }
        }

        return pages
    }

    private static func guidePage(_ index: Int, _ address: String, _ cachePrefix: String, _ hours: Double, _ headers: [String: String]?, _ title: String) async -> (Int, String?)
    {
        do
        {
            return (index, try await Web.getStringCached(address, cacheKey: cachePrefix + address.md5, cacheHours: hours, headers: headers))
        }
        catch
        {
            Log.debug("[\(title)] Guide page failed \(address): \(error.localizedDescription)")

            return (index, nil)
        }
    }

    static func regionField(_ defaultRegion: String = "us") -> ProviderField
    {
        return ProviderField.choice("Region", regions, defaultRegion)
    }

    static func setting(_ data: [String: String], _ key: String, _ fallback: String) -> String
    {
        guard let value = data[key], !value.isBlank else
        {
            return fallback
        }

        return value.trimmed
    }

    static func region(_ data: [String: String], offered: [String]?, title: String) -> String
    {
        var region = setting(data, "Region", "us").lowercased()

        if let offered, let last = offered.last, !offered.contains(region)
        {
            Log.info("[\(title)] Region '\(region)' not offered by this source, using '\(last)'")

            region = last
        }

        return region
    }

    static func numbered(_ channels: [Channel]) -> [Channel]
    {
        var used = Set<UInt32>()
        var next: UInt32 = 1

        for channel in channels
        {
            if channel.index == 0 || used.contains(channel.index)
            {
                while used.contains(next)
                {
                    next += 1
                }

                channel.index = next
            }

            used.insert(channel.index)
        }

        return channels.sorted { $0.index < $1.index }
    }

    static func fromPlaylist(_ playlist: M3UFile) -> [Channel]
    {
        var channels: [Channel] = []

        for entry in playlist.entries
        {
            guard let stream = Web.absolute(entry.url) else
            {
                continue
            }

            channels.append(Channel(index: entry.index, id: entry.id, name: entry.name, group: entry.group.isBlank ? "Uncategorized" : entry.group, logo: Web.absolute(entry.logo), stream: stream))
        }

        return numbered(channels)
    }

    static func programme(_ channel: String?, _ start: Date, _ stop: Date, _ title: String?, _ description: String?) -> Programme
    {
        return Programme(channel: channel ?? "", start: start, stop: stop, title: title ?? "", description: description ?? "")
    }
}
