//
//  Helpers.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

// MARK: - With Mutable Copy

/// Invokes the given closure with a mutable copy of the given value.
@discardableResult
nonisolated func withMutableCopy<Value: Copyable, E: Error>(
    of value: Value,
    _ body: (inout Value) throws(E) -> Void
) throws(E) -> Value {
    var mutable = copy value
    try body(&mutable)
    return mutable
}
