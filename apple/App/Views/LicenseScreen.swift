// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import SwiftUI

struct LicenseScreen: View
{
    let license: License

    @State private var paragraphs: [String] = []

    var body: some View
    {
        ScrollView
        {
            LazyVStack(alignment: .leading, spacing: 16)
            {
                ForEach(Array(paragraphs.enumerated()), id: \.offset)
                { _, paragraph in
                    Text(paragraph)
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        #if os(tvOS)
                        .focusable()
                        #endif
                }
            }
            .padding()
        }
        .navigationTitle(license.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #else
        .background(Theme.panel.ignoresSafeArea())
        #endif
        .task
        {
            paragraphs = license.paragraphs
        }
    }
}
