import Foundation

nonisolated final class UserDefaultsBookmarkResolver: BookmarkResolving {
    private let defaults: UserDefaults
    private let storageKey: String
    private let lock = NSLock()
    private var _cachedURL: URL?

    init(
        defaults: UserDefaults = UserDefaults(suiteName: "group.com.yourdomain.Next") ?? .standard,
        storageKey: String = "Next.vaultBookmarkData"
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
    }

    func resolvedVaultURL() throws -> URL {
        // Return the cached URL if available (avoids repeated kernel-level bookmark resolution)
        lock.lock()
        if let cached = _cachedURL {
            lock.unlock()
            return cached
        }
        lock.unlock()

        guard let bookmarkData = defaults.data(forKey: storageKey) else {
            throw VaultBookmarkError.missingBookmark
        }

        var isStale = false
        let url = try URL(
            resolvingBookmarkData: bookmarkData,
            options: bookmarkResolutionOptions,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )

        guard !isStale else {
            throw VaultBookmarkError.staleBookmark
        }

        lock.lock()
        _cachedURL = url
        lock.unlock()

        return url
    }

    /// Call when the vault is re-linked so the next operation re-resolves from bookmark data.
    func invalidateCache() {
        lock.lock()
        _cachedURL = nil
        lock.unlock()
    }

    private var bookmarkResolutionOptions: URL.BookmarkResolutionOptions {
        #if os(macOS)
        [.withSecurityScope, .withoutUI]
        #else
        []
        #endif
    }
}
