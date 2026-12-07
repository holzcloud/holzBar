//
//  AcknowledgementsView.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

/// holzBar's license and notices, the code it is based on and the projects whose ideas it
/// follows (and linked packages, should there ever be one), shown as a sheet from the About
/// pane.
///
/// Nothing is fetched: `LICENSE`, `NOTICE` and any package license are bundled resources,
/// loaded only when their disclosure is expanded, and links open the browser only when clicked.
struct AcknowledgementsView: View {
    /// Whether the sheet opens with holzBar's license expanded.
    var showsLicense = false

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Text("Acknowledgements")
                .font(.title2)
                .fontWeight(.semibold)
                .padding(.top, 20)
                .padding(.bottom, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    holzBarGroup
                    adaptedCodeGroup
                    ideasGroup
                    // holzBar links no package; the group returns with the first one.
                    if !Acknowledgements.packages.isEmpty {
                        packagesGroup
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }

            Divider()

            HStack {
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 560)
        .frame(minHeight: 480, idealHeight: 560, maxHeight: 640)
    }

    @ViewBuilder
    private var holzBarGroup: some View {
        AcknowledgementsGroup(title: "holzBar") {
            Text("holzBar is free software, licensed under the \(Acknowledgements.gplLicense).")
                .fixedSize(horizontal: false, vertical: true)
            Text("holzBar comes with no warranty. You may redistribute it under the terms of the GNU General Public License, version 3.")
                .fixedSize(horizontal: false, vertical: true)
            BundledTextDisclosure(title: "License", resource: "LICENSE", isExpanded: showsLicense)
            BundledTextDisclosure(title: "Copyright notices", resource: "NOTICE")
        }
    }

    @ViewBuilder
    private var adaptedCodeGroup: some View {
        AcknowledgementsGroup(title: "Based on") {
            ForEach(Acknowledgements.adaptedCode) { acknowledgement in
                AcknowledgementRow(acknowledgement: acknowledgement)
            }
        }
    }

    @ViewBuilder
    private var ideasGroup: some View {
        AcknowledgementsGroup(title: "Ideas from") {
            ForEach(Acknowledgements.ideas) { acknowledgement in
                AcknowledgementRow(acknowledgement: acknowledgement)
            }
        }
    }

    @ViewBuilder
    private var packagesGroup: some View {
        AcknowledgementsGroup(title: "Open-source packages") {
            ForEach(Acknowledgements.packages) { acknowledgement in
                AcknowledgementRow(acknowledgement: acknowledgement)
            }
        }
    }
}

/// A titled group of the acknowledgements sheet.
private struct AcknowledgementsGroup<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            content
        }
    }
}

/// One project of the acknowledgements sheet, with its license text when it has one.
private struct AcknowledgementRow: View {
    let acknowledgement: Acknowledgement

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: acknowledgement.name)
                    .fontWeight(.semibold)
                if let version = acknowledgement.version {
                    Text(verbatim: version)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let url = URL(string: acknowledgement.repository) {
                    Link(acknowledgement.hasRepository ? "Repository" : "Website", destination: url)
                }
            }

            // Core is Foundation only, so the sentence is a catalog key looked up here.
            Text(LocalizedStringKey(acknowledgement.use))
                .fixedSize(horizontal: false, vertical: true)

            Text(verbatim: acknowledgement.license)
                .font(.callout)
                .foregroundStyle(.secondary)

            if let licenseFile = acknowledgement.licenseFile {
                BundledTextDisclosure(title: "License", resource: licenseFile, fileExtension: "txt")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quinary, in: HolzBarTheme.shape(HolzBarTheme.Radius.control))
    }
}

/// A disclosure that shows a text file of the app bundle, read when it is first expanded.
private struct BundledTextDisclosure: View {
    let title: LocalizedStringKey
    let resource: String
    var fileExtension: String?

    @State private var isExpanded: Bool
    @State private var paragraphs: [String] = []

    init(title: LocalizedStringKey, resource: String, fileExtension: String? = nil, isExpanded: Bool = false) {
        self.title = title
        self.resource = resource
        self.fileExtension = fileExtension
        self._isExpanded = State(initialValue: isExpanded)
    }

    var body: some View {
        DisclosureGroup(title, isExpanded: $isExpanded) {
            // One text per paragraph: the GPL is too long for a single text view.
            LazyVStack(alignment: .leading, spacing: HolzBarTheme.Spacing.xs) {
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(verbatim: paragraph)
                        .font(HolzBarTheme.Typography.monoMicro)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.top, 4)
        }
        .onChange(of: isExpanded, initial: true) { _, isExpanded in
            if isExpanded, paragraphs.isEmpty {
                paragraphs = loadText().components(separatedBy: "\n\n")
            }
        }
    }

    /// The bundled text, or a note that it is missing.
    private func loadText() -> String {
        guard
            let url = Bundle.main.url(forResource: resource, withExtension: fileExtension),
            let text = try? String(contentsOf: url, encoding: .utf8)
        else {
            return String(localized: "The license text is missing from this copy of holzBar.")
        }
        return text
    }
}
