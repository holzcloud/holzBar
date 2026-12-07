//
//  AnyInsettableShape.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

/// A type-erased insettable shape.
///
/// Nonisolated, like the shapes it wraps: the macOS 27 SDK requires a `Shape`
/// conformance that is not isolated to the main actor.
nonisolated struct AnyInsettableShape: InsettableShape {
    private let base: any InsettableShape

    /// Creates a type-erased insettable shape.
    init<S: InsettableShape>(_ shape: S) {
        self.base = shape
    }

    func path(in rect: CGRect) -> Path {
        base.path(in: rect)
    }

    func inset(by amount: CGFloat) -> AnyInsettableShape {
        AnyInsettableShape(base.inset(by: amount))
    }
}
