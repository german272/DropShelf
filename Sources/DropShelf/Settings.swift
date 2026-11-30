import Foundation

enum Settings {
    private static let defaults = UserDefaults.standard

    static var shakeEnabled: Bool {
        get { defaults.object(forKey: "shakeEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "shakeEnabled") }
    }

    static var sensitivity: ShakeDetector.Sensitivity {
        get { ShakeDetector.Sensitivity(rawValue: defaults.integer(forKey: "shakeSensitivity")) ?? .normal }
        set { defaults.set(newValue.rawValue, forKey: "shakeSensitivity") }
    }

    /// Close a shelf automatically once all its items were dragged out (moved).
    static var closeWhenEmptied: Bool {
        get { defaults.object(forKey: "closeWhenEmptied") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "closeWhenEmptied") }
    }
}
