// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import Combine
import FoxIPTVEngine
import SwiftUI

@MainActor
final class PlayerModel: ObservableObject
{
    static let shared = PlayerModel()

    private static let retryTicks = 100

    private static let osdTicks = 50

    private static let endedTries = 6

    private static let adTitleSeconds: TimeInterval = 8

    private static let numberEntryTicks = 20

    private static let backgroundSettleNanoseconds: UInt64 = 700_000_000

    private static let adTitleSpots: [Alignment] = [.topLeading, .top, .topTrailing, .leading, .center, .trailing, .bottomLeading, .bottom, .bottomTrailing]

    let stream = StreamPlayer()

    @Published private(set) var playerState = "Waiting"

    @Published private(set) var statusMessage: String?

    @Published private(set) var osdShown = false

    @Published private(set) var muted = false

    @Published private(set) var captions = Storage.ccEnabled

    @Published private(set) var caption: String?

    @Published private(set) var captionTracks: [CaptionTrack] = []

    @Published private(set) var tags: [String] = []

    @Published private(set) var buffer = 0

    @Published private(set) var adLabel: String?

    @Published private(set) var adDimmed = false

    @Published private(set) var adTitle = ""

    @Published private(set) var adTitleSpot = Alignment.center

    @Published private(set) var numberEntry: String?

    @Published private(set) var mediaShown = false

    @Published private(set) var adTitleShown = false

    private let core = TvCore.shared

    private var watchers = Set<AnyCancellable>()

    private var timer: Timer?

    private var isPlaying = false

    private var isProtected = false

    private var isErrorState = false

    private var isSuspended = false

    private var errorRetryTimeout = PlayerModel.retryTicks

    private var endedWithoutPlaying = 0

    private var uiFadeoutTime = 0

    private var playRun = 0

    private var lastCaption: String?

    private var dimTitleUntil = Date.distantPast

    let reel = MediaReel()

    private let adAudio = SoundPlayer()

    private var mediaChannelOn = false

    private var inBackground = false

    private var adBreakShown = false

    private var numberEntryTimeout = 0

    init()
    {
        stream.stateChanged = { [weak self] state, detail in self?.onPlayerState(state, detail) }
        stream.captionChanged = { [weak self] text in self?.onCaption(text) }
        stream.bufferChanged = { [weak self] percent in self?.setBuffer(percent) }
        stream.infoChanged = { [weak self] in self?.showTags() }
        stream.captionTracksChanged = { [weak self] in self?.captionTracks = self?.stream.captionTracks ?? [] }
        stream.setPreferredCaption(Storage.captionLanguage)

        reel.itemShown = { [weak self] in self?.moveAdTitle() }

        stream.pictureInPicture.playingChanged = { [weak self] playing in Task { @MainActor in self?.setMuted(!playing) } }
        stream.pictureInPicture.activeChanged = { [weak self] active in Task { @MainActor in self?.pictureInPictureChanged(active) } }

        core.channelChanged.sink { [weak self] _ in self?.onChannelChanged() }.store(in: &watchers)

        core.$currentProgramme.dropFirst().removeDuplicates().sink { [weak self] _ in self?.showOsd() }.store(in: &watchers)

        core.$state.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] state in self?.onCoreState(state) }.store(in: &watchers)

        let tick = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }

        RunLoop.main.add(tick, forMode: .common)

        timer = tick
    }

    private func setBuffer(_ percent: Int)
    {
        if percent != buffer
        {
            buffer = percent
        }
    }

    func showOsd()
    {
        guard core.state == .running else
        {
            return
        }

        osdShown = true
        uiFadeoutTime = PlayerModel.osdTicks

        showTags()
    }

    var pictureInPictureSupported: Bool
    {
        return stream.pictureInPicture.isSupported
    }

    func toggleMute()
    {
        setMuted(!muted)
    }

    func togglePictureInPicture()
    {
        stream.pictureInPicture.toggle()
    }

    func enteredBackground()
    {
        inBackground = true

        Task
        {
            try? await Task.sleep(nanoseconds: PlayerModel.backgroundSettleNanoseconds)

            guard self.inBackground else
            {
                return
            }

            if self.stream.pictureInPicture.isActive
            {
                self.stream.setBackground(true)
            }
            else
            {
                self.suspend()
            }
        }
    }

    func becameActive()
    {
        inBackground = false

        stream.setBackground(false)

        resume()
    }

    private func setMuted(_ wanted: Bool)
    {
        muted = wanted

        stream.muted = wanted
        stream.pictureInPicture.show(paused: wanted)
    }

    private func pictureInPictureChanged(_ active: Bool)
    {
        if active && inBackground
        {
            stream.setBackground(true)
        }
        else if !active && inBackground
        {
            suspend()
        }
    }

    func enterDigit(_ digit: Character)
    {
        guard core.state == .running, digit.isASCII, digit.isNumber else
        {
            return
        }

        numberEntry = (numberEntry ?? "") + String(digit)
        numberEntryTimeout = PlayerModel.numberEntryTicks
        osdShown = true
        uiFadeoutTime = 0
    }

    func confirmNumberEntry() -> Bool
    {
        guard numberEntry != nil else
        {
            return false
        }

        numberEntryTimeout = 1

        return true
    }

    func eraseDigit() -> Bool
    {
        guard let entered = numberEntry else
        {
            return false
        }

        if entered.count <= 1
        {
            numberEntry = nil
            numberEntryTimeout = 0
            osdShown = false
        }
        else
        {
            numberEntry = String(entered.dropLast())
            numberEntryTimeout = PlayerModel.numberEntryTicks
        }

        return true
    }

    func toggleCaptions()
    {
        captions.toggle()

        Storage.ccEnabled = captions

        Log.info("[CC] Setting turned \(captions ? "on" : "off")")

        showCaption()
    }

    func chooseCaption(_ track: CaptionTrack)
    {
        Log.info("[CC] Chose \(track.id) \(track.name) \(track.language)")

        Storage.captionLanguage = track.language.isEmpty ? track.id : track.language

        stream.setPreferredCaption(Storage.captionLanguage)
        stream.selectCaption(track.id)

        captionTracks = stream.captionTracks
    }

    func switchProvider()
    {
        Log.info("[Player] Switching provider")

        playRun += 1

        stream.stop()

        isPlaying = false
        isProtected = false
        osdShown = false
        uiFadeoutTime = 0

        clearPicture()
        removeErrorState()

        core.reset()
    }

    func suspend()
    {
        if isSuspended
        {
            return
        }

        isSuspended = true
        isPlaying = false
        playRun += 1

        adAudio.stop()

        adBreakShown = false
        mediaChannelOn = false
        mediaShown = false

        reel.stop()

        stream.stop()
    }

    func resume()
    {
        if !isSuspended
        {
            return
        }

        isSuspended = false

        if core.state == .running && !isProtected
        {
            playCurrent()
        }
    }

    private func onCoreState(_ state: TvCoreState)
    {
        if state == .running && core.channels.isEmpty
        {
            playerState = "No channels"
        }
        else if state == .none
        {
            playerState = "Waiting"
        }
    }

    private func onChannelChanged()
    {
        Log.debug("[Player] Channel changed to \(core.currentChannel?.name ?? "")")

        foxiptv_trace_begin("channel \(core.currentChannelIndex) \(core.currentChannel?.name ?? "")")
        foxiptv_ads_reset()

        endedWithoutPlaying = 0
        isProtected = false
        isPlaying = false

        clearPicture()
        removeErrorState()

        showOsd()

        playCurrent()
    }

    private func clearPicture()
    {
        lastCaption = nil
        caption = nil
        captionTracks = []
        tags = []
        buffer = 0
        adLabel = nil
        adDimmed = false
        adBreakShown = false
        adTitleShown = false
        mediaShown = false
        mediaChannelOn = false

        reel.stop()

        adAudio.stop()

        stream.ducked = false
    }

    private func playCurrent()
    {
        guard !isSuspended, let channel = core.currentChannel else
        {
            return
        }

        if core.isMediaChannel(channel)
        {
            playMediaChannel()

            return
        }

        guard let stored = channel.stream else
        {
            return
        }

        playRun += 1

        let run = playRun
        let service = core.currentService

        Task
        {
            var address = stored

            if let tuner = service as? LiveTuner
            {
                do
                {
                    if let fresh = try await tuner.tune(channel)
                    {
                        address = fresh
                    }
                }
                catch
                {
                    Log.error("[Player] Tuning \(channel.name) failed, playing its stored address: \(error.localizedDescription)")
                }
            }

            guard run == self.playRun, self.core.currentChannel === channel else
            {
                return
            }

            self.stream.play(address, liveDelay: Settings.liveDelay, label: "\(channel.index) \(channel.name)")
        }
    }

    private func onPlayerState(_ state: PlayerState, _ detail: String?)
    {
        switch state
        {
            case .idle:
                break

            case .opening:
                playerState = "Opening"

            case .buffering:
                playerState = "Buffering"

            case .playing:
                isPlaying = true
                endedWithoutPlaying = 0
                playerState = "Playing"

            case .ended:
                onEnded()

            case .failed:
                isPlaying = false

                if isProtected
                {
                    return
                }

                Log.error("[Player] Playback failed: \(detail ?? "")")

                setErrorState()

                playerState = "Error"

            case .protected:
                onProtectedStream()
        }
    }

    private func onProtectedStream()
    {
        if isProtected
        {
            return
        }

        isProtected = true
        isErrorState = false
        isPlaying = false

        Log.info("[Player] Copy-protected stream: \(core.currentChannel?.name ?? "")")

        playRun += 1

        stream.stop()

        core.markProtected(core.currentChannel)

        statusMessage = "This channel is copy-protected and can't be played. It has been taken out of the channel list."
        playerState = "Protected"
    }

    private func onEnded()
    {
        isPlaying = false

        if isProtected
        {
            return
        }

        playerState = "Buffering"

        endedWithoutPlaying += 1

        if endedWithoutPlaying > PlayerModel.endedTries
        {
            Log.error("[Player] Stream ended six times without playing, giving up")

            setErrorState()

            playerState = "Error"

            return
        }

        let delay = min(10, 2 * endedWithoutPlaying)
        let run = playRun

        Task
        {
            try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)

            if run == self.playRun && !self.isErrorState && !self.isProtected
            {
                self.playCurrent()
            }
        }
    }

    private func onCaption(_ text: String?)
    {
        lastCaption = text

        showCaption()
    }

    private func showCaption()
    {
        caption = captions && !(lastCaption ?? "").isEmpty ? lastCaption : nil
    }

    private func showTags()
    {
        if osdShown
        {
            let latest = stream.tags

            if latest != tags
            {
                tags = latest
            }
        }
    }

    private func setErrorState()
    {
        isErrorState = true
        errorRetryTimeout = PlayerModel.retryTicks
        statusMessage = errorRetryText()
    }

    private func removeErrorState()
    {
        isErrorState = false
        statusMessage = nil
    }

    private func errorRetryText() -> String
    {
        return "Stream Error: Retrying in \(String(format: "%.1f", Double(errorRetryTimeout) / 10)) second\(errorRetryTimeout != 10 ? "s" : " ")"
    }

    private func tick()
    {
        guard core.state == .running, !isSuspended else
        {
            return
        }

        if isErrorState
        {
            errorRetryTimeout -= 1

            statusMessage = errorRetryText()

            if errorRetryTimeout <= 0
            {
                removeErrorState()

                playCurrent()
            }
        }

        adTick()

        numberEntryTick()

        if uiFadeoutTime == 1
        {
            osdShown = false
            uiFadeoutTime = 0
        }
        else if uiFadeoutTime > 0 && (isPlaying || mediaChannelOn)
        {
            uiFadeoutTime -= 1
        }
    }

    private func adTick()
    {
        let folder = Settings.adMediaFolder

        reel.prepare(folder)

        if !mediaChannelOn && reel.hasFiles && core.isMediaChannel(core.currentChannel)
        {
            playMediaChannel()
        }

        if mediaChannelOn
        {
            mediaShown = reel.isRunning
            adTitleShown = false
            adDimmed = false
            adLabel = nil

            reel.muted = muted || adAudio.isOn
            reel.tick()

            adAudio.apply(volume: Settings.adAudioVolume, muted: muted)

            return
        }

        let ads = Engine.ads
        let inAd = ads.inAd && isPlaying

        if inAd && !adBreakShown
        {
            adBreakShown = true

            startAdAudio()
        }
        else if !inAd && adBreakShown
        {
            adBreakShown = false

            adAudio.stop()
        }

        if adAudio.isOn
        {
            adAudio.apply(volume: Settings.adAudioVolume, muted: muted)
        }

        reel.show(inAd && Settings.adPicture == .media, folder)

        let showingMedia = reel.isRunning

        reel.muted = muted || !Settings.adMediaSound || adAudio.isOn

        stream.ducked = inAd && (Settings.adMute || showingMedia && Settings.adMediaSound || adAudio.isOn)

        if showingMedia != mediaShown
        {
            mediaShown = showingMedia
        }

        let dimmed = inAd && Settings.adPicture == .dimmed

        if dimmed && Date() >= dimTitleUntil
        {
            dimTitleUntil = Date().addingTimeInterval(PlayerModel.adTitleSeconds)

            moveAdTitle()
        }
        else if !dimmed
        {
            dimTitleUntil = .distantPast
        }

        if dimmed != adDimmed
        {
            adDimmed = dimmed
        }

        let titled = (showingMedia || dimmed) && Settings.adTitle && !adTitle.isEmpty

        if titled != adTitleShown
        {
            adTitleShown = titled
        }

        reel.tick()

        var label: String?

        if inAd && Settings.adLabel
        {
            var text = ads.adTotal > 0 ? "(Ad) #\(ads.adNumber) of \(ads.adTotal)" : "(Ad) #\(max(1, ads.adNumber))"

            if let left = ads.adSecondsLeft ?? ads.secondsLeft
            {
                let seconds = Int(left.rounded(.up))

                text += " | \(seconds / 60):\(String(format: "%02d", seconds % 60))"
            }

            label = text
        }

        if label != adLabel
        {
            adLabel = label
        }
    }

    func mediaFolderChanged()
    {
        if core.isMediaChannel(core.currentChannel)
        {
            reel.stop()

            adAudio.stop()

            playMediaChannel()
        }
    }

    func mediaStatus() -> [(name: String, value: String)]
    {
        let chosen = !(Settings.adMediaFolder ?? "").isEmpty
        let read = chosen && !reel.isReading ? reel.lastRead : nil
        let counted = read?.found == true
        var clock = "-"

        if let read
        {
            let stamp = DateFormatter()

            stamp.locale = Locale(identifier: "en_US_POSIX")
            stamp.dateFormat = "HH:mm:ss"

            clock = stamp.string(from: read.at)
        }

        return [
            ("Folder", !chosen ? "None" : read == nil ? "Reading" : !counted ? "Missing" : "Found"),
            ("Pictures", counted ? "\(read?.pictures ?? 0)" : "-"),
            ("Videos", counted ? "\(read?.videos ?? 0)" : "-"),
            ("Read", clock),
            ("Failed", "\(reel.unshown)"),
            ("Showing", mediaChannelOn ? "Channel" : reel.isRunning ? "Ad Break" : "No"),
            ("Music", Settings.adAudioStream.isBlank ? "None" : !adAudio.isOn ? "Stopped" : PlayerModel.stateName(adAudio.state))
        ]
    }

    private static func stateName(_ state: PlayerState) -> String
    {
        switch state
        {
            case .idle:
                return "Idle"

            case .opening:
                return "Opening"

            case .buffering:
                return "Buffering"

            case .playing:
                return "Playing"

            case .ended:
                return "Ended"

            case .failed:
                return "Failed"

            case .protected:
                return "Protected"
        }
    }

    private func playMediaChannel()
    {
        playRun += 1

        stream.stop()

        mediaChannelOn = reel.start(Settings.adMediaFolder)
        mediaShown = mediaChannelOn

        if mediaChannelOn
        {
            startAdAudio()

            playerState = "Playing"
            buffer = 100
        }
        else
        {
            playerState = "Waiting"
        }
    }

    private func startAdAudio()
    {
        guard let address = Web.absolute(Settings.adAudioStream) else
        {
            return
        }

        adAudio.play(address, volume: Settings.adAudioVolume, muted: muted)

        Log.info("[Ads] Playing ad audio from \(address.host ?? "")")
    }

    private func numberEntryTick()
    {
        guard let entered = numberEntry else
        {
            return
        }

        if numberEntryTimeout > 1
        {
            numberEntryTimeout -= 1

            return
        }

        numberEntry = nil
        numberEntryTimeout = 0
        osdShown = false

        if let number = UInt32(entered), let position = core.channels.firstIndex(where: { $0.index == number })
        {
            core.setChannel(position)
        }
    }

    private func moveAdTitle()
    {
        let messages = Settings.adMessages
        let others = messages.filter { $0 != adTitle }

        adTitle = others.randomElement() ?? messages.first ?? ""
        adTitleSpot = PlayerModel.adTitleSpots.randomElement() ?? .center
    }
}
