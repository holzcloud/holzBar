//
//  IconResource.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

/// A type that produces a view representing an icon.
nonisolated enum IconResource: Hashable {
    /// A resource derived from a system symbol.
    case systemSymbol(_ name: String)

    /// A resource derived from an asset catalog.
    case assetCatalog(_ resource: ImageResource)

    /// The view produced by the resource.
    @MainActor @ViewBuilder
    var view: some View {
        image
            .resizable()
            .scaledToFit()
    }

    /// The image produced by the resource.
    @MainActor
    private var image: Image {
        switch self {
        case .systemSymbol(let name):
            Image(systemName: name)
        case .assetCatalog(let resource):
            Image(resource)
        }
    }
}
