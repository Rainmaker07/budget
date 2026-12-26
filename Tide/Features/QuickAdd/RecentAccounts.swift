import CoreData

/// Remembers which accounts were picked last, so the account menus in the
/// transaction editor list those first. Stored per device.
enum RecentAccounts {
    private static let key = SettingsKey.recentAccounts
    private static let keep = 12

    private static var ids: [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    static func remember(_ account: Account?) {
        guard let account else { return }
        let id = account.objectID.uriRepresentation().absoluteString
        var list = ids.filter { $0 != id }
        list.insert(id, at: 0)
        UserDefaults.standard.set(Array(list.prefix(keep)), forKey: key)
    }

    /// Most recently used first; the rest keep their order.
    static func sorted(_ accounts: [Account]) -> [Account] {
        let order = ids
        func rank(_ account: Account) -> Int {
            order.firstIndex(of: account.objectID.uriRepresentation().absoluteString) ?? Int.max
        }
        return accounts.enumerated()
            .sorted { rank($0.element) != rank($1.element) ? rank($0.element) < rank($1.element) : $0.offset < $1.offset }
            .map(\.element)
    }
}
