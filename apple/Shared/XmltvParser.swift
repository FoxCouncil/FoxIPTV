// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import Foundation

enum XmltvParser
{
    private static let declaredEncoding = Pattern("(<\\?xml[^>]*encoding=[\"'])[^\"']*([\"'])")

    private static let prologLength = 200

    private static let programmeTag = Array("<programme".utf8)

    private static let reportEvery = 250

    static func parse(_ text: String, progress: ((Int) -> Void)? = nil) -> [Programme]
    {
        if text.isBlank
        {
            progress?(100)

            return []
        }

        let data = Data(asUtf8(text).utf8)
        let reader = Reader(expected: progress == nil ? 0 : count(programmeTag, in: data), progress: progress)
        let parser = XMLParser(data: data)

        parser.delegate = reader
        parser.parse()

        progress?(100)

        return reader.guide
    }

    static func time(_ value: String?) -> Date?
    {
        guard let value = value?.trimmed, !value.isEmpty else
        {
            return nil
        }

        let parts = value.split(separator: " ", omittingEmptySubsequences: false).map { String($0) }
        let digits = Array(parts[0].utf8)

        guard parts.count <= 2, digits.allSatisfy({ $0 >= 48 && $0 <= 57 }) else
        {
            return nil
        }

        var offsetSeconds = 0

        if parts.count == 2
        {
            guard digits.count == 14 || digits.count == 12, let parsed = offset(parts[1]) else
            {
                return nil
            }

            offsetSeconds = parsed
        }
        else if digits.count != 14 && digits.count != 12 && digits.count != 8
        {
            return nil
        }

        func number(_ from: Int, _ length: Int) -> Int
        {
            return from + length <= digits.count ? digits[from ..< from + length].reduce(0) { $0 * 10 + Int($1) - 48 } : 0
        }

        var calendar = Calendar(identifier: .gregorian)

        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone

        let fields = DateComponents(calendar: calendar, timeZone: calendar.timeZone, year: number(0, 4), month: number(4, 2), day: number(6, 2), hour: number(8, 2), minute: number(10, 2), second: number(12, 2))

        guard fields.isValidDate, let date = fields.date else
        {
            return nil
        }

        return date.addingTimeInterval(TimeInterval(-offsetSeconds))
    }

    private static func offset(_ text: String) -> Int?
    {
        let symbols = Array(text.utf8)

        guard symbols.count == 5 || symbols.count == 6, symbols[0] == 43 || symbols[0] == 45 else
        {
            return nil
        }

        let numerals = symbols.dropFirst().filter { $0 != 58 }

        guard numerals.count == 4, numerals.allSatisfy({ $0 >= 48 && $0 <= 57 }), symbols.count == 5 || symbols[3] == 58 else
        {
            return nil
        }

        let values = numerals.map { Int($0) - 48 }
        let hours = values[0] * 10 + values[1]
        let minutes = values[2] * 10 + values[3]

        guard hours <= 14, minutes <= 59 else
        {
            return nil
        }

        return (hours * 3600 + minutes * 60) * (symbols[0] == 45 ? -1 : 1)
    }

    private static func asUtf8(_ text: String) -> String
    {
        let prolog = String(text.prefix(prologLength))

        return declaredEncoding.replacing(in: prolog, with: "$1UTF-8$2") + text.dropFirst(prolog.count)
    }

    private static func count(_ needle: [UInt8], in data: Data) -> Int
    {
        return data.withUnsafeBytes
        { (bytes: UnsafeRawBufferPointer) -> Int in
            var found = 0
            var matched = 0

            for byte in bytes
            {
                if byte == needle[matched]
                {
                    matched += 1

                    if matched == needle.count
                    {
                        found += 1
                        matched = 0
                    }
                }
                else
                {
                    matched = byte == needle[0] ? 1 : 0
                }
            }

            return found
        }
    }

    private final class Reader: NSObject, XMLParserDelegate
    {
        var guide: [Programme] = []

        private let expected: Int

        private let progress: ((Int) -> Void)?

        private var seen = 0

        private var lastPercent = -1

        private var inProgramme = false

        private var start: String?

        private var stop: String?

        private var channel: String?

        private var title: String?

        private var summary: String?

        private var capturing: String?

        private var captured = ""

        init(expected: Int, progress: ((Int) -> Void)?)
        {
            self.expected = expected
            self.progress = progress
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String])
        {
            if elementName == "programme"
            {
                inProgramme = true
                start = attributes["start"]
                stop = attributes["stop"]
                channel = attributes["channel"]
                title = nil
                summary = nil
                capturing = nil

                return
            }

            guard inProgramme, capturing == nil else
            {
                return
            }

            if elementName == "title" && title == nil || elementName == "desc" && summary == nil
            {
                capturing = elementName
                captured = ""
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String)
        {
            if capturing != nil
            {
                captured += string
            }
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data)
        {
            if capturing != nil
            {
                captured += String(decoding: CDATABlock, as: UTF8.self)
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?)
        {
            if let name = capturing, name == elementName
            {
                if name == "title"
                {
                    title = captured
                }
                else
                {
                    summary = captured
                }

                capturing = nil

                return
            }

            guard elementName == "programme", inProgramme else
            {
                return
            }

            inProgramme = false
            seen += 1

            if let from = XmltvParser.time(start), let to = XmltvParser.time(stop), to > from
            {
                guide.append(Programme(channel: channel ?? "", start: from, stop: to, title: title ?? "", description: summary ?? ""))
            }

            if let progress, expected > 0, seen % XmltvParser.reportEvery == 0
            {
                let percent = min(99, seen * 100 / expected)

                if percent != lastPercent
                {
                    lastPercent = percent
                    progress(percent)
                }
            }
        }
    }
}
