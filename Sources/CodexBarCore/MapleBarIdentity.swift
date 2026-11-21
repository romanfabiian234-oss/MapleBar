import Foundation

/// Installation identity for the independently packaged MapleBar app.
/// The underlying CodexBar Swift modules stay named for source compatibility.
public enum MapleBarIdentity {
    public static let bundleID = "com.romanfabiian.maplebar"
    public static let displayName = "MapleBar"
    public static var commandName: String {
        self.isMapleBar ? "maplebar" : "codexbar"
    }

    public static var cliExecutableName: String {
        self.isMapleBar ? "MapleBarCLI" : "CodexBarCLI"
    }

    static var legacyStateDirectoryName: String {
        self.isMapleBar ? ".maplebar" : ".codexbar"
    }

    /// Only app-owned persistence. Codex and other providers retain their own data.
    public static func storageName(for bundleID: String?) -> String {
        self.matches(bundleID) ? "MapleBar" : "CodexBar"
    }

    public static var storageName: String {
        self.isMapleBar ? self.displayName : "CodexBar"
    }

    public static var historyStorageName: String {
        self.isMapleBar ? "com.romanfabiian.maplebar" : "com.steipete.codexbar"
    }

    public static var preferencesDomain: String {
        self.currentApplicationBundleID ?? self.historyStorageName
    }

    public static let cacheService = "com.romanfabiian.maplebar.cache"
    public static let keychainService = "com.romanfabiian.MapleBar"

    public static func matches(_ identifier: String?) -> Bool {
        self.applicationBundleID(for: identifier) != nil
    }

    static func applicationBundleID(for identifier: String?) -> String? {
        switch identifier {
        case self.bundleID, "\(self.bundleID).widget": self.bundleID
        case "\(self.bundleID).debug", "\(self.bundleID).debug.widget": "\(self.bundleID).debug"
        default: nil
        }
    }

    static let containingApp: Bundle? = {
        guard let executable = ExecutableLocation.runningURL(bundle: .main),
              let appURL = ExecutableLocation.appBundleURL(containing: executable),
              let bundle = Bundle(url: appURL),
              MapleBarIdentity.matches(bundle.bundleIdentifier)
        else { return nil }
        return bundle
    }()

    static var currentApplicationBundleID: String? {
        self.applicationBundleID(for: Bundle.main.bundleIdentifier) ??
            self.applicationBundleID(for: self.containingApp?.bundleIdentifier)
    }

    public static var isMapleBar: Bool {
        self.currentApplicationBundleID != nil || ProcessInfo.processInfo.environment["MAPLEBAR_APP_CONTEXT"] == "1"
    }

    public static func configURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("maplebar", isDirectory: true)
            .appendingPathComponent("config.json")
    }
}
