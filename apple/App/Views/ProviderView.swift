// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import SwiftUI

struct ProviderView: View
{
    @EnvironmentObject private var core: TvCore

    @State private var selected = 0

    @State private var values: [String: String] = [:]

    @State private var message: String?

    private var service: Provider
    {
        return core.services[max(0, min(selected, core.services.count - 1))]
    }

    var body: some View
    {
        NavigationStack
        {
            Form
            {
                Section
                {
                    Picker("Provider", selection: $selected)
                    {
                        ForEach(0 ..< core.services.count, id: \.self)
                        { index in
                            Text(core.services[index].title).tag(index)
                        }
                    }

                    ForEach(service.fields, id: \.key)
                    { field in
                        input(field)
                    }
                }

                Section
                {
                    Button("Start", action: start)
                }
                footer:
                {
                    Text("Version: \(core.version)")
                }
            }
            .navigationTitle("Fox IPTV")
        }
        .alert("Fox IPTV", isPresented: Binding(get: { message != nil }, set: { shown in message = shown ? message : nil }))
        {
            Button("OK")
            {
            }
        }
        message:
        {
            Text(message ?? "")
        }
        .onAppear
        {
            selected = core.serviceSelected

            load()
        }
        .onChange(of: selected)
        { _, _ in
            load()
        }
    }

    @ViewBuilder
    private func input(_ field: ProviderField) -> some View
    {
        let text = Binding(get: { values[field.key] ?? "" }, set: { values[field.key] = $0 })

        if field.kind == .choice
        {
            let countries = Countries.isCountryList(field.choices)

            Picker(field.key, selection: text)
            {
                ForEach(field.choices, id: \.self)
                { choice in
                    if countries
                    {
                        Label
                        {
                            Text(Countries.name(choice))
                        }
                        icon:
                        {
                            FlagImage(code: choice)
                        }
                        .tag(choice)
                    }
                    else
                    {
                        Text(choice).tag(choice)
                    }
                }
            }
        }
        else
        {
            LabeledContent(field.key)
            {
                TextField("", text: text)
                    .keyboardType(field.kind == .url ? .URL : .default)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.trailing)
            }
        }
    }

    private func load()
    {
        let saved = Storage.fields(for: service.id)
        var loaded: [String: String] = [:]

        for field in service.fields
        {
            let kept = saved[field.key] ?? ""
            let usable = field.kind != .choice || field.choices.contains(kept)

            loaded[field.key] = !kept.isEmpty && usable ? kept : field.defaultValue ?? (field.kind == .choice ? field.choices.first ?? "" : "")
        }

        values = loaded
    }

    private func start()
    {
        let chosen = service
        var entered: [String: String] = [:]

        for field in chosen.fields
        {
            let text = (values[field.key] ?? "").trimmed

            if field.required && text.isEmpty && (field.defaultValue ?? "").isEmpty
            {
                message = "\(field.key) is required."

                return
            }

            if field.kind == .url && !text.isEmpty && !ProviderView.isFullAddress(text)
            {
                message = "\(field.key) must be a full URL, including http:// or https://."

                return
            }

            entered[field.key] = text.isEmpty ? field.defaultValue ?? "" : text
        }

        guard core.selectService(chosen.id) else
        {
            return
        }

        Storage.provider = chosen.id
        Storage.setFields(entered, for: chosen.id)

        chosen.data = entered

        Task
        {
            await core.start()
        }
    }

    private static func isFullAddress(_ text: String) -> Bool
    {
        guard !text.contains(" "), let url = Web.absolute(text), let host = url.host else
        {
            return false
        }

        return !host.isEmpty
    }
}
