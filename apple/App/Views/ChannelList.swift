// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import SwiftUI

struct ChannelList: View
{
    private static let favoritesFilter = "\u{2605}"

    private static let allChannels = ""

    private static let settleNanoseconds: UInt64 = 200_000_000

    private static let ghostRows = 8

    @EnvironmentObject private var core: TvCore

    @EnvironmentObject private var router: AppRouter

    @State private var search = ""

    @State private var filter = ChannelList.allChannels

    @State private var shown: [Channel] = []

    @State private var filters: [(value: String, label: String)] = []

    @FocusState private var focused: UInt32?

    var body: some View
    {
        ScrollViewReader
        { scroller in
            List
            {
                #if os(tvOS)
                HStack(spacing: 24)
                {
                    TextField("Search...", text: $search)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    filterPicker
                }
                #endif

                Section
                {
                    if core.state == .starting
                    {
                        ForEach(0 ..< ChannelList.ghostRows, id: \.self)
                        { _ in
                            GhostRow()
                        }
                    }
                    else
                    {
                        ForEach(shown, id: \.index)
                        { channel in
                            row(channel)
                                .id(channel.index)
                        }
                    }
                }
                header:
                {
                    Text(shown.count == 1 ? "1 station" : "\(shown.count) stations")
                        .redacted(reason: core.state == .starting ? .placeholder : [])
                }
            }
            #if os(iOS)
            .listStyle(.plain)
            .searchable(text: $search, prompt: "Search...")
            .toolbar
            {
                ToolbarItem(placement: .topBarLeading)
                {
                    filterPicker
                }
            }
            #else
            .onPlayPauseCommand
            {
                if let channel = shown.first(where: { $0.index == focused })
                {
                    core.toggleFavorite(channel)
                }
            }
            #endif
            .task
            {
                refresh()

                try? await Task.sleep(nanoseconds: ChannelList.settleNanoseconds)

                if let current = core.currentChannel
                {
                    scroller.scrollTo(current.index, anchor: .center)

                    focused = current.index
                }
            }
        }
        .onChange(of: search)
        { _, _ in
            refresh()
        }
        .onChange(of: filter)
        { _, _ in
            refresh()
        }
        .onChange(of: core.favorites)
        { _, _ in
            refresh()
        }
        .onChange(of: core.favoritesOnly)
        { _, _ in
            refresh()
        }
        .onChange(of: core.channels.count)
        { _, _ in
            refresh()
        }
        .onChange(of: core.guideReady)
        { _, _ in
            refresh()
        }
    }

    private var filterPicker: some View
    {
        Picker("", selection: Binding(get: { filter }, set: { chosen in choose(chosen) }))
        {
            ForEach(filters, id: \.value)
            { item in
                Text(item.label).tag(item.value)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .accessibilityIdentifier("channel-filter")
    }

    private func row(_ channel: Channel) -> some View
    {
        let favourite = core.isFavorite(channel)
        let current = channel === core.currentChannel

        return Button
        {
            pick(channel)
        }
        label:
        {
            ChannelRow(channel: channel, programme: core.onNow(channel), favourite: favourite, current: current, guideLoading: !core.guideReady && !core.isMediaChannel(channel))
        }
        .focused($focused, equals: channel.index)
        .accessibilityIdentifier("channel-\(channel.index)")
        .accessibilityAddTraits(current ? .isSelected : [])
        #if os(iOS)
        .buttonStyle(.plain)
        .swipeActions(edge: .leading)
        {
            Button
            {
                core.toggleFavorite(channel)
            }
            label:
            {
                Image(systemName: favourite ? "star.slash.fill" : "star.fill")
            }
            .tint(.yellow)
            .accessibilityIdentifier("favorite-toggle")
        }
        #endif
    }

    private func pick(_ channel: Channel)
    {
        core.setChannel(channel)

        #if os(tvOS)
        withAnimation
        {
            router.guideShown = false
        }
        #else
        router.guideShown = false
        #endif
    }

    private func choose(_ chosen: String)
    {
        filter = chosen

        core.setFavoriteMode(chosen == ChannelList.favoritesFilter)
    }

    private func builtFilters() -> [(value: String, label: String)]
    {
        var items: [(value: String, label: String)] = [(ChannelList.allChannels, "All Channels")]

        if core.hasFavorites
        {
            items.append((ChannelList.favoritesFilter, "Favorite Channels"))
        }

        var seen = Set<String>()
        var groups: [String] = []

        for channel in core.channels
        {
            let group = channel.group?.trimmed ?? ""

            if !group.isEmpty && seen.insert(group.lowercased()).inserted
            {
                groups.append(group)
            }
        }

        for group in groups.sorted(by: { $0.lowercased() < $1.lowercased() })
        {
            items.append((group, group))
        }

        return items
    }

    private func refresh()
    {
        let now = Date()
        let wanted = search.trimmed.lowercased()

        filters = builtFilters()

        if core.favoriteMode
        {
            filter = ChannelList.favoritesFilter
        }
        else if filter == ChannelList.favoritesFilter || !filters.contains(where: { $0.value == filter })
        {
            filter = ChannelList.allChannels
        }

        shown = core.channels.filter { inFilter($0) && (wanted.isEmpty || matches($0, wanted, now)) }
    }

    private func inFilter(_ channel: Channel) -> Bool
    {
        if filter == ChannelList.allChannels
        {
            return true
        }

        if filter == ChannelList.favoritesFilter
        {
            return core.isFavorite(channel)
        }

        return (channel.group?.trimmed ?? "").lowercased() == filter.lowercased()
    }

    private func matches(_ channel: Channel, _ wanted: String, _ now: Date) -> Bool
    {
        if channel.name.lowercased().contains(wanted) || "\(channel.index)" == wanted
        {
            return true
        }

        return core.programmes(for: channel).contains { $0.stop > now && $0.title.lowercased().contains(wanted) }
    }
}
