// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import SwiftUI

@MainActor
final class AppRouter: ObservableObject
{
    static let shared = AppRouter()

    @Published var guideShown = false

    @Published var settingsShown = false
}

enum Theme
{
    #if os(tvOS)
    static let logoSize = CGSize(width: 128, height: 72)

    static let cornerRadius: CGFloat = 28

    static let captionSize: CGFloat = 44

    static let ghostNameWidth: CGFloat = 300

    static let ghostTitleWidth: CGFloat = 220
    #else
    static let logoSize = CGSize(width: 64, height: 36)

    static let cornerRadius: CGFloat = 16

    static let captionSize: CGFloat = 20

    static let ghostNameWidth: CGFloat = 150

    static let ghostTitleWidth: CGFloat = 110
    #endif

    static let ghost = Color.white.opacity(0.12)

    static let panel = Color(white: 0.07)

    static func stateColor(_ state: String) -> Color
    {
        switch state
        {
            case "Playing":
                return .green

            case "Opening", "Buffering":
                return .yellow

            case "Error":
                return .red

            case "Protected":
                return .orange

            default:
                return .secondary
        }
    }

    static func clock(_ date: Date, _ format: String) -> String
    {
        let formatter = DateFormatter()

        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format

        return formatter.string(from: date)
    }

    static func shortTime(_ date: Date) -> String
    {
        let formatter = DateFormatter()

        formatter.dateStyle = .none
        formatter.timeStyle = .short

        return formatter.string(from: date)
    }

    static func done(_ programme: Programme) -> Double
    {
        let length = programme.stop.timeIntervalSince(programme.start)

        return length <= 0 ? 0 : max(0, min(1, Date().timeIntervalSince(programme.start) / length))
    }

    static func timeLine(_ programme: Programme) -> String
    {
        let now = Date()
        let left = programme.stop.timeIntervalSince(now)
        var line = "\(clock(programme.start, "EEE")) \(shortTime(programme.start)) \u{2013} \(shortTime(programme.stop))"

        if programme.start <= now && left > 0
        {
            let minutes = Int((left / 60).rounded(.up))

            line += " \u{00B7} \(minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min") left"
        }

        return line
    }
}

struct ChannelRow: View
{
    let channel: Channel

    let programme: Programme?

    let favourite: Bool

    let current: Bool

    var guideLoading = false

    var body: some View
    {
        HStack(spacing: 14)
        {
            ZStack
            {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.white.opacity(0.08))

                LogoImage(address: channel.logo)
                    .padding(4)
            }
            .frame(width: Theme.logoSize.width, height: Theme.logoSize.height)

            VStack(alignment: .leading, spacing: 3)
            {
                HStack(spacing: 8)
                {
                    Text("\(channel.index)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)

                    Text(channel.name)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                }

                if let programme, !programme.title.isBlank
                {
                    Text(programme.title)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    ProgressView(value: Theme.done(programme))
                }
                else if guideLoading
                {
                    GhostLine(width: Theme.ghostTitleWidth)
                        .font(.subheadline)
                        .accessibilityIdentifier("guide-placeholder")
                }
            }

            Spacer(minLength: 0)

            if favourite
            {
                Image(systemName: "star.fill")
                    .foregroundStyle(.yellow)
            }

            if current
            {
                Image(systemName: "play.fill")
                    .foregroundStyle(.tint)
            }
        }
    }
}

struct GhostLine: View
{
    let width: CGFloat

    var body: some View
    {
        Text(" ")
            .frame(width: width, alignment: .leading)
            .background(Theme.ghost, in: RoundedRectangle(cornerRadius: 4))
            .accessibilityElement(children: .ignore)
    }
}

struct GhostRow: View
{
    var body: some View
    {
        HStack(spacing: 14)
        {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(0.08))
                .frame(width: Theme.logoSize.width, height: Theme.logoSize.height)

            VStack(alignment: .leading, spacing: 3)
            {
                GhostLine(width: Theme.ghostNameWidth)
                    .fontWeight(.semibold)

                GhostLine(width: Theme.ghostTitleWidth)
                    .font(.subheadline)
            }

            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("channel-placeholder")
    }
}

struct InfoBar: View
{
    @EnvironmentObject private var core: TvCore

    @EnvironmentObject private var model: PlayerModel

    var body: some View
    {
        if let channel = core.currentChannel
        {
            HStack(alignment: .center, spacing: 18)
            {
                LogoImage(address: channel.logo)
                    .frame(width: Theme.logoSize.width, height: Theme.logoSize.height)

                VStack(alignment: .leading, spacing: 4)
                {
                    Text("\(channel.index)  \(channel.name)")
                        .font(.headline)
                        .lineLimit(1)

                    if let programme = core.currentProgramme, !programme.title.isBlank
                    {
                        Text(programme.title)
                            .font(.subheadline)
                            .lineLimit(1)

                        Text(Theme.timeLine(programme))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        ProgressView(value: Theme.done(programme))
                    }
                    else if !core.guideReady && !core.isMediaChannel(channel)
                    {
                        GhostLine(width: Theme.ghostNameWidth)
                            .font(.subheadline)
                            .accessibilityIdentifier("guide-placeholder")

                        GhostLine(width: Theme.ghostTitleWidth)
                            .font(.caption)
                    }
                }

                Spacer(minLength: 0)

                VStack(alignment: .trailing, spacing: 6)
                {
                    HStack(spacing: 6)
                    {
                        ForEach(model.tags, id: \.self)
                        { tag in
                            Text(tag)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.white.opacity(0.15), in: Capsule())
                        }
                    }

                    Text("\(model.playerState) \u{00B7} \(model.buffer)%")
                        .font(.caption)
                        .foregroundStyle(Theme.stateColor(model.playerState))
                }
            }
            .padding(18)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
        }
    }
}
