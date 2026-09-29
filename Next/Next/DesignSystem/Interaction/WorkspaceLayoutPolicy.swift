import SwiftUI

enum WorkspaceLayoutMode: String, Equatable, Sendable {
    case phone
    case tabletNarrow
    case tabletRegular
    case tabletWide
    case macCompact
    case macDesktop

    var usesDesktopWorkspace: Bool {
        self != .phone
    }

    var keepsSidebarVisible: Bool {
        switch self {
        case .tabletNarrow, .phone:
            false
        case .tabletRegular, .tabletWide, .macCompact, .macDesktop:
            true
        }
    }

    var keepsInspectorVisible: Bool {
        switch self {
        case .tabletWide, .macDesktop:
            true
        case .phone, .tabletNarrow, .tabletRegular, .macCompact:
            false
        }
    }

    var usesTouchMetrics: Bool {
        switch self {
        case .tabletNarrow, .tabletRegular, .tabletWide, .phone:
            true
        case .macCompact, .macDesktop:
            false
        }
    }
}

enum WorkspaceLayoutPlatform: Equatable, Sendable {
    case phone
    case tablet
    case mac
    case other
}

enum WorkspaceLayoutPolicy {
    static let narrowTabletUpperBound: CGFloat = 700
    static let wideTabletLowerBound: CGFloat = 1_100
    static let compactMacUpperBound: CGFloat = 1_100

    static func resolve(platform: WorkspaceLayoutPlatform, width: CGFloat) -> WorkspaceLayoutMode {
        switch platform {
        case .mac:
            guard width.isFinite, width > 0 else { return .macDesktop }
            return width < compactMacUpperBound ? .macCompact : .macDesktop
        case .phone, .other:
            return .phone
        case .tablet:
            guard width.isFinite, width > 0 else { return .tabletRegular }
            if width < narrowTabletUpperBound { return .tabletNarrow }
            if width >= wideTabletLowerBound { return .tabletWide }
            return .tabletRegular
        }
    }
}

private struct WorkspaceLayoutModeKey: EnvironmentKey {
    static let defaultValue: WorkspaceLayoutMode = {
        #if os(macOS)
        .macDesktop
        #else
        .phone
        #endif
    }()
}

extension EnvironmentValues {
    var workspaceLayoutMode: WorkspaceLayoutMode {
        get { self[WorkspaceLayoutModeKey.self] }
        set { self[WorkspaceLayoutModeKey.self] = newValue }
    }
}
