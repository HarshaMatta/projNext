import SwiftUI

#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

enum PaperMotion {
    static let interactive = Animation.spring(response: 0.28, dampingFraction: 0.78)
    static let snap = Animation.spring(response: 0.32, dampingFraction: 0.82)
    static let drawerLift = Animation.spring(response: 0.38, dampingFraction: 0.72)
    static let cascade = Animation.spring(response: 0.42, dampingFraction: 0.85)
    static let reducedMotionCrossDissolve = Animation.easeInOut(duration: 0.15)

    static func animation(_ animation: Animation, reduceMotion: Bool) -> Animation? {
        reduceMotion ? reducedMotionCrossDissolve : animation
    }

    static func transition(_ transition: AnyTransition, reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : transition
    }

    static func perform(
        _ animation: Animation,
        reduceMotion: Bool,
        _ updates: () -> Void
    ) {
        if reduceMotion {
            withAnimation(reducedMotionCrossDissolve, updates)
        } else {
            withAnimation(animation, updates)
        }
    }

    static var systemReduceMotionEnabled: Bool {
        #if canImport(AppKit)
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #elseif canImport(UIKit)
        UIAccessibility.isReduceMotionEnabled
        #else
        false
        #endif
    }
}
