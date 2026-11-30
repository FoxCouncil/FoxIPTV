// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import Foundation

final class Channel
{
    var index: UInt32

    var id: String

    var name: String

    var logo: URL?

    var group: String?

    var stream: URL?

    init(index: UInt32 = 0, id: String, name: String, group: String?, logo: URL? = nil, stream: URL?)
    {
        self.index = index
        self.id = id
        self.name = name
        self.group = group
        self.logo = logo
        self.stream = stream
    }

    var shortName: String
    {
        guard let colon = name.firstIndex(of: ":") else
        {
            return name.trimmed
        }

        return String(name[name.index(after: colon)...]).trimmed
    }
}

struct Programme: Equatable
{
    var channel: String

    var start: Date

    var stop: Date

    var title: String

    var description: String
}
