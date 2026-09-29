#if DEBUG && os(macOS)
import AppKit
import SwiftUI

/// Opt-in tracing only. No ObservableObject or layout-driven state publication.
@objc(NextLayoutTrace)
nonisolated final class NextLayoutTrace: NSObject, @unchecked Sendable {
    enum Variant: String { case baseline, noInspector = "no-inspector", staticInspector = "static-inspector", staticMode = "static-mode" }
    private static let shared = NextLayoutTrace()
    private let lock = NSLock()
    private var events: [String] = []
    private var sequence = 0
    static let enabled = ProcessInfo.processInfo.arguments.contains("--qa-layout-trace")
    static let variant: Variant = {
        let args = ProcessInfo.processInfo.arguments
        guard enabled, let i = args.firstIndex(of: "--qa-layout-variant"), args.indices.contains(i + 1) else { return .baseline }
        return Variant(rawValue: args[i + 1]) ?? .baseline
    }()

    static func record(_ event: String) {
        guard enabled else { return }
        shared.lock.lock()
        shared.sequence += 1
        let line = "[NextLayout \(shared.sequence) uptime=\(ProcessInfo.processInfo.systemUptime) variant=\(variant.rawValue)] \(event)\n"
        shared.events.append(line)
        if shared.events.count > 512 { shared.events.removeFirst() }
        shared.lock.unlock()
        // Capture stderr in LLDB's terminal transcript; retain the last 512 events in memory.
        FileHandle.standardError.write(Data(line.utf8))
    }

    @objc static func recentEvents() -> String {
        // A debugger may stop another thread while it owns the lock. Never wait there.
        guard shared.lock.try() else { return "Trace lock busy; use the stderr transcript." }
        defer { shared.lock.unlock() }
        return shared.events.joined()
    }
}
#endif

import SwiftUI

extension View {
    /// Release always uses the native inspector. Variants are selected once at launch.
    @ViewBuilder
    func diagnosticInspector<Inspector: View>(isPresented: Binding<Bool>, @ViewBuilder content: () -> Inspector) -> some View {
        #if DEBUG && os(macOS)
        if NextLayoutTrace.variant == .noInspector {
            self
        } else if NextLayoutTrace.variant == .staticInspector {
            self.inspector(isPresented: isPresented) {
                Text("Static diagnostic inspector")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .inspectorColumnWidth(min: DesktopAppRootView.inspectorMinimumWidth,
                                          ideal: DesktopAppRootView.inspectorIdealWidth,
                                          max: DesktopAppRootView.inspectorMaximumWidth)
            }
        } else {
            self.inspector(isPresented: isPresented, content: content)
        }
        #else
        self.inspector(isPresented: isPresented, content: content)
        #endif
    }
}
