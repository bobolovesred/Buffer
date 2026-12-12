import Foundation

/// Настройки в UserDefaults.
enum Preferences {
    private static let defaults = UserDefaults.standard

    static var historyLimit: Int {
        get {
            let value = defaults.integer(forKey: "historyLimit")
            return value > 0 ? value : 200
        }
        set { defaults.set(newValue, forKey: "historyLimit") }
    }

    static var ignoredBundleIDs: [String] {
        get { defaults.stringArray(forKey: "ignoredBundleIDs") ?? [] }
        set { defaults.set(newValue, forKey: "ignoredBundleIDs") }
    }

    static func isIgnored(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return ignoredBundleIDs.contains(bundleID)
    }

    static var isPaused: Bool {
        get { defaults.bool(forKey: "isPaused") }
        set { defaults.set(newValue, forKey: "isPaused") }
    }
}
