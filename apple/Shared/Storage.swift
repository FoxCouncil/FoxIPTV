// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import Foundation

enum Storage
{
    private static let defaults = UserDefaults.standard

    static var provider: String?
    {
        get
        {
            return defaults.string(forKey: "Provider")
        }
        set
        {
            defaults.set(newValue, forKey: "Provider")
        }
    }

    static var channel: Int
    {
        get
        {
            return defaults.integer(forKey: "Channel")
        }
        set
        {
            defaults.set(newValue, forKey: "Channel")
        }
    }

    static var favoritesOnly: Bool
    {
        get
        {
            return defaults.bool(forKey: "FavoritesOnly")
        }
        set
        {
            defaults.set(newValue, forKey: "FavoritesOnly")
        }
    }

    static var ccEnabled: Bool
    {
        get
        {
            return defaults.bool(forKey: "CCEnabled")
        }
        set
        {
            defaults.set(newValue, forKey: "CCEnabled")
        }
    }

    static var captionLanguage: String?
    {
        get
        {
            return defaults.string(forKey: "CaptionLanguage")
        }
        set
        {
            defaults.set(newValue, forKey: "CaptionLanguage")
        }
    }

    static func fields(for provider: String) -> [String: String]
    {
        return defaults.dictionary(forKey: "fields-\(provider)") as? [String: String] ?? [:]
    }

    static func setFields(_ values: [String: String], for provider: String)
    {
        defaults.set(values, forKey: "fields-\(provider)")
    }

    static func list(_ name: String) -> [String]
    {
        return defaults.stringArray(forKey: name) ?? []
    }

    static func setList(_ name: String, _ items: [String])
    {
        defaults.set(items, forKey: name)
    }
}
