import Foundation

extension Bundle {
    /// The version the app was built with, such as 0.4.1.
    var appVersion: String { infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown" }
}
