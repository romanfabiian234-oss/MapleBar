import Foundation

/// Installation identity for the independently packaged MapleBar app.
/// The underlying CodexBar Swift modules stay named for source compatibility.
public enum MapleBarIdentity {
    public static let bundleID = "com.romanfabiian.maplebar"
    public static let displayName = "MapleBar"

    /// Only app-owned persistence. Codex and other providers retain their own data.
    public static func storageName(for bundleID: String?) -> String {
        self.matches(bundleID) ? "MapleBar" : "CodexBar"
    }

    public static var storageName: String {
        self.storageName(for: Bundle.main.bundleIdentifier)
    }

    public static var historyStorageName: String {
        self.isMapleBar ? "com.romanfabiian.maplebar" : "com.steipete.codexbar"
    }

    public static let cacheService = "com.romanfabiian.maplebar.cache"
    public static let keychainService = "com.romanfabiian.MapleBar"

    public static func matches(_ identifier: String?) -> Bool {
        identifier == self.bundleID || identifier == "\(self.bundleID).debug"
    }

    public static var isMapleBar: Bool {
        self.matches(Bundle.main.bundleIdentifier) ||
            ProcessInfo.processInfo.environment["MAPLEBAR_APP_CONTEXT"] == "1"
    }

    public static func configURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("maplebar", isDirectory: true)
            .appendingPathComponent("config.json")
    }
}
