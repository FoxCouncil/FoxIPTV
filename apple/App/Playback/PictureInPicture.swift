// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import AVFoundation
import AVKit

final class PictureInPicture: NSObject, AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate
{
    var playingChanged: ((Bool) -> Void)?

    var activeChanged: ((Bool) -> Void)?

    private var controller: AVPictureInPictureController?

    private var paused = false

    private var starting = false

    init(layer: AVSampleBufferDisplayLayer)
    {
        super.init()

        guard AVPictureInPictureController.isPictureInPictureSupported() else
        {
            return
        }

        let made = AVPictureInPictureController(contentSource: AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: layer, playbackDelegate: self))

        made.delegate = self

        #if os(iOS)
        made.canStartPictureInPictureAutomaticallyFromInline = true
        #endif

        controller = made
    }

    var isSupported: Bool
    {
        return controller != nil
    }

    var isActive: Bool
    {
        return starting || controller?.isPictureInPictureActive == true
    }

    func toggle()
    {
        guard let controller else
        {
            return
        }

        if controller.isPictureInPictureActive
        {
            controller.stopPictureInPicture()
        }
        else
        {
            controller.startPictureInPicture()
        }
    }

    func stop()
    {
        if controller?.isPictureInPictureActive == true
        {
            controller?.stopPictureInPicture()
        }
    }

    func show(paused: Bool)
    {
        if paused != self.paused
        {
            self.paused = paused

            controller?.invalidatePlaybackState()
        }
    }

    func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController)
    {
        starting = true

        activeChanged?(true)
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController)
    {
        starting = false
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error)
    {
        starting = false

        Log.error("[Player] Picture in picture did not start: \(error.localizedDescription)")

        activeChanged?(false)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController)
    {
        starting = false

        activeChanged?(false)
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void)
    {
        completionHandler(true)
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool)
    {
        paused = !playing

        playingChanged?(playing)
    }

    func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange
    {
        return CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool
    {
        return paused
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions)
    {
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void)
    {
        completionHandler()
    }
}
