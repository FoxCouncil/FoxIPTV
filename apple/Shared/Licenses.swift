// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import Foundation

struct License: Identifiable
{
    let name: String

    let file: String

    var id: String
    {
        return name
    }

    var paragraphs: [String]
    {
        guard let address = Bundle(for: BundleToken.self).url(forResource: file, withExtension: nil), let text = try? String(contentsOf: address, encoding: .utf8) else
        {
            return []
        }

        return text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n").filter { !$0.isBlank }
    }

    static let all =
    [
        License(name: "FFMPEG-LICENSE.txt", file: "FFMPEG-LICENSE.txt"),
        License(name: "LICENSE.txt", file: "LICENSE"),
        License(name: "THIRD-PARTY-NOTICES.txt", file: "THIRD-PARTY-NOTICES.txt")
    ]
}
