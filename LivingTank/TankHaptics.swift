import UIKit

/// Decides when the tank taps the phone: a soft tap for a bite, a lighter one for a birth.
/// Taps are rationed so a busy tank doesn't buzz constantly: at most one every 2 s, and a bite
/// can cut in ahead of a birth.
struct HapticPolicy {
    enum Tap: Equatable { case bite, birth }
    var minGap: TimeInterval = 2
    private var last: (time: TimeInterval, tap: Tap)?

    /// The tap to play now for what just happened, or nil to stay quiet.
    mutating func tap(bite: Bool, birth: Bool, at time: TimeInterval) -> Tap? {
        let wanted: Tap? = bite ? .bite : (birth ? .birth : nil)
        guard let wanted else { return nil }
        if let last, time - last.time < minGap {
            // Too soon after the last one, unless a bite interrupts a birth tap.
            guard wanted == .bite, last.tap == .birth else { return nil }
        }
        last = (time, wanted)
        return wanted
    }
}

final class TankHaptics {
    private var policy = HapticPolicy()
    private let soft = UIImpactFeedbackGenerator(style: .soft)
    private let medium = UIImpactFeedbackGenerator(style: .medium)
    /// The setting the in-app switch writes. On unless the user turned it off.
    static let settingKey = "tankHapticsOn"
    private var enabled: Bool {
        !ProcessInfo.processInfo.arguments.contains("-quiet")
            && (UserDefaults.standard.object(forKey: Self.settingKey) as? Bool ?? true)
    }

    func note(bite: Bool, birth: Bool, at time: TimeInterval) {
        guard enabled, let tap = policy.tap(bite: bite, birth: birth, at: time) else { return }
        switch tap {
        case .bite: medium.impactOccurred(intensity: 0.8)
        case .birth: soft.impactOccurred(intensity: 0.5)
        }
    }
}
