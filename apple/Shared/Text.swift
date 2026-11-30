// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import CryptoKit
import Foundation

extension String
{
    var md5: String
    {
        return Insecure.MD5.hash(data: Data(utf8)).map { String(format: "%02X", $0) }.joined()
    }

    var trimmed: String
    {
        return trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isBlank: Bool
    {
        return trimmed.isEmpty
    }

    var wholeNumber: UInt32?
    {
        let text = trimmed

        return UInt32(text.hasPrefix("+") ? String(text.dropFirst()) : text)
    }
}

struct Pattern
{
    private let regex: NSRegularExpression

    init(_ pattern: String, ignoreCase: Bool = false)
    {
        regex = try! NSRegularExpression(pattern: pattern, options: ignoreCase ? [.caseInsensitive] : [])
    }

    func isMatch(_ text: String) -> Bool
    {
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    func groups(in text: String) -> [[String]]
    {
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map
        { match in
            (0 ..< match.numberOfRanges).map
            { index in
                Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
            }
        }
    }

    func replacing(in text: String, with template: String) -> String
    {
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }
}
