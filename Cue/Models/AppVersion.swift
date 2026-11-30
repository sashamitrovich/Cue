import Foundation

/// The version line shown at the end of the help sheet (#37), so someone
/// reporting a problem can say which build they have.
///
/// Not localized on purpose: a name and two numbers read the same in every
/// language, so there is no string for the catalogs to carry.
enum AppVersion {
    /// "On Cue 1.8.1 (5)"; without a build number "On Cue 1.8.1"; without a
    /// version just "On Cue". Empty values count as missing.
    static func text(info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        func value(_ key: String) -> String? {
            guard let s = info?[key] as? String, !s.isEmpty else { return nil }
            return s
        }
        guard let version = value("CFBundleShortVersionString") else { return "On Cue" }
        guard let build = value("CFBundleVersion") else { return "On Cue \(version)" }
        return "On Cue \(version) (\(build))"
    }
}
