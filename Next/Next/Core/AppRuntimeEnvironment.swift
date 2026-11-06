import Foundation

/// Hosted unit tests must never restore the app user's saved vault or migrate credentials.
nonisolated enum AppRuntimeEnvironment {
    static var isHostedUnitTest: Bool {
        isHostedUnitTest(environment: ProcessInfo.processInfo.environment)
    }

    static func isHostedUnitTest(environment: [String: String]) -> Bool {
        environment["XCTestConfigurationFilePath"] != nil
    }

    private static let testDefaultsSuite = "Next.hosted-tests.\(UUID().uuidString)"

    static var bookmarkDefaults: UserDefaults {
        if isHostedUnitTest {
            return UserDefaults(suiteName: testDefaultsSuite)!
        }
        return UserDefaults(suiteName: "group.com.matta.Next") ?? .standard
    }
}
