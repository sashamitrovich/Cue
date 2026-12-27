import Foundation

/// Persists the prompter's tunable settings — everything in the Prompter
/// settings sheet — across launches. The script has its own store
/// (`ScriptStore`); session state (the reading cursor, whether a take is
/// running, manual mode) resets with each launch by design. Only preferences
/// live here.
struct PrompterSettingsStore {
    /// `CaseIterable` so `SettingsPersistenceTests` can assert that every key
    /// has a round-trip test — a setting that is added here but never read
    /// back in `TeleprompterState.init` forgets itself silently.
    enum Key: String, CaseIterable {
        case fontSize, mirror, textAlignment, cameraEnabled,
             textOpacity, cueLineFraction, sideMargin, cameraDimming,
             landscapeCueLineFraction, landscapeSideMargin,
             textPosition, landscapeTextPosition,
             targetWPM, countdownSeconds, showTiming, voiceCommandsEnabled,
             readTextFloor, recognitionLocale,
             cameraPosition
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Whether `key` has ever been written. A setting that defaults
    /// differently for an existing reader than for a fresh install needs to
    /// tell "never set" from "saved as the default".
    func contains(_ key: Key) -> Bool {
        defaults.object(forKey: key.rawValue) != nil
    }

    func double(_ key: Key, default value: Double) -> Double {
        defaults.object(forKey: key.rawValue) != nil ? defaults.double(forKey: key.rawValue) : value
    }

    func set(_ key: Key, _ value: Double) {
        defaults.set(value, forKey: key.rawValue)
    }

    func int(_ key: Key, default value: Int) -> Int {
        defaults.object(forKey: key.rawValue) != nil ? defaults.integer(forKey: key.rawValue) : value
    }

    func set(_ key: Key, _ value: Int) {
        defaults.set(value, forKey: key.rawValue)
    }

    func bool(_ key: Key, default value: Bool) -> Bool {
        defaults.object(forKey: key.rawValue) != nil ? defaults.bool(forKey: key.rawValue) : value
    }

    func set(_ key: Key, _ value: Bool) {
        defaults.set(value, forKey: key.rawValue)
    }

    func string(_ key: Key, default value: String) -> String {
        defaults.string(forKey: key.rawValue) ?? value
    }

    func set(_ key: Key, _ value: String) {
        defaults.set(value, forKey: key.rawValue)
    }
}
