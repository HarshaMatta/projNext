// Standalone diagnostic; does not import Next or access its preferences/vault.
// Build: rtk proxy xcrun swiftc -parse-as-library Scripts/InspectorLayoutProbe.swift -o /tmp/NextLayoutProbe
// Debug: rtk proxy xcrun lldb /tmp/NextLayoutProbe
//   breakpoint set -n objc_exception_throw
//   run --once
// At an exception: expression -l objc -O -- (id)$arg1
//                 thread backtrace
// Omit --once to leave the probe open for manual resizing on the affected OS.
import AppKit
import SwiftUI

@MainActor
private final class ProbeState: ObservableObject {
    @Published var showsAI = false
    @Published var inspectorCollapsed = false
    @Published var columns: NavigationSplitViewVisibility = .all

    var inspectorPresented: Binding<Bool> {
        Binding(
            get: { !self.inspectorCollapsed && !self.showsAI },
            set: { self.inspectorCollapsed = !$0 }
        )
    }
}

private struct ProbeView: View {
    @ObservedObject var state: ProbeState
    @State private var text = ""

    var body: some View {
        GeometryReader { geometry in
            NavigationSplitView(columnVisibility: $state.columns) {
                List {
                    Button("Tasks") { state.showsAI = false }
                    Button("AI Chat") { state.showsAI = true }
                }
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 320)
            } detail: {
                VStack {
                    if state.showsAI {
                        Text("AI Chat")
                    } else {
                        Text("Tasks")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .inspector(isPresented: state.inspectorPresented) {
                    VStack {
                        Text("AI Inspector")
                        Spacer()
                        TextEditor(text: $text)
                            .frame(minHeight: 28, maxHeight: 60)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .inspectorColumnWidth(min: 280, ideal: 340, max: 480)
                }
            }
            .navigationSplitViewStyle(.balanced)
            .onChange(of: geometry.size.width < 1_100) { _, compact in
                if compact { state.inspectorCollapsed = true }
            }
            .toolbar {
                Button("Toggle Inspector") { state.inspectorCollapsed.toggle() }
                    .disabled(state.showsAI)
            }
        }
        .frame(minWidth: 840, minHeight: 560)
    }
}

@MainActor
private final class ProbeDelegate: NSObject, NSApplicationDelegate {
    private let state = ProbeState()
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        print("OS: \(ProcessInfo.processInfo.operatingSystemVersionString)")
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 1_180, height: 760),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = "Next — Isolated Inspector Probe"
        window.contentViewController = NSHostingController(rootView: ProbeView(state: state))
        self.window = window
        window.orderFront(nil)

        guard CommandLine.arguments.contains("--once") else { return }
        Task { @MainActor in
            await settle("initial inspector")
            window.setContentSize(NSSize(width: 1_000, height: 760))
            await settle("compact window")
            window.setContentSize(NSSize(width: 1_200, height: 760))
            state.inspectorCollapsed = false
            await settle("wide window with inspector")
            state.showsAI = true
            await settle("AI destination dismisses inspector")
            state.showsAI = false
            state.inspectorCollapsed = false
            await settle("tasks restore inspector")
            state.inspectorCollapsed = true
            await settle("explicit dismissal")
            window.close()
            await settle("closed window")
            print("PASS: bounded probe completed; this does not establish that Next's review crash is fixed.")
            NSApplication.shared.terminate(nil)
        }
    }

    private func settle(_ phase: String) async {
        print("PHASE: \(phase)")
        try? await Task.sleep(for: .milliseconds(500))
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !CommandLine.arguments.contains("--once")
    }
}

@main
private enum InspectorLayoutProbe {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let delegate = ProbeDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { application.run() }
    }
}
