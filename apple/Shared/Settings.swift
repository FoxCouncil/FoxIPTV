// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import Foundation

enum AdPicture: String
{
    case shown

    case dimmed

    case media
}

enum Settings
{
    private static let defaults = UserDefaults.standard

    static let liveDelays: [(label: String, seconds: Double)] = [("Default", 0), ("10 Seconds", 10), ("20 Seconds", 20), ("30 Seconds", 30), ("60 Seconds", 60)]

    static let defaultAdMessages =
    [
        "We'll be right back",
        "Let's all goto the lobby",
        "Stay tuned",
        "Don't touch that dial",
        "Please stand by",
        "Please do not adjust your set",
        "Back in a flash",
        "Hang tight",
        "Don't go anywhere",
        "Intermission",
        "Taking five",
        "BRB",
        "The show will resume shortly",
        "Coming up next: more TV",
        "Grab a snack",
        "Snack o'clock",
        "Popcorn refill time",
        "Refill your drink",
        "Go hydrate",
        "Bathroom break!",
        "Stretch those legs",
        "Time for a quick dance break",
        "Pet your pet",
        "Feed the cat",
        "Check on the kettle",
        "Go text your mom",
        "Meanwhile, in the lobby...",
        "Be kind, rewind",
        "Rewinding the VHS",
        "Adjusting the rabbit ears",
        "Warming up the tubes",
        "Recharging the cathode rays",
        "The fox is fetching the next tape",
        "Signal's on a coffee break",
        "Loading more show...",
        "Ad-free zone",
        "Nothing to see here",
        "Smile, you're skipping the ads",
        "This break brought to you by nobody",
        "Technical difficulties (not really)"
    ]

    static var adMute: Bool
    {
        get
        {
            return defaults.bool(forKey: "AdMute")
        }
        set
        {
            defaults.set(newValue, forKey: "AdMute")
        }
    }

    static var adLabel: Bool
    {
        get
        {
            return defaults.object(forKey: "AdLabel") as? Bool ?? true
        }
        set
        {
            defaults.set(newValue, forKey: "AdLabel")
        }
    }

    static var adPicture: AdPicture
    {
        get
        {
            if defaults.object(forKey: "AdMedia") as? Bool ?? !(adMediaFolder ?? "").isEmpty
            {
                return .media
            }

            return defaults.bool(forKey: "AdDim") ? .dimmed : .shown
        }
        set
        {
            defaults.set(newValue == .media, forKey: "AdMedia")
            defaults.set(newValue == .dimmed, forKey: "AdDim")
        }
    }

    static var adMediaFolder: String?
    {
        get
        {
            return defaults.string(forKey: "AdMediaFolder")
        }
        set
        {
            defaults.set(newValue, forKey: "AdMediaFolder")
        }
    }

    static var adMediaSound: Bool
    {
        get
        {
            return defaults.bool(forKey: "AdMediaSound")
        }
        set
        {
            defaults.set(newValue, forKey: "AdMediaSound")
        }
    }

    static var adDimLevel: Double
    {
        get
        {
            return defaults.object(forKey: "AdDimLevel") as? Double ?? 0.7
        }
        set
        {
            defaults.set(newValue, forKey: "AdDimLevel")
        }
    }

    static var adTitle: Bool
    {
        get
        {
            return defaults.object(forKey: "AdTitle") as? Bool ?? true
        }
        set
        {
            defaults.set(newValue, forKey: "AdTitle")
        }
    }

    static var adMessages: [String]
    {
        get
        {
            return defaults.stringArray(forKey: "AdMessages") ?? defaultAdMessages
        }
        set
        {
            defaults.set(newValue, forKey: "AdMessages")
        }
    }

    static let defaultAdAudioStream = "http://playerservices.streamtheworld.com/api/livestream-redirect/WCPE_FMAAC"

    static var adAudioStream: String
    {
        get
        {
            return defaults.string(forKey: "AdAudioStream") ?? defaultAdAudioStream
        }
        set
        {
            defaults.set(newValue, forKey: "AdAudioStream")
        }
    }

    static var adAudioVolume: Double
    {
        get
        {
            return defaults.object(forKey: "AdAudioVolume") as? Double ?? 0.5
        }
        set
        {
            defaults.set(newValue, forKey: "AdAudioVolume")
        }
    }

    static var liveDelay: Double
    {
        get
        {
            return defaults.double(forKey: "LiveDelay")
        }
        set
        {
            defaults.set(newValue, forKey: "LiveDelay")
        }
    }
}
