import SwiftUI

extension Animation {
    /// Checkbox and reaction spring — response: 0.24s, damping: 0.68 — responsive with a slight bounce.
    static let appUnderdamped = Animation.spring(response: 0.24, dampingFraction: 0.68)

    /// Context-menu spring — response: 0.28s, damping: 0.80 — composed without noticeable overshoot.
    static let appCriticallyDamped = Animation.spring(response: 0.28, dampingFraction: 0.80)

    /// Grid-reordering and overlap-resizing spring — response: 0.35s, damping: 0.85 — calm and settling.
    static let appSoftStabilizing = Animation.spring(response: 0.35, dampingFraction: 0.85)

    /// Modal-sheet spring — response: 0.44s, damping: 0.90 — smooth and controlled for presentation or dismissal.
    static let appSheetSlideIn = Animation.spring(response: 0.44, dampingFraction: 0.90)

    /// Interactive-pan spring — response: 0.12s, damping: 0.88 — tightly tracks direct manipulation.
    static let appHighStiffness = Animation.spring(response: 0.12, dampingFraction: 0.88)
}
