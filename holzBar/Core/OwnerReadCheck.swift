//
//  OwnerReadCheck.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// Whether what one owner answers about its items differs from what the last full read held of it,
/// so that the whole bar has to be read again.
///
/// An app that changes its own Accessibility elements can be asked alone. The bar is read again
/// only when its items differ: the others then move with them. The rules match the full read, and
/// where they cannot tell, they count a change.
///
/// - An answer that timed out is a change. The full read decides, and counts how often a last
///   answer has stood in for a timed-out one.
/// - A failed or empty answer of a concealed app is no change: the full read carries its last
///   answer too. An app without items that fails to answer has nothing that could have changed.
/// - Otherwise the items have to be equal in count, identifier, index, frame in whole points and
///   element. The element catches an item that was destroyed and created again at the same place.
nonisolated enum OwnerReadCheck {
    /// One item of an owner, as far as the comparison looks at it.
    nonisolated struct Item<Element> {
        let element: Element
        let identifier: String
        let index: Int
        let minX: Double
        let minY: Double
        let width: Double
        let height: Double
    }

    /// What an owner answered when asked for its items.
    nonisolated enum Answer<Element> {
        /// The items it lists.
        case items([Item<Element>])
        /// No answer, because it did not answer in time or for another reason.
        case failed(timedOut: Bool)
    }

    /// Whether the answer differs from the items of the last full read.
    ///
    /// - Parameters:
    ///   - previous: The owner's items at the last full read, `nil` when it was not read.
    ///   - answer: What it answers now.
    ///   - isConcealed: Whether its items are concealed, which may make it report none.
    ///   - sameElement: Whether two elements stand for the same item.
    static func hasChanged<Element>(
        previous: [Item<Element>]?,
        answer: Answer<Element>,
        isConcealed: Bool,
        sameElement: (Element, Element) -> Bool
    ) -> Bool {
        let previous = previous ?? []
        switch answer {
        case .failed(timedOut: true):
            return true
        case .failed(timedOut: false):
            return !previous.isEmpty && !isConcealed
        case .items(let items):
            if items.isEmpty, isConcealed {
                return false
            }
            guard items.count == previous.count else {
                return true
            }
            return zip(previous, items).contains { old, new in
                old.identifier != new.identifier
                    || old.index != new.index
                    || old.minX.rounded() != new.minX.rounded()
                    || old.minY.rounded() != new.minY.rounded()
                    || old.width.rounded() != new.width.rounded()
                    || old.height.rounded() != new.height.rounded()
                    || !sameElement(old.element, new.element)
            }
        }
    }
}

nonisolated extension OwnerReadCheck.Item: Sendable where Element: Sendable {}

nonisolated extension OwnerReadCheck.Answer: Sendable where Element: Sendable {}
