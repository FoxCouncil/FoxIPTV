// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import AVFoundation
import Photos
import SwiftUI

struct MediaRead
{
    var found: Bool

    var pictures: Int

    var videos: Int

    var at: Date
}

@MainActor
final class MediaReel: ObservableObject
{
    nonisolated static let photosSource = "photos"

    private static let pictureSeconds: TimeInterval = 8

    private nonisolated static let decodeWidth: CGFloat = 1280

    private static let keptPictures = 8

    private static let rescanSeconds: TimeInterval = 10

    private static let fewestInSet = 3

    private static let mostInSet = 6

    @Published private(set) var shown: [UIImage] = []

    @Published private(set) var playingVideo = false

    @Published private(set) var isRunning = false

    @Published private(set) var lastRead: MediaRead?

    @Published private(set) var unshown = 0

    let videoPlayer = AVPlayer()

    var itemShown: (() -> Void)?

    private var source: String?

    private var files: [PHAsset]?

    private var reading = false

    private var rescan = false

    private var scannedAt = Date.distantPast

    private var pictures: [PHAsset] = []

    private var videos: [PHAsset] = []

    private var kept: [UIImage] = []

    private var nextSet: [UIImage]?

    private var nextSetLoading = false

    private var pictureUntil = Date.distantPast

    private var pictureTurns = 0

    private var readRun = 0

    private var setRun = 0

    private var videoRun = 0

    private var videoWatchers: [NSObjectProtocol] = []

    var hasFiles: Bool
    {
        return !(files ?? []).isEmpty
    }

    var isReading: Bool
    {
        return reading
    }

    var muted = false
    {
        didSet
        {
            videoPlayer.isMuted = muted
        }
    }

    static func askForPhotos() async -> Bool
    {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)

        return status == .authorized || status == .limited
    }

    func prepare(_ wanted: String?)
    {
        let same = (files != nil || reading) && wanted == source
        let foundNothing = same && !reading && !hasFiles && Date().timeIntervalSince(scannedAt) >= MediaReel.rescanSeconds

        if same && !foundNothing
        {
            return
        }

        rescan = foundNothing
        scannedAt = Date()
        source = wanted
        pictures = []
        videos = []
        kept = []

        dropNextSet()

        readRun += 1

        guard wanted == MediaReel.photosSource else
        {
            reading = false
            files = []
            lastRead = nil

            return
        }

        let run = readRun

        reading = true
        files = nil

        Task
        {
            let found = await MediaReel.readLibrary()

            guard run == self.readRun else
            {
                return
            }

            self.reading = false
            self.files = found.assets
            self.lastRead = found.read

            self.preloadNextSet()
        }
    }

    func start(_ wanted: String?) -> Bool
    {
        prepare(wanted)

        if reading ? rescan : !hasFiles
        {
            return false
        }

        isRunning = true
        pictureTurns = 0
        pictureUntil = .distantPast

        advance()

        return isRunning
    }

    func show(_ wanted: Bool, _ from: String?)
    {
        if wanted && !isRunning
        {
            _ = start(from)
        }
        else if !wanted && isRunning
        {
            stop()
        }
    }

    func stop()
    {
        isRunning = false

        stopVideo()
        clearPictures()
    }

    func tick()
    {
        if isRunning && !playingVideo && Date() >= pictureUntil
        {
            advance()
        }
    }

    private nonisolated static func readLibrary() async -> (assets: [PHAsset], read: MediaRead)
    {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)

        guard status == .authorized || status == .limited else
        {
            return ([], MediaRead(found: false, pictures: 0, videos: 0, at: Date()))
        }

        var assets: [PHAsset] = []
        var pictures = 0
        var videos = 0

        PHAsset.fetchAssets(with: nil).enumerateObjects
        { asset, _, _ in
            if asset.mediaType == .image
            {
                pictures += 1

                assets.append(asset)
            }
            else if asset.mediaType == .video
            {
                videos += 1

                assets.append(asset)
            }
        }

        Log.info("[Ads] Media folder \(photosSource): \(pictures) pictures, \(videos) videos")

        return (assets, MediaRead(found: true, pictures: pictures, videos: videos, at: Date()))
    }

    private func refill() -> Bool
    {
        guard let files, !reading else
        {
            return false
        }

        let mixed = files.shuffled()

        if pictures.isEmpty
        {
            pictures = mixed.filter { $0.mediaType == .image }
        }

        if videos.isEmpty
        {
            videos = mixed.filter { $0.mediaType == .video }
        }

        return !pictures.isEmpty || !videos.isEmpty
    }

    private func advance()
    {
        if !refill()
        {
            if files != nil && !reading
            {
                stop()
            }

            return
        }

        let hasPictures = !pictures.isEmpty || nextSet != nil || nextSetLoading
        let videoTurn = !videos.isEmpty && (!hasPictures || pictureTurns >= 2)

        if videoTurn
        {
            pictureTurns = 0

            playVideo(videos.removeFirst())

            itemShown?()

            return
        }

        preloadNextSet()

        guard !nextSetLoading, var images = nextSet else
        {
            return
        }

        nextSet = nil

        preloadNextSet()

        if images.isEmpty
        {
            images = takeKept()
        }

        if images.isEmpty
        {
            pictureUntil = Date().addingTimeInterval(MediaReel.pictureSeconds)

            return
        }

        showPictures(images)

        pictureTurns += 1

        itemShown?()
    }

    private func preloadNextSet()
    {
        if nextSet != nil || nextSetLoading || !refill() || pictures.isEmpty
        {
            return
        }

        let count = min(pictures.count, Int.random(in: MediaReel.fewestInSet ... MediaReel.mostInSet))
        let wanted = Array(pictures.prefix(count))

        pictures.removeFirst(count)

        setRun += 1

        let run = setRun

        nextSetLoading = true

        Task
        {
            var images: [UIImage] = []
            var failed = 0

            for asset in wanted
            {
                if let image = await MediaReel.decoded(asset)
                {
                    images.append(image)
                }
                else
                {
                    failed += 1
                }
            }

            guard run == self.setRun else
            {
                return
            }

            if failed > 0
            {
                self.unshown += failed

                Log.error("[Ads] Could not show \(failed) picture(s)")
            }

            self.nextSet = images
            self.nextSetLoading = false
        }
    }

    private nonisolated static func decoded(_ asset: PHAsset) async -> UIImage?
    {
        let options = PHImageRequestOptions()

        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        options.resizeMode = .fast

        let height = asset.pixelWidth > 0 ? decodeWidth * CGFloat(asset.pixelHeight) / CGFloat(asset.pixelWidth) : decodeWidth

        return await withCheckedContinuation
        { continuation in
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: decodeWidth, height: height), contentMode: .aspectFit, options: options)
            { image, _ in
                continuation.resume(returning: image)
            }
        }
    }

    private func dropNextSet()
    {
        setRun += 1

        nextSet = nil
        nextSetLoading = false
    }

    private func showPictures(_ images: [UIImage])
    {
        stopVideo()
        clearPictures()

        shown = images
        pictureUntil = Date().addingTimeInterval(MediaReel.pictureSeconds)
    }

    private func clearPictures()
    {
        kept.append(contentsOf: shown)

        shown = []

        if kept.count > MediaReel.keptPictures
        {
            kept.removeFirst(kept.count - MediaReel.keptPictures)
        }
    }

    private func takeKept() -> [UIImage]
    {
        var taken: [UIImage] = []
        let count = min(kept.count, Int.random(in: MediaReel.fewestInSet ... MediaReel.mostInSet))

        for _ in 0 ..< count
        {
            taken.append(kept.remove(at: Int.random(in: 0 ..< kept.count)))
        }

        return taken
    }

    private func playVideo(_ asset: PHAsset)
    {
        clearPictures()

        playingVideo = true
        videoRun += 1

        let run = videoRun
        let options = PHVideoRequestOptions()

        options.isNetworkAccessAllowed = true

        PHImageManager.default().requestPlayerItem(forVideo: asset, options: options)
        { item, _ in
            Task
            { @MainActor in
                guard run == self.videoRun, self.isRunning, self.playingVideo else
                {
                    return
                }

                guard let item else
                {
                    self.unshown += 1

                    Log.error("[Ads] Could not show a video")

                    self.videoEnded(run)

                    return
                }

                self.watch(item, run)

                self.videoPlayer.replaceCurrentItem(with: item)
                self.videoPlayer.isMuted = self.muted
                self.videoPlayer.play()
            }
        }
    }

    private func watch(_ item: AVPlayerItem, _ run: Int)
    {
        unwatch()

        for name in [AVPlayerItem.didPlayToEndTimeNotification, AVPlayerItem.failedToPlayToEndTimeNotification]
        {
            videoWatchers.append(NotificationCenter.default.addObserver(forName: name, object: item, queue: .main)
            { [weak self] _ in
                Task
                { @MainActor in
                    self?.videoEnded(run)
                }
            })
        }
    }

    private func unwatch()
    {
        for watcher in videoWatchers
        {
            NotificationCenter.default.removeObserver(watcher)
        }

        videoWatchers = []
    }

    private func videoEnded(_ run: Int)
    {
        guard run == videoRun, isRunning, playingVideo else
        {
            return
        }

        stopVideo()

        pictureUntil = .distantPast

        advance()
    }

    private func stopVideo()
    {
        videoRun += 1

        unwatch()

        videoPlayer.pause()
        videoPlayer.replaceCurrentItem(with: nil)

        playingVideo = false
    }
}

struct MediaPanel: View
{
    private static let gap: CGFloat = 4

    @ObservedObject var reel: MediaReel

    var body: some View
    {
        ZStack
        {
            Color.black

            if reel.playingVideo
            {
                ReelVideo(player: reel.videoPlayer)
            }
            else
            {
                GeometryReader
                { geometry in
                    let cells = MosaicLayout.arrange(reel.shown.map { $0.size.height > 0 ? Double($0.size.width / $0.size.height) : 1 }, width: geometry.size.width, height: geometry.size.height)

                    ForEach(Array(reel.shown.enumerated()), id: \.offset)
                    { index, image in
                        if index < cells.count
                        {
                            let cell = cells[index].insetBy(dx: MediaPanel.gap / 2, dy: MediaPanel.gap / 2)

                            Image(uiImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: max(0, cell.width), height: max(0, cell.height))
                                .clipped()
                                .position(x: cell.midX, y: cell.midY)
                        }
                    }
                }
            }
        }
    }
}

struct ReelVideo: UIViewRepresentable
{
    let player: AVPlayer

    func makeUIView(context: Context) -> ReelVideoView
    {
        let view = ReelVideoView()

        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player

        return view
    }

    func updateUIView(_ view: ReelVideoView, context: Context)
    {
    }
}

final class ReelVideoView: UIView
{
    override class var layerClass: AnyClass
    {
        return AVPlayerLayer.self
    }

    var playerLayer: AVPlayerLayer
    {
        return layer as! AVPlayerLayer
    }
}
