import SwiftUI

#if canImport(UIKit)
import UIKit
import CoreHaptics
#elseif canImport(AppKit)
import AppKit
#endif

/// Shared, pre-warmed tactile feedback service. UIKit and AppKit feedback stays main-actor bound.
@MainActor
final class HapticFeedbackEngine {
    static let shared = HapticFeedbackEngine()

    #if canImport(UIKit)
    private let light = UIImpactFeedbackGenerator(style: .light)
    private let medium = UIImpactFeedbackGenerator(style: .medium)
    private let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private let selection = UISelectionFeedbackGenerator()
    private let notification = UINotificationFeedbackGenerator()
    private var engine: CHHapticEngine?
    #endif

    private init() { prepare() }

    func prepare() {
        #if canImport(UIKit)
        light.prepare(); medium.prepare(); rigid.prepare(); selection.prepare(); notification.prepare()
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics, engine == nil else { return }
        engine = try? CHHapticEngine()
        try? engine?.start()
        engine?.resetHandler = { [weak self] in
            Task { @MainActor in try? self?.engine?.start() }
        }
        #endif
    }

    func checkboxToggle() {
        #if canImport(UIKit)
        medium.impactOccurred(intensity: 0.85); medium.prepare()
        #elseif canImport(AppKit)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        #endif
    }

    func drawerLift() {
        #if canImport(UIKit)
        rigid.impactOccurred(intensity: 1); rigid.prepare()
        #elseif canImport(AppKit)
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        #endif
    }

    func composerExpansion() { lightImpact() }
    func swipeCommit() { lightImpact() }

    func selectionChanged() {
        #if canImport(UIKit)
        selection.selectionChanged(); selection.prepare()
        #elseif canImport(AppKit)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        #endif
    }

    func timelineSnap(intensity: Float = 0.55, sharpness: Float = 0.5) {
        #if canImport(UIKit)
        guard let engine, CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            selectionChanged(); return
        }
        let event = CHHapticEvent(eventType: .hapticTransient, parameters: [
            .init(parameterID: .hapticIntensity, value: min(max(intensity, 0), 1)),
            .init(parameterID: .hapticSharpness, value: min(max(sharpness, 0), 1))
        ], relativeTime: 0)
        do { try engine.makePlayer(with: CHHapticPattern(events: [event], parameters: [])).start(atTime: CHHapticTimeImmediate) }
        catch { selection.selectionChanged() }
        selection.prepare()
        #elseif canImport(AppKit)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        #endif
    }

    func proposalSuccess() {
        #if canImport(UIKit)
        notification.notificationOccurred(.success); notification.prepare()
        #elseif canImport(AppKit)
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        #endif
    }

    private func lightImpact() {
        #if canImport(UIKit)
        light.impactOccurred(intensity: 0.7); light.prepare()
        #elseif canImport(AppKit)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        #endif
    }
}
