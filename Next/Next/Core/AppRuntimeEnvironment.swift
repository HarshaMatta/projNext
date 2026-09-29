import Foundation

enum AppRuntimeEnvironment {
    static var isHostedUnitTest: Bool {
        let environment = ProcessInfo.processInfo.environment
        let arguments = ProcessInfo.processInfo.arguments
        return environment["XCTestConfigurationFilePath"] != nil
            && !arguments.contains("--qa-state")
    }
}
