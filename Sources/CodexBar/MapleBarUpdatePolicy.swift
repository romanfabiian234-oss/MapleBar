import CodexBarCore
import Foundation

/// An explicit, independently signed channel for local builds; previews remain ineligible.
enum MapleBarUpdatePolicy {
    static let feedURL = "https://raw.githubusercontent.com/romanfabiian234-oss/maplebar-updates/main/appcast.xml"
    static let upstreamKey = "AGCY8w5vHirVfGGDGc8Szc5iuOqupZSh9pMj/Qs67XI="

    static func permitsLocalUpdates(info: [String: Any], signatureIsValid: Bool) -> Bool {
        guard signatureIsValid,
              info["CFBundleIdentifier"] as? String == MapleBarIdentity.bundleID,
              info["MapleBarLocalUpdates"] as? Bool == true,
              info["SUFeedURL"] as? String == self.feedURL,
              info["SUVerifyUpdateBeforeExtraction"] as? Bool == true,
              info["SURequireSignedFeed"] as? Bool == true,
              info["SUSignedFeedFailureExpirationInterval"] as? Int == 0,
              let key = info["SUPublicEDKey"] as? String, key != upstreamKey,
              Data(base64Encoded: key)?.count == 32 else { return false }
        return true
    }
}
