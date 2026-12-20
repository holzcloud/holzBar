//
//  HubOverviewView.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

/// The Notch hub's Overview: the cards of the modules that offer one in four columns, or, when
/// no module does, an empty state with a button to Settings.
///
/// While a new menu bar app waits for an answer and the Shelf is not used, its question is the
/// first row. The Overview is as tall as its rows and the question card; the hub grows to them.
struct HubOverviewView: View {
    let model: NotchHubModel
    let host: any HubHost

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let tiles = model.tiles
        let source = model.newAppQuestionSource
        let hasQuestion = source?.hubQuestions.isEmpty == false
        if tiles.isEmpty, !hasQuestion {
            emptyState
        } else {
            VStack(spacing: HolzBarTheme.Hub.tileGap) {
                if hasQuestion, let source {
                    HubNewAppCardView(source: source)
                        .transition(.opacity)
                }
                if tiles.isEmpty {
                    emptyState
                } else {
                    HubTileGrid(tiles: tiles)
                }
            }
            .animation(HolzBarTheme.Motion.resolved(HolzBarTheme.Motion.smooth, reduceMotion: reduceMotion), value: hasQuestion)
        }
    }

    private var emptyState: some View {
        EmptyState(
            systemImage: "capsule.tophalf.filled",
            title: Text("No modules yet"),
            message: Text("Switch on modules in Settings and they appear here."),
            actionTitle: "Open Settings"
        ) {
            host.openSettings(for: NotchHubController.moduleID)
        }
    }
}

/// Tiles in the hub's four columns: the Overview's grid, and the body of a module that shows only
/// tiles.
struct HubTileGrid: View {
    let tiles: [(id: String, tile: HubTile)]

    private var columns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: HolzBarTheme.Hub.tileGap, alignment: .top),
            count: HolzBarTheme.Hub.columns
        )
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: HolzBarTheme.Hub.tileGap) {
            ForEach(tiles, id: \.id) { entry in
                HubWidget(tile: entry.tile)
            }
        }
    }
}
