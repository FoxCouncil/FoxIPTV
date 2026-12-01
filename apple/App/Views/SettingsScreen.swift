// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import SwiftUI

struct SettingsScreen: View
{
    private static let dimLevels = stride(from: 20, through: 100, by: 10).map { Double($0) / 100 }

    private static let volumes = stride(from: 0, through: 100, by: 10).map { Double($0) / 100 }

    @EnvironmentObject private var model: PlayerModel

    @Environment(\.dismiss) private var dismiss

    @State private var liveDelay = Settings.liveDelay

    @State private var adMute = Settings.adMute

    @State private var adLabel = Settings.adLabel

    @State private var adPicture = Settings.adPicture

    @State private var adDimLevel = Settings.adDimLevel

    @State private var adTitle = Settings.adTitle

    @State private var adMessages = Settings.adMessages

    @State private var newMessage = ""

    @State private var adMediaFolder = Settings.adMediaFolder

    @State private var adMediaSound = Settings.adMediaSound

    @State private var adAudioStream = Settings.adAudioStream

    @State private var adAudioVolume = Settings.adAudioVolume

    var body: some View
    {
        NavigationStack
        {
            Form
            {
                Section("Captions")
                {
                    Toggle("Closed Captioning", isOn: Binding(get: { model.captions }, set: { _ in model.toggleCaptions() }))

                    if model.captionTracks.count > 1
                    {
                        Picker("Caption Language", selection: Binding(get: { model.captionTracks.first { $0.selected }?.id ?? "" }, set: { id in choose(id) }))
                        {
                            ForEach(model.captionTracks, id: \.id)
                            { track in
                                Text(track.name).tag(track.id)
                            }
                        }
                    }
                }

                Section("Playback")
                {
                    Picker("Live Delay", selection: $liveDelay)
                    {
                        ForEach(Settings.liveDelays, id: \.seconds)
                        { choice in
                            Text(choice.label).tag(choice.seconds)
                        }
                    }
                }

                Section("Folder")
                {
                    HStack
                    {
                        Button("Browse...")
                        {
                            Task
                            {
                                if await MediaReel.askForPhotos()
                                {
                                    adMediaFolder = MediaReel.photosSource
                                }
                            }
                        }
                        .buttonStyle(.borderless)

                        Spacer()

                        Button("Clear")
                        {
                            adMediaFolder = nil
                        }
                        .buttonStyle(.borderless)
                    }

                    Toggle("Play Media Sound", isOn: $adMediaSound)
                }

                Section("Status")
                {
                    TimelineView(.periodic(from: .now, by: 1))
                    { _ in
                        ForEach(model.mediaStatus(), id: \.name)
                        { row in
                            LabeledContent(row.name, value: row.value)
                        }
                    }
                }

                Section("Music Track")
                {
                    LabeledContent("Stream")
                    {
                        TextField("", text: $adAudioStream)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }

                    Picker("Volume", selection: $adAudioVolume)
                    {
                        ForEach(SettingsScreen.volumes, id: \.self)
                        { level in
                            Text("\(Int((level * 100).rounded()))%").tag(level)
                        }
                    }
                }

                Section("During Ads")
                {
                    Toggle("Mute During Ads", isOn: $adMute)

                    Toggle("Show Ad Label", isOn: $adLabel)

                    Picker("", selection: $adPicture)
                    {
                        Text("Show Picture During Ads").tag(AdPicture.shown)

                        Text("Dim Picture During Ads").tag(AdPicture.dimmed)

                        Text("Show My Media During Ads").tag(AdPicture.media)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()

                    if adPicture == .dimmed
                    {
                        Picker("Dim Picture During Ads", selection: $adDimLevel)
                        {
                            ForEach(SettingsScreen.dimLevels, id: \.self)
                            { level in
                                Text("\(Int((level * 100).rounded()))%").tag(level)
                            }
                        }
                    }
                }

                Section("Ad Messages")
                {
                    Toggle("Show Title Over Media", isOn: $adTitle)

                    ForEach(adMessages, id: \.self)
                    { message in
                        HStack
                        {
                            Text(message)

                            Spacer()

                            Button("Remove")
                            {
                                adMessages.removeAll { $0 == message }
                            }
                            .buttonStyle(.borderless)
                        }
                    }

                    HStack
                    {
                        TextField("", text: $newMessage)

                        Button("Add")
                        {
                            let text = newMessage.trimmed

                            if !text.isEmpty && !adMessages.contains(text)
                            {
                                adMessages.append(text)
                            }

                            newMessage = ""
                        }
                        .buttonStyle(.borderless)
                    }
                }

                Section("Licenses")
                {
                    ForEach(License.all)
                    { license in
                        NavigationLink(license.name)
                        {
                            LicenseScreen(license: license)
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar
            {
                ToolbarItem(placement: .cancellationAction)
                {
                    Button
                    {
                        dismiss()
                    }
                    label:
                    {
                        Image(systemName: "xmark")
                    }
                }
            }
            #endif
        }
        #if os(tvOS)
        .background(Theme.panel.ignoresSafeArea())
        .presentationBackground(Theme.panel)
        #endif
        .onChange(of: liveDelay)
        { _, value in
            Settings.liveDelay = value
        }
        .onChange(of: adMediaFolder)
        { _, value in
            Settings.adMediaFolder = value

            adPicture = Settings.adPicture

            model.mediaFolderChanged()
        }
        .onChange(of: adMediaSound)
        { _, value in
            Settings.adMediaSound = value
        }
        .onChange(of: adAudioStream)
        { _, value in
            Settings.adAudioStream = value.trimmed
        }
        .onChange(of: adAudioVolume)
        { _, value in
            Settings.adAudioVolume = value
        }
        .onChange(of: adMute)
        { _, value in
            Settings.adMute = value
        }
        .onChange(of: adLabel)
        { _, value in
            Settings.adLabel = value
        }
        .onChange(of: adPicture)
        { _, value in
            Settings.adPicture = value
        }
        .onChange(of: adDimLevel)
        { _, value in
            Settings.adDimLevel = value
        }
        .onChange(of: adTitle)
        { _, value in
            Settings.adTitle = value
        }
        .onChange(of: adMessages)
        { _, value in
            Settings.adMessages = value
        }
    }

    private func choose(_ id: String)
    {
        if let track = model.captionTracks.first(where: { $0.id == id })
        {
            model.chooseCaption(track)
        }
    }
}
