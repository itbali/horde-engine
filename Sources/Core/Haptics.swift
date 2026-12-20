import UIKit

/// Тактильная отдача; выключается в настройках.
enum Haptics {
    private static let lightGenerator = UIImpactFeedbackGenerator(style: .light)
    private static let mediumGenerator = UIImpactFeedbackGenerator(style: .medium)
    private static let heavyGenerator = UIImpactFeedbackGenerator(style: .heavy)
    private static let notificationGenerator = UINotificationFeedbackGenerator()

    static func light() {
        guard MetaStore.hapticsEnabled else { return }
        lightGenerator.impactOccurred()
    }

    static func medium() {
        guard MetaStore.hapticsEnabled else { return }
        mediumGenerator.impactOccurred()
    }

    static func heavy() {
        guard MetaStore.hapticsEnabled else { return }
        heavyGenerator.impactOccurred()
    }

    /// Удар заданной силы 0…1 (тяжёлый генератор)
    static func impact(_ intensity: CGFloat) {
        guard MetaStore.hapticsEnabled, intensity > 0 else { return }
        heavyGenerator.impactOccurred(intensity: min(1, intensity))
    }

    /// Гул: несколько затухающих ударов (удар босса о землю, выход босса)
    static func rumble(pulses: Int, interval: TimeInterval, start: CGFloat) {
        guard MetaStore.hapticsEnabled else { return }
        for k in 0..<pulses {
            let strength = start * (1 - CGFloat(k) / CGFloat(max(1, pulses)))
            DispatchQueue.main.asyncAfter(deadline: .now() + interval * Double(k)) { impact(strength) }
        }
    }

    /// Лёгкий щелчок-предупреждение (босс начал замах)
    static func tick() {
        guard MetaStore.hapticsEnabled else { return }
        lightGenerator.impactOccurred(intensity: 0.6)
    }

    static func success() {
        guard MetaStore.hapticsEnabled else { return }
        notificationGenerator.notificationOccurred(.success)
    }
}
