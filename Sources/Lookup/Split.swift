import AppKit

// Split view: two tabs of one window shown at once, side by side or stacked (⌘\, ⇧⌘\). The half the
// reader is in holds the selected tab; `ReaderWindowController.splitPartner` is the other half's tab.

/// Where the two halves and the divider between them go in the page area. Pure, so it's checked
/// without a window.
struct SplitLayout: Equatable, Sendable {
    /// Top and bottom instead of left and right.
    var stacked: Bool
    /// The first (left or top) half's share of the room, 0…1.
    var ratio: CGFloat

    static let dividerThickness: CGFloat = 4
    /// Each half keeps at least this much width (side by side) or height (stacked) when there's room.
    static let minWidth: CGFloat = 200
    static let minHeight: CGFloat = 120

    var minHalf: CGFloat { stacked ? Self.minHeight : Self.minWidth }

    /// The first half, the divider, the second half. The page area's y axis points down (top half first).
    func frames(in area: NSRect) -> (first: NSRect, divider: NSRect, second: NSRect) {
        let total = stacked ? area.height : area.width
        let room = max(0, total - Self.dividerThickness)
        var first = (room * min(max(ratio, 0), 1)).rounded()
        if room >= 2 * minHalf {
            first = min(max(first, minHalf), room - minHalf)
        } else {
            first = (room / 2).rounded(.down)   // too small for both minimums: share it equally
        }
        let second = room - first
        if stacked {
            return (NSRect(x: area.minX, y: area.minY, width: area.width, height: first),
                    NSRect(x: area.minX, y: area.minY + first, width: area.width, height: Self.dividerThickness),
                    NSRect(x: area.minX, y: area.minY + first + Self.dividerThickness, width: area.width, height: second))
        }
        return (NSRect(x: area.minX, y: area.minY, width: first, height: area.height),
                NSRect(x: area.minX + first, y: area.minY, width: Self.dividerThickness, height: area.height),
                NSRect(x: area.minX + first + Self.dividerThickness, y: area.minY, width: second, height: area.height))
    }

    /// Whether a scroll event begins a scroll (and so moves to the half under the pointer): a mouse wheel
    /// step, or a trackpad gesture's first event. The rest of a gesture, and momentum still coasting after a
    /// flick, don't count, so focus can't be dragged across by accident.
    static func startsGesture(phase: NSEvent.Phase, momentumPhase: NSEvent.Phase) -> Bool {
        momentumPhase.isEmpty && (phase == .began || phase.isEmpty)
    }

    /// The ratio that puts the divider at `position` (x side by side, y stacked) in `area`, kept so both
    /// halves stay at least `minHalf` when they can.
    func ratio(forDividerAt position: CGFloat, in area: NSRect) -> CGFloat {
        let total = stacked ? area.height : area.width
        let room = max(1, total - Self.dividerThickness)
        let offset = position - (stacked ? area.minY : area.minX)
        guard room >= 2 * minHalf else { return 0.5 }
        return min(max(offset, minHalf), room - minHalf) / room
    }
}
