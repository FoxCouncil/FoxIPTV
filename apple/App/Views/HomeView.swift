// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import SwiftUI

struct HomeView: View
{
    @EnvironmentObject private var core: TvCore

    @EnvironmentObject private var model: PlayerModel

    @EnvironmentObject private var router: AppRouter

    @State private var failureAnswered = false

    var body: some View
    {
        layout
            .alert("Fox IPTV", isPresented: Binding(get: { core.failure != nil && !failureAnswered }, set: { shown in failureAnswered = !shown }))
            {
                Button("Yes")
                {
                    model.switchProvider()
                }

                Button("No", role: .cancel)
                {
                }
            }
            message:
            {
                Text("\(core.currentService.title) could not load.\n\n\(core.failure ?? "")\n\nPick another provider?")
            }
    }

    private func key(_ press: KeyPress) -> KeyPress.Result
    {
        if let digit = press.characters.first, press.characters.count == 1, digit.isASCII, digit.isNumber
        {
            model.enterDigit(digit)

            return .handled
        }

        if press.key == .return
        {
            return model.confirmNumberEntry() ? .handled : .ignored
        }

        if press.key == .delete
        {
            return model.eraseDigit() ? .handled : .ignored
        }

        return .ignored
    }

    private func toggle(_ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View
    {
        Button(action: action)
        {
            if on
            {
                Label(title, systemImage: "checkmark")
            }
            else
            {
                Text(title)
            }
        }
    }

    #if os(tvOS)
    private static let moveGapSeconds: TimeInterval = 0.3

    private static let guideWidth: CGFloat = 820

    private static let optionsWidth: CGFloat = 640

    @State private var lastMove = Date.distantPast

    @State private var optionsShown = false

    private var layout: some View
    {
        ZStack
        {
            PlayerStage()
                .ignoresSafeArea()

            Button
            {
                if core.state == .running
                {
                    withAnimation
                    {
                        router.guideShown = true
                    }
                }
            }
            label:
            {
                Color.clear
            }
            .buttonStyle(SurfaceButtonStyle())
            .onKeyPress(action: key)
            .onMoveCommand(perform: move)
            .onPlayPauseCommand(perform: model.toggleMute)
            .contextMenu
            {
                Button("Channel Up")
                {
                    core.changeChannel(up: true)
                }

                Button("Channel Down")
                {
                    core.changeChannel(up: false)
                }

                toggle("Mute", model.muted, model.toggleMute)

                toggle("Closed Captioning", model.captions, model.toggleCaptions)

                Button("Settings")
                {
                    router.settingsShown = true
                }

                Button("Switch Provider...")
                {
                    model.switchProvider()
                }
            }
            .disabled(router.guideShown || optionsShown)
            .ignoresSafeArea()

            if model.osdShown && !router.guideShown && !optionsShown
            {
                InfoBar()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .allowsHitTesting(false)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if router.guideShown
            {
                VStack(spacing: 0)
                {
                    HStack
                    {
                        Text(core.currentService.title)
                            .font(.headline)

                        Spacer()

                        Button
                        {
                            optionsShown = true
                        }
                        label:
                        {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                    .padding(.horizontal, 40)
                    .padding(.top, 40)

                    ChannelList
                    { channel in
                        core.setChannel(channel)

                        withAnimation
                        {
                            router.guideShown = false
                        }
                    }
                }
                .frame(width: HomeView.guideWidth)
                .frame(maxHeight: .infinity)
                .background(Theme.panel)
                .frame(maxWidth: .infinity, alignment: .leading)
                .ignoresSafeArea()
                .disabled(optionsShown)
                .transition(.move(edge: .leading))
                .onExitCommand
                {
                    withAnimation
                    {
                        router.guideShown = false
                    }
                }
            }

            if optionsShown
            {
                VStack(alignment: .leading, spacing: 18)
                {
                    Text(core.currentChannel?.name ?? "Fox IPTV")
                        .font(.headline)
                        .lineLimit(1)
                        .padding(.bottom, 12)

                    option("Mute", model.muted, model.toggleMute)

                    option("Closed Captioning", model.captions, model.toggleCaptions)

                    option("Settings", false)
                    {
                        router.guideShown = false
                        router.settingsShown = true
                    }

                    option("Switch Provider...", false)
                    {
                        router.guideShown = false

                        model.switchProvider()
                    }

                    Spacer()
                }
                .padding(60)
                .frame(width: HomeView.optionsWidth)
                .frame(maxHeight: .infinity)
                .background(Theme.panel)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .ignoresSafeArea()
                .transition(.move(edge: .trailing))
                .onExitCommand
                {
                    withAnimation
                    {
                        optionsShown = false
                    }
                }
            }
        }
        .animation(.default, value: model.osdShown)
        .animation(.default, value: optionsShown)
        .fullScreenCover(isPresented: $router.settingsShown)
        {
            SettingsScreen()
        }
    }

    private func option(_ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View
    {
        Button
        {
            action()

            optionsShown = false
        }
        label:
        {
            HStack
            {
                Text(title)

                Spacer()

                if on
                {
                    Image(systemName: "checkmark")
                }
            }
        }
    }

    private func move(_ direction: MoveCommandDirection)
    {
        guard Date().timeIntervalSince(lastMove) > HomeView.moveGapSeconds else
        {
            return
        }

        lastMove = Date()

        if direction == .up || direction == .down
        {
            core.changeChannel(up: direction == .up)
        }
        else if core.state == .running
        {
            optionsShown = true
        }
    }
    #else
    private static let swipeDistance: CGFloat = 40

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @ViewBuilder
    private var layout: some View
    {
        if verticalSizeClass == .compact
        {
            stage(fullScreen: true)
                .ignoresSafeArea()
                .sheet(isPresented: $router.guideShown)
                {
                    NavigationStack
                    {
                        channels
                    }
                }
                .sheet(isPresented: $router.settingsShown)
                {
                    SettingsScreen()
                }
        }
        else if horizontalSizeClass == .regular
        {
            NavigationSplitView
            {
                channels
            }
            detail:
            {
                stage(fullScreen: true)
                    .ignoresSafeArea(edges: .bottom)
            }
            .sheet(isPresented: $router.settingsShown)
            {
                SettingsScreen()
            }
        }
        else
        {
            NavigationStack
            {
                VStack(spacing: 0)
                {
                    stage(fullScreen: false)
                        .aspectRatio(16.0 / 9.0, contentMode: .fit)

                    channels
                }
            }
            .sheet(isPresented: $router.settingsShown)
            {
                SettingsScreen()
            }
        }
    }

    private var channels: some View
    {
        ChannelList
        { channel in
            core.setChannel(channel)

            router.guideShown = false
        }
        .navigationTitle(core.currentService.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar
        {
            ToolbarItem(placement: .topBarTrailing)
            {
                Menu
                {
                    Button("Settings")
                    {
                        router.guideShown = false
                        router.settingsShown = true
                    }

                    Button("Switch Provider...")
                    {
                        router.guideShown = false

                        model.switchProvider()
                    }
                }
                label:
                {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
    }

    private func stage(fullScreen: Bool) -> some View
    {
        ZStack
        {
            PlayerStage()

            Color.clear
                .contentShape(Rectangle())
                .focusable()
                .onKeyPress(action: key)
                .onTapGesture
                {
                    model.showOsd()
                }
                .gesture(DragGesture(minimumDistance: HomeView.swipeDistance).onEnded
                { drag in
                    if abs(drag.translation.height) > abs(drag.translation.width)
                    {
                        core.changeChannel(up: drag.translation.height < 0)
                    }
                })

            if model.osdShown
            {
                VStack(spacing: 12)
                {
                    if fullScreen
                    {
                        InfoBar()
                            .allowsHitTesting(false)
                    }

                    HStack(spacing: 14)
                    {
                        control("chevron.down", "Channel Down")
                        {
                            core.changeChannel(up: false)
                        }

                        control("chevron.up", "Channel Up")
                        {
                            core.changeChannel(up: true)
                        }

                        Spacer()

                        control(model.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", "Mute", model.toggleMute)

                        control(model.captions ? "captions.bubble.fill" : "captions.bubble", "Closed Captioning", model.toggleCaptions)

                        if model.pictureInPictureSupported
                        {
                            control("pip.enter", "Picture in Picture", model.togglePictureInPicture)
                        }

                        if verticalSizeClass == .compact
                        {
                            control("list.bullet", "Guide")
                            {
                                router.guideShown = true
                            }
                        }

                        if fullScreen
                        {
                            control("gearshape.fill", "Settings")
                            {
                                router.settingsShown = true
                            }
                        }
                    }
                }
                .padding(fullScreen ? 20 : 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .transition(.opacity)
            }
        }
        .animation(.default, value: model.osdShown)
    }

    private func control(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View
    {
        Button(action: action)
        {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 44, height: 44)
                .background(.regularMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
    #endif
}

struct SurfaceButtonStyle: ButtonStyle
{
    func makeBody(configuration: Configuration) -> some View
    {
        configuration.label
    }
}
