import Foundation

struct AppGroupBookmarkMigration {
    static func migrateIfNeeded(
        standardDefaults: UserDefaults = .standard,
        appGroupDefaults: UserDefaults? = UserDefaults(suiteName: "group.com.matta.Next"),
        key: String = "Next.vaultBookmarkData"
    ) {
        if AppRuntimeEnvironment.isHostedUnitTest && standardDefaults == .standard { return }
        guard let groupDefaults = appGroupDefaults else { return }
        if let data = standardDefaults.data(forKey: key) {
            if groupDefaults.data(forKey: key) == nil {
                groupDefaults.set(data, forKey: key)
            }
            if groupDefaults.data(forKey: key) != nil {
                standardDefaults.removeObject(forKey: key)
            }
        }
    }
}
