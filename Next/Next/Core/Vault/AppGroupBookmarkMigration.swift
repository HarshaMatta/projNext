import Foundation

struct AppGroupBookmarkMigration {
    static func migrateIfNeeded(
        standardDefaults: UserDefaults = .standard,
        appGroupDefaults: UserDefaults? = UserDefaults(suiteName: "group.com.yourdomain.Next"),
        key: String = "Next.vaultBookmarkData"
    ) {
        guard let groupDefaults = appGroupDefaults else { return }
        if let data = standardDefaults.data(forKey: key) {
            if groupDefaults.data(forKey: key) == nil {
                groupDefaults.set(data, forKey: key)
            }
            standardDefaults.removeObject(forKey: key)
        }
    }
}
