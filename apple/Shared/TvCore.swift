// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import Combine
import Foundation

enum TvCoreState
{
    case none

    case starting

    case running
}

@MainActor
final class TvCore: ObservableObject
{
    static let shared = TvCore()

    nonisolated static let channelIdKey = "id:"

    nonisolated static let mediaChannelId = "foxiptv-my-media"

    private static let channelFavoritesName = "fcdata"

    private static let protectedChannelsName = "drmdata"

    let services: [Provider] = [PlutoTv(), SamsungTvPlus(), PlexTv(), RokuTv(), IPTVDotOrg(), FreeTv(), M3uPlaylist()]

    let channelChanged = PassthroughSubject<Int, Never>()

    @Published private(set) var serviceSelected = 0

    @Published private(set) var state = TvCoreState.none

    @Published private(set) var failure: String?

    @Published private(set) var channelsLoaded = 0

    @Published private(set) var guideLoaded = 0

    @Published private(set) var channels: [Channel] = []

    @Published private(set) var currentChannel: Channel?

    @Published private(set) var currentChannelIndex = 0

    @Published private(set) var currentProgramme: Programme?

    @Published private(set) var favorites: [String] = []

    private var guide: [String: [Programme]] = [:]

    private var protectedStreams = Set<String>()

    private var protectedGapAt = -1

    private var programmeTimer: Timer?

    private var run = 0

    private var savedProviderTried = false

    private init()
    {
        for service in services
        {
            service.progress = ProviderProgress(
                channels: { [weak self] percent in Task { @MainActor in self?.channelsLoaded = percent } },
                guide: { [weak self] percent in Task { @MainActor in self?.guideLoaded = percent } })
        }

        serviceSelected = services.firstIndex { $0.id == Storage.provider } ?? 0
    }

    var currentService: Provider
    {
        return services[max(0, min(serviceSelected, services.count - 1))]
    }

    var version: String
    {
        return Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    func selectService(_ id: String) -> Bool
    {
        guard let index = services.firstIndex(where: { $0.id.lowercased() == id.lowercased() }) else
        {
            return false
        }

        serviceSelected = index

        return true
    }

    func start() async
    {
        guard state == .none else
        {
            return
        }

        state = .starting
        failure = nil
        channelsLoaded = 0
        guideLoaded = 0
        run += 1

        let thisRun = run
        let service = currentService

        favorites = Storage.list(favoritesName)
        protectedStreams = TvCore.listSet(Storage.list(protectedName))

        Log.debug("[\(service.title)] Process(): Starting data processing...")

        do
        {
            let result = try await service.process()

            guard thisRun == run else
            {
                return
            }

            Log.info("[TVCore] Start(): \(result.channels.count) channel(s), \(result.programmes.count) programme(s) from \(service.title)")

            let uniqueIds = TvCore.uniqueIds(result.channels)
            let listed = protectedStreams
            let kept = result.channels.filter { !TvCore.isListed(listed, $0, uniqueIds) }

            if kept.count < result.channels.count
            {
                Log.info("[TVCore] Start(): \(result.channels.count - kept.count) copy-protected channel(s) left out")
            }

            guide = Dictionary(grouping: result.programmes, by: { $0.channel }).mapValues { $0.sorted { $0.start < $1.start } }
            channels = [Channel(index: 0, id: TvCore.mediaChannelId, name: "My Media", group: nil, stream: nil)] + kept
            state = .running

            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.programmeTick() } }

            RunLoop.main.add(timer, forMode: .common)

            programmeTimer = timer

            if !channels.isEmpty
            {
                setChannel(Storage.channel)
            }
        }
        catch
        {
            guard thisRun == run else
            {
                return
            }

            Log.error("[TVCore] Provider failed to load: \(error.localizedDescription)")

            failure = error.localizedDescription
        }
    }

    func resumeSavedProvider() async
    {
        if savedProviderTried || state != .none
        {
            return
        }

        savedProviderTried = true

        guard let id = Storage.provider, selectService(id) else
        {
            return
        }

        let service = currentService
        let saved = Storage.fields(for: id)
        var values: [String: String] = [:]

        for field in service.fields
        {
            let kept = (saved[field.key] ?? "").trimmed
            let value = kept.isEmpty ? field.defaultValue ?? "" : kept

            if field.required && value.isEmpty
            {
                return
            }

            values[field.key] = value
        }

        service.data = values

        Log.info("[TVCore] Starting the saved provider \(service.title)")

        await start()
    }

    func reset()
    {
        run += 1

        programmeTimer?.invalidate()
        programmeTimer = nil

        guide = [:]
        channels = []
        currentChannel = nil
        currentChannelIndex = 0
        currentProgramme = nil
        protectedGapAt = -1
        failure = nil
        state = .none
    }

    func programmes(for channel: Channel?) -> [Programme]
    {
        guard let channel else
        {
            return []
        }

        return guide[channel.id] ?? []
    }

    func onNow(_ channel: Channel?) -> Programme?
    {
        let now = Date()

        return programmes(for: channel).first { $0.start <= now && $0.stop > now }
    }

    func changeChannel(up: Bool)
    {
        Log.debug("[TVCore] Changing Channel in the \(up ? "UP" : "DOWN") direction")

        let count = channels.count

        if count == 0
        {
            return
        }

        if protectedGapAt >= 0, let current = currentChannel, !channels.contains(where: { $0 === current })
        {
            let target = up ? protectedGapAt : protectedGapAt - 1

            setChannel((target % count + count) % count)

            return
        }

        if up
        {
            setChannel(currentChannelIndex + 1 >= count ? 0 : currentChannelIndex + 1)
        }
        else
        {
            setChannel(currentChannelIndex == 0 ? count - 1 : currentChannelIndex - 1)
        }
    }

    func setChannel(_ channelIndex: Int)
    {
        if channels.isEmpty
        {
            Log.debug("[TVCore] SetChannel(): No channels loaded, ignoring")

            return
        }

        let index = max(0, min(channelIndex, channels.count - 1))

        if let current = currentChannel, currentChannelIndex == index, channels.contains(where: { $0 === current })
        {
            return
        }

        Log.debug("[TVCore] Setting channelIndex to \(index)")

        protectedGapAt = -1

        currentChannel = channels[index]
        currentChannelIndex = index
        currentProgramme = onNow(channels[index])

        Storage.channel = index

        channelChanged.send(index)
    }

    func setChannel(_ channel: Channel)
    {
        if let index = channels.firstIndex(where: { $0 === channel })
        {
            setChannel(index)
        }
    }

    func isMediaChannel(_ channel: Channel?) -> Bool
    {
        return channel?.id == TvCore.mediaChannelId
    }

    func isFavorite(_ channel: Channel) -> Bool
    {
        return favorites.contains(channel.id)
    }

    func toggleFavorite(_ channel: Channel)
    {
        if let position = favorites.firstIndex(of: channel.id)
        {
            Log.debug("[TVCore] RemoveFavoriteChannel(\(channel.id))")

            favorites.remove(at: position)
        }
        else
        {
            Log.debug("[TVCore] AddFavoriteChannel(\(channel.id))")

            favorites.append(channel.id)
        }

        Storage.setList(favoritesName, favorites)
    }

    func markProtected(_ channel: Channel?)
    {
        guard let channel, let stream = channel.stream else
        {
            return
        }

        var added = protectedStreams.insert(stream.absoluteString.lowercased()).inserted

        if !channel.id.isEmpty && protectedStreams.insert((TvCore.channelIdKey + channel.id).lowercased()).inserted
        {
            added = true
        }

        if !added
        {
            return
        }

        Log.info("[TVCore] MarkProtected(\(channel.index) \(channel.name)): copy-protected, hidden from now on")

        var saved = Storage.list(protectedName)

        saved.append(stream.absoluteString)

        if !channel.id.isEmpty
        {
            saved.append(TvCore.channelIdKey + channel.id)
        }

        Storage.setList(protectedName, saved)

        guard let position = channels.firstIndex(where: { $0 === channel }) else
        {
            return
        }

        channels.remove(at: position)

        protectedGapAt = position

        if !channels.isEmpty
        {
            currentChannelIndex = min(position, channels.count - 1)
        }
    }

    nonisolated static func listSet(_ items: [String]) -> Set<String>
    {
        return Set(items.map { $0.lowercased() })
    }

    nonisolated static func uniqueIds(_ channels: [Channel]) -> Set<String>
    {
        var counts: [String: Int] = [:]

        for channel in channels where !channel.id.isEmpty
        {
            counts[channel.id.lowercased(), default: 0] += 1
        }

        return Set(counts.filter { $0.value == 1 }.keys)
    }

    nonisolated static func isListed(_ list: Set<String>, _ channel: Channel, _ uniqueIds: Set<String>) -> Bool
    {
        if let stream = channel.stream, list.contains(stream.absoluteString.lowercased())
        {
            return true
        }

        return !channel.id.isEmpty && uniqueIds.contains(channel.id.lowercased()) && list.contains((channelIdKey + channel.id).lowercased())
    }

    private var favoritesName: String
    {
        return "\(TvCore.channelFavoritesName)-\(currentService.id)"
    }

    private var protectedName: String
    {
        return "\(TvCore.protectedChannelsName)-\(currentService.id)"
    }

    private func programmeTick()
    {
        guard state == .running, let channel = currentChannel else
        {
            return
        }

        let programme = onNow(channel)

        if programme == currentProgramme
        {
            return
        }

        Log.debug("[TVCore] CoreTimerOnElapsed(): New programme detected!")

        currentProgramme = programme
    }
}
