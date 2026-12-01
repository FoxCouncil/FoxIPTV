// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import AVFoundation
import SwiftUI

@main
struct FoxIPTVApp: App
{
    init()
    {
        do
        {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        }
        catch
        {
            Log.error("[Audio] Could not set the playback category: \(error.localizedDescription)")
        }
    }

    var body: some Scene
    {
        WindowGroup
        {
            RootView()
        }
    }
}

struct RootView: View
{
    @ObservedObject private var core = TvCore.shared

    @ObservedObject private var model = PlayerModel.shared

    @ObservedObject private var router = AppRouter.shared

    @Environment(\.scenePhase) private var scenePhase

    var body: some View
    {
        Group
        {
            if core.state == .none
            {
                ProviderView()
            }
            else
            {
                HomeView()
            }
        }
        .environmentObject(core)
        .environmentObject(model)
        .environmentObject(router)
        .preferredColorScheme(.dark)
        .task
        {
            await core.resumeSavedProvider()
        }
        .onAppear
        {
            apply(scenePhase)
        }
        .onChange(of: scenePhase)
        { _, phase in
            apply(phase)
        }
        .onChange(of: core.state)
        { _, state in
            UIApplication.shared.isIdleTimerDisabled = state != .none

            if state == .none
            {
                router.guideShown = false
                router.settingsShown = false
            }
        }
    }

    private func apply(_ phase: ScenePhase)
    {
        switch phase
        {
            case .active:
                UIApplication.shared.isIdleTimerDisabled = core.state != .none

                model.becameActive()

            case .background:
                model.enteredBackground()

            default:
                break
        }
    }
}
