// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import SwiftUI

struct PlayerStage: View
{
    @EnvironmentObject private var core: TvCore

    @EnvironmentObject private var model: PlayerModel

    var body: some View
    {
        ZStack
        {
            Color.black

            PlayerSurface(layer: model.stream.layer)

            if model.mediaShown
            {
                MediaPanel(reel: model.reel)
            }

            if model.adDimmed
            {
                Color.black
                    .opacity(Settings.adDimLevel)
            }

            if model.adTitleShown
            {
                Text(model.adTitle)
                    .font(.largeTitle.weight(.bold))
                    .multilineTextAlignment(.center)
                    .padding(24)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
                    .padding(40)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: model.adTitleSpot)
            }

            if let caption = model.caption
            {
                Text(caption)
                    .font(.system(size: Theme.captionSize, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 24)
                    .padding(.bottom, 28)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }

            if let adLabel = model.adLabel
            {
                Text(adLabel)
                    .font(.footnote.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.yellow, in: Capsule())
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }

            if model.muted
            {
                Image(systemName: "speaker.slash.fill")
                    .font(.title3)
                    .padding(12)
                    .background(.regularMaterial, in: Circle())
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }

            if let entered = model.numberEntry
            {
                Text(entered)
                    .font(.system(size: Theme.captionSize * 2, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }

            if core.failure != nil
            {
                failed
            }
            else if let message = model.statusMessage
            {
                Text(message)
                    .font(.footnote.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }

            if core.state != .none && !core.guideReady && core.failure == nil
            {
                LoadBar(loading: core.loading)
            }
        }
        .clipped()
    }

    private struct LoadBar: View
    {
        @ObservedObject var loading: LoadProgress

        var body: some View
        {
            ProgressView(value: loading.done)
                .progressViewStyle(.linear)
                .tint(Color.white.opacity(0.5))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)
                .accessibilityIdentifier("load-bar")
        }
    }

    private var failed: some View
    {
        Text("Provider failed to load")
            .font(.headline)
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
            .padding(24)
    }
}
