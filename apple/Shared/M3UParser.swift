// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import Foundation

struct M3UEntry
{
    var index: UInt32 = 0

    var id = ""

    var name = ""

    var group = "Uncategorized"

    var logo: String?

    var url = ""

    var attributes: [String: String] = [:]
}

struct M3UFile
{
    var guideUrls: [String] = []

    var entries: [M3UEntry] = []
}

enum M3UParser
{
    private static let attribute = Pattern("([A-Za-z0-9_\\-]+)=\"([^\"]*)\"")

    static func parse(_ text: String) -> M3UFile
    {
        var playlist = M3UFile()

        if text.isBlank
        {
            return playlist
        }

        var pending: M3UEntry?
        var position: UInt32 = 0

        for rawLine in text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline)
        {
            let line = String(rawLine).trimmed
            let upper = line.uppercased()

            if line.isEmpty
            {
                continue
            }

            if upper.hasPrefix("#EXTM3U")
            {
                for match in attribute.groups(in: line)
                {
                    let key = match[1].lowercased()

                    if key == "url-tvg" || key == "x-tvg-url"
                    {
                        playlist.guideUrls.append(contentsOf: match[2].split(separator: ",").map { String($0).trimmed }.filter { !$0.isEmpty })
                    }
                }

                continue
            }

            if upper.hasPrefix("#EXTINF")
            {
                var entry = M3UEntry()
                let comma = nameComma(line)
                let head = comma.map { String(line[..<$0]) } ?? line

                entry.name = comma.map { String(line[line.index(after: $0)...]).trimmed } ?? ""

                for match in attribute.groups(in: head)
                {
                    entry.attributes[match[1].lowercased()] = match[2]
                }

                if entry.name.isBlank, let named = entry.attributes["tvg-name"]
                {
                    entry.name = named
                }

                entry.id = entry.attributes["tvg-id"] ?? ""
                entry.logo = entry.attributes["tvg-logo"]
                entry.group = (entry.attributes["group-title"] ?? "").isBlank ? "Uncategorized" : entry.attributes["group-title"] ?? ""
                entry.index = entry.attributes["tvg-chno"]?.wholeNumber ?? 0

                pending = entry

                continue
            }

            if upper.hasPrefix("#EXTGRP:")
            {
                pending?.group = String(line.dropFirst(8)).trimmed

                continue
            }

            if line.hasPrefix("#")
            {
                continue
            }

            var entry = pending ?? M3UEntry(name: line)

            entry.url = line

            position += 1

            if entry.index == 0
            {
                entry.index = position
            }

            playlist.entries.append(entry)

            pending = nil
        }

        return playlist
    }

    private static func nameComma(_ line: String) -> String.Index?
    {
        var inQuotes = false

        for index in line.indices
        {
            if line[index] == "\""
            {
                inQuotes.toggle()
            }
            else if line[index] == "," && !inQuotes
            {
                return index
            }
        }

        return nil
    }
}
