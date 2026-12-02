// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import Foundation

enum Favorites
{
    static func sharedIds(_ channels: [Channel]) -> Set<String>
    {
        var counts: [String: Int] = [:]

        for channel in channels
        {
            counts[channel.id, default: 0] += 1
        }

        return Set(counts.filter { $0.key.isEmpty || $0.value > 1 }.keys)
    }

    static func contains(_ favorites: Set<String>, _ channel: Channel) -> Bool
    {
        if favorites.isEmpty
        {
            return false
        }

        if favorites.contains(channel.id)
        {
            return true
        }

        return channel.stream.map { favorites.contains($0.absoluteString) } ?? false
    }

    static func toggle(_ favorites: inout Set<String>, _ channel: Channel, _ channels: [Channel], _ sharedIds: Set<String>)
    {
        let address = channel.stream?.absoluteString

        if !contains(favorites, channel)
        {
            if let address, channel.id.isEmpty || sharedIds.contains(channel.id)
            {
                favorites.insert(address)
            }
            else if !channel.id.isEmpty
            {
                favorites.insert(channel.id)
            }

            return
        }

        if favorites.remove(channel.id) != nil
        {
            for other in channels where other.id == channel.id
            {
                if let otherAddress = other.stream?.absoluteString
                {
                    favorites.insert(otherAddress)
                }
            }
        }

        if let address
        {
            favorites.remove(address)
        }
    }

    static func next(count: Int, from: Int, up: Bool, allowed: (Int) -> Bool) -> Int?
    {
        for step in 1 ..< count + 1
        {
            let position = ((from + (up ? step : -step)) % count + count) % count

            if allowed(position)
            {
                return position
            }
        }

        return nil
    }
}
