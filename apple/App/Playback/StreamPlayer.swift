// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import AVFoundation
import CoreMedia
import CoreVideo
import FoxIPTVEngine
import SwiftUI

enum PlayerState: Int32
{
    case idle = 0

    case opening = 1

    case buffering = 2

    case playing = 3

    case ended = 4

    case failed = 5

    case protected = 6
}

struct CaptionTrack: Equatable
{
    var id: String

    var name: String

    var language: String

    var selected: Bool
}

struct AdBreak: Equatable
{
    var inAd = false

    var adNumber = 0

    var adTotal = 0

    var secondsLeft: Double?

    var adSecondsLeft: Double?
}

enum Engine
{
    static let isReady = start()

    private static func start() -> Bool
    {
        setenv("SDL_AUDIO_CATEGORY", "playback", 1)

        let libraries = Bundle.main.privateFrameworksPath ?? Bundle.main.bundlePath + "/Frameworks"
        let temp = NSTemporaryDirectory() + "FoxIPTV"
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"

        let started = foxiptv_engine_start(libraries, Web.cachePath.path, temp, version)
        { level, message in
            guard let message else
            {
                return
            }

            let text = String(cString: message)

            switch Int(level)
            {
                case FoxIPTVLogError:
                    Log.error(text)

                case FoxIPTVLogDebug:
                    Log.debug(text)

                default:
                    Log.info(text)
            }
        }

        if started == 0
        {
            Log.error("[Engine] The engine did not start")
        }

        return started != 0
    }

    static func text(_ pointer: UnsafeMutablePointer<CChar>?) -> String?
    {
        guard let pointer else
        {
            return nil
        }

        defer
        {
            foxiptv_text_free(pointer)
        }

        return String(cString: pointer)
    }

    static var ads: AdBreak
    {
        var state = FoxIPTVAds()

        foxiptv_ads_state(&state)

        return AdBreak(inAd: state.inAd != 0, adNumber: Int(state.adNumber), adTotal: Int(state.adTotal), secondsLeft: state.secondsLeft < 0 ? nil : state.secondsLeft, adSecondsLeft: state.adSecondsLeft < 0 ? nil : state.adSecondsLeft)
    }
}

@MainActor
final class SoundPlayer
{
    private var handle: UnsafeMutableRawPointer?

    private(set) var isOn = false

    private(set) var state = PlayerState.idle

    func play(_ address: URL, volume: Double, muted: Bool)
    {
        guard Engine.isReady else
        {
            return
        }

        if handle == nil
        {
            var callbacks = FoxIPTVCallbacks()

            callbacks.context = Unmanaged.passUnretained(self).toOpaque()

            callbacks.state =
            { context, state, _ in
                guard let context else
                {
                    return
                }

                let player = Unmanaged<SoundPlayer>.fromOpaque(context).takeUnretainedValue()

                Task
                { @MainActor in
                    player.state = PlayerState(rawValue: state) ?? .idle
                }
            }

            handle = foxiptv_player_create(&callbacks)
        }

        apply(volume: volume, muted: muted)

        foxiptv_player_play(handle, address.absoluteString, 1, 0, 1, "ad audio")

        isOn = true
    }

    func apply(volume: Double, muted: Bool)
    {
        foxiptv_player_set_volume(handle, volume)
        foxiptv_player_set_muted(handle, muted ? 1 : 0)
    }

    func stop()
    {
        if isOn
        {
            isOn = false

            foxiptv_player_stop(handle)
        }
    }
}

@MainActor
final class StreamPlayer
{
    private static let highDefinitionLines: Int32 = 720

    let layer = AVSampleBufferDisplayLayer()

    var stateChanged: ((PlayerState, String?) -> Void)?

    var captionChanged: ((String?) -> Void)?

    var bufferChanged: ((Int) -> Void)?

    var infoChanged: (() -> Void)?

    var captionTracksChanged: (() -> Void)?

    private var handle: UnsafeMutableRawPointer?

    private var pump: FramePump?

    private(set) lazy var pictureInPicture = PictureInPicture(layer: layer)

    private var pool: CVPixelBufferPool?

    private var poolWidth: Int32 = 0

    private var poolHeight: Int32 = 0

    init()
    {
        layer.videoGravity = .resizeAspect

        guard Engine.isReady else
        {
            return
        }

        var callbacks = FoxIPTVCallbacks()

        callbacks.context = Unmanaged.passUnretained(self).toOpaque()

        callbacks.state =
        { context, state, detail in
            guard let context else
            {
                return
            }

            let player = Unmanaged<StreamPlayer>.fromOpaque(context).takeUnretainedValue()
            let text = detail.map { String(cString: $0) }

            Task
            { @MainActor in
                player.stateChanged?(PlayerState(rawValue: state) ?? .idle, text)
            }
        }

        callbacks.info =
        { context, _ in
            guard let context else
            {
                return
            }

            let player = Unmanaged<StreamPlayer>.fromOpaque(context).takeUnretainedValue()

            Task
            { @MainActor in
                player.infoChanged?()
            }
        }

        callbacks.caption =
        { context, caption in
            guard let context else
            {
                return
            }

            let player = Unmanaged<StreamPlayer>.fromOpaque(context).takeUnretainedValue()
            let text = caption.map { String(cString: $0) }

            Task
            { @MainActor in
                player.captionChanged?(text)
            }
        }

        callbacks.buffer =
        { context, percent in
            guard let context else
            {
                return
            }

            let player = Unmanaged<StreamPlayer>.fromOpaque(context).takeUnretainedValue()

            Task
            { @MainActor in
                player.bufferChanged?(Int(percent))
            }
        }

        callbacks.captionTracks =
        { context in
            guard let context else
            {
                return
            }

            let player = Unmanaged<StreamPlayer>.fromOpaque(context).takeUnretainedValue()

            Task
            { @MainActor in
                player.captionTracksChanged?()
            }
        }

        handle = foxiptv_player_create(&callbacks)

        pump = FramePump { [weak self] lead in self?.showDueFrame(lead) }
    }

    var muted = false
    {
        didSet
        {
            foxiptv_player_set_muted(handle, muted ? 1 : 0)
        }
    }

    var ducked = false
    {
        didSet
        {
            if ducked != oldValue
            {
                foxiptv_player_set_ducked(handle, ducked ? 1 : 0)
            }
        }
    }

    var tags: [String]
    {
        return Engine.text(foxiptv_player_tags(handle))?.split(separator: "\n").map { String($0) } ?? []
    }

    var captionTracks: [CaptionTrack]
    {
        let lines = Engine.text(foxiptv_player_caption_tracks(handle))?.split(separator: "\n") ?? []

        return lines.compactMap
        { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map { String($0) }

            return parts.count == 4 ? CaptionTrack(id: parts[0], name: parts[1], language: parts[2], selected: parts[3] == "1") : nil
        }
    }

    func play(_ address: URL, liveDelay: Double, label: String)
    {
        guard handle != nil else
        {
            stateChanged?(.failed, "FFmpeg failed to load")

            return
        }

        layer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)

        foxiptv_player_play(handle, address.absoluteString, 1, liveDelay, 0, label)

        pump?.start()
    }

    func stop()
    {
        pump?.stop()

        foxiptv_player_stop(handle)

        layer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
    }

    func setBackground(_ background: Bool)
    {
        pump?.setBackground(background)
    }

    func setPreferredCaption(_ language: String?)
    {
        foxiptv_player_set_preferred_caption(handle, language)
    }

    func selectCaption(_ id: String)
    {
        foxiptv_player_select_caption(handle, id)
    }

    private func showDueFrame(_ lead: Double)
    {
        var frame = FoxIPTVFrame()

        guard handle != nil, foxiptv_player_take_frame(handle, lead, &frame) != 0 else
        {
            return
        }

        defer
        {
            foxiptv_frame_free(frame.frame)
        }

        let picture = frame.pixelBuffer.map { Unmanaged<CVPixelBuffer>.fromOpaque($0).takeUnretainedValue() } ?? copied(frame)

        guard let picture else
        {
            return
        }

        describe(picture, frame)

        var format: CMVideoFormatDescription?

        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: picture, formatDescriptionOut: &format)

        guard let format else
        {
            return
        }

        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?

        CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: picture, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample)

        guard let sample else
        {
            return
        }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(attachments) > 0
        {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)

            CFDictionarySetValue(first, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(), Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }

        let renderer = layer.sampleBufferRenderer

        if renderer.status == .failed
        {
            renderer.flush()
        }

        renderer.enqueue(sample)
    }

    private func describe(_ picture: CVPixelBuffer, _ frame: FoxIPTVFrame)
    {
        if frame.width > 0 && frame.height > 0 && frame.aspect > 0
        {
            let stretch = frame.aspect * Double(frame.height) / Double(frame.width)

            if abs(stretch - 1) > 0.01
            {
                let spacing: [CFString: Any] = [kCVImageBufferPixelAspectRatioHorizontalSpacingKey: Int((stretch * 1000).rounded()), kCVImageBufferPixelAspectRatioVerticalSpacingKey: 1000]

                CVBufferSetAttachment(picture, kCVImageBufferPixelAspectRatioKey, spacing as CFDictionary, .shouldPropagate)
            }
        }

        if frame.height >= StreamPlayer.highDefinitionLines && CVBufferCopyAttachment(picture, kCVImageBufferYCbCrMatrixKey, nil) == nil
        {
            CVBufferSetAttachment(picture, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
            CVBufferSetAttachment(picture, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
            CVBufferSetAttachment(picture, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        }
    }

    private func copied(_ frame: FoxIPTVFrame) -> CVPixelBuffer?
    {
        guard frame.width > 0, frame.height > 0 else
        {
            return nil
        }

        if pool == nil || poolWidth != frame.width || poolHeight != frame.height
        {
            let wanted: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferWidthKey: Int(frame.width), kCVPixelBufferHeightKey: Int(frame.height), kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any]()]

            pool = nil

            CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, wanted as CFDictionary, &pool)

            poolWidth = frame.width
            poolHeight = frame.height
        }

        guard let pool else
        {
            return nil
        }

        var picture: CVPixelBuffer?

        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &picture)

        guard let picture else
        {
            return nil
        }

        CVPixelBufferLockBaseAddress(picture, [])

        defer
        {
            CVPixelBufferUnlockBaseAddress(picture, [])
        }

        guard let luma = CVPixelBufferGetBaseAddressOfPlane(picture, 0), let chroma = CVPixelBufferGetBaseAddressOfPlane(picture, 1) else
        {
            return nil
        }

        let done = foxiptv_frame_copy_nv12(handle, frame.frame, luma.assumingMemoryBound(to: UInt8.self), Int32(CVPixelBufferGetBytesPerRowOfPlane(picture, 0)), chroma.assumingMemoryBound(to: UInt8.self), Int32(CVPixelBufferGetBytesPerRowOfPlane(picture, 1)))

        return done != 0 ? picture : nil
    }
}

final class FramePump: NSObject
{
    private static let backgroundSeconds = 1.0 / 60

    private let tick: (Double) -> Void

    private var link: CADisplayLink?

    private var timer: DispatchSourceTimer?

    private var running = false

    private var inBackground = false

    init(_ tick: @escaping (Double) -> Void)
    {
        self.tick = tick
    }

    func start()
    {
        running = true

        arm()
    }

    func stop()
    {
        running = false

        disarm()
    }

    func setBackground(_ background: Bool)
    {
        if background == inBackground
        {
            return
        }

        inBackground = background

        if running
        {
            disarm()
            arm()
        }
    }

    private func arm()
    {
        if inBackground
        {
            if timer != nil
            {
                return
            }

            let created = DispatchSource.makeTimerSource(queue: .main)

            created.schedule(deadline: .now(), repeating: FramePump.backgroundSeconds)
            created.setEventHandler { [weak self] in self?.tick(FramePump.backgroundSeconds) }
            created.resume()

            timer = created

            return
        }

        if link != nil
        {
            return
        }

        let created = CADisplayLink(target: self, selector: #selector(step))

        created.add(to: .main, forMode: .common)

        link = created
    }

    private func disarm()
    {
        link?.invalidate()
        link = nil

        timer?.cancel()
        timer = nil
    }

    @objc private func step(_ link: CADisplayLink)
    {
        tick(max(0, link.targetTimestamp - link.timestamp))
    }
}

struct PlayerSurface: UIViewRepresentable
{
    let layer: AVSampleBufferDisplayLayer

    func makeUIView(context: Context) -> PlayerLayerView
    {
        let view = PlayerLayerView()

        view.backgroundColor = .black
        view.show(layer)

        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context)
    {
    }
}

final class PlayerLayerView: UIView
{
    private var shown: CALayer?

    func show(_ layer: CALayer)
    {
        shown?.removeFromSuperlayer()
        shown = layer

        self.layer.addSublayer(layer)

        setNeedsLayout()
    }

    override func layoutSubviews()
    {
        super.layoutSubviews()

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        shown?.frame = bounds

        CATransaction.commit()
    }
}
