import SpriteKit

/// Статусы стартового набора (DECISIONS.md). Остальные нарисованные
/// (bleed, blind, ...) заведутся сюда же на этапе расширения контента.
enum StatusKind: String, CaseIterable {
    case burn, poison, slow, frozen, stun

    /// Контроль: мешает двигаться или стрелять
    var isControl: Bool { self == .slow || self == .frozen || self == .stun }

    /// Мировая иконка (над головой врага) из assets/buffs
    var iconName: String { rawValue }

    /// HUD-иконка для статусов на игроке: hd_-вариант, если нарисован
    var hudIconName: String {
        switch self {
        case .poison: return "hd_poison"
        default: return rawValue
        }
    }

    /// Урон в секунду для DoT-статусов
    var dps: CGFloat {
        switch self {
        case .burn: return 8
        case .poison: return 4
        default: return 0
        }
    }
}

/// Активный экземпляр статуса на сущности
struct StatusInstance {
    let kind: StatusKind
    var remaining: TimeInterval
    var tickAccumulator: TimeInterval = 0
}

/// Приёмник статусов: держит активные эффекты, тикает DoT,
/// отдаёт множитель скорости, рисует иконки над владельцем.
final class StatusEffectsComponent: Component {
    weak var entity: Entity?

    /// Боссы: статусы не действуют, но иконка мигает визуально (ТЗ)
    var isImmune = false
    /// Бафф «Unstoppable»: не действуют замедление, заморозка и оглушение (огонь и яд — действуют)
    var controlImmune = false
    /// Во сколько раз дольше держится статус: дождь гасит огонь, мороз затягивает замедление (`world.json` → `statuses`)
    var durationMult: [StatusKind: Double] = [:]
    /// Куда наносить тики DoT (ставит владелец)
    var onTickDamage: ((Int, StatusKind) -> Void)?
    /// Высота владельца — для позиции иконок над головой
    var iconAnchorY: CGFloat = 40
    /// Множитель DoT: у врагов 2.0.1 HP единицы, огонь/яд по ним — ~1.5 и ~0.7 урона в секунду
    var dotMultiplier: CGFloat = 1
    /// Иконки над головой (враги 2.0.1 вместо них меняют спрайт на _fire/_poison/…)
    var showsIcons = true
    private var pendingDoT: CGFloat = 0

    private(set) var active: [StatusKind: StatusInstance] = [:]
    private let iconsNode = SKNode()
    private let dotTickInterval: TimeInterval = 0.5

    /// 0 — обездвижен (frozen/stun), 0.5 — slow, 1 — норма
    var speedMultiplier: CGFloat {
        if active[.frozen] != nil || active[.stun] != nil { return 0 }
        if active[.slow] != nil { return 0.5 }
        return 1
    }

    /// Может ли владелец атаковать
    var canAct: Bool { active[.frozen] == nil && active[.stun] == nil }

    /// Снять замедление, заморозку и оглушение (получен «Unstoppable»)
    func clearControl() {
        let before = active.count
        for kind in StatusKind.allCases where kind.isControl { active.removeValue(forKey: kind) }
        if active.count != before { refreshIcons() }
    }

    /// Снять эти статусы (сгорели в реакции сочетания)
    func clear(_ kinds: [StatusKind]) {
        let before = active.count
        for kind in kinds { active.removeValue(forKey: kind) }
        if active.count != before { refreshIcons() }
    }

    /// Убрать иконки статусов (носитель умер)
    func hideIcons() { iconsNode.isHidden = true }

    func didAttach() {
        iconsNode.position = CGPoint(x: 0, y: iconAnchorY)
        iconsNode.zPosition = GameConfig.Z.effects
        entity?.addChild(iconsNode)
    }

    func apply(_ kind: StatusKind, duration: TimeInterval) {
        if isImmune || (controlImmune && kind.isControl) {
            flashImmuneIcon(kind)
            return
        }
        let duration = duration * (durationMult[kind] ?? 1)
        guard duration > 0 else { return }
        let isNew = active[kind] == nil
        var instance = active[kind] ?? StatusInstance(kind: kind, remaining: 0)
        instance.remaining = max(instance.remaining, duration)
        active[kind] = instance
        // Иконки перестраиваем только при смене набора статусов: продление
        // (ice_cannon бьёт каждым попаданием, облако — каждые 0.5с) их не меняет
        if isNew { refreshIcons() }
    }

    func update(deltaTime dt: TimeInterval) {
        guard !active.isEmpty else { return }
        var expired: [StatusKind] = []

        for (kind, var instance) in active {
            instance.remaining -= dt

            if kind.dps > 0 {
                instance.tickAccumulator += dt
                while instance.tickAccumulator >= dotTickInterval {
                    instance.tickAccumulator -= dotTickInterval
                    pendingDoT += kind.dps * dotMultiplier * CGFloat(dotTickInterval)
                    if pendingDoT >= 1 {
                        let whole = Int(pendingDoT)
                        pendingDoT -= CGFloat(whole)
                        onTickDamage?(whole, kind)
                    }
                }
            }

            if instance.remaining <= 0 {
                expired.append(kind)
            } else {
                active[kind] = instance
            }
        }

        if !expired.isEmpty {
            for kind in expired { active.removeValue(forKey: kind) }
            refreshIcons()
        }
    }

    /// Ряд иконок 18pt над головой владельца
    private func refreshIcons() {
        iconsNode.removeAllChildren()
        guard showsIcons else { return }
        let kinds = active.keys.sorted { $0.rawValue < $1.rawValue }
        let spacing: CGFloat = 20
        let startX = -spacing * CGFloat(kinds.count - 1) / 2
        for (index, kind) in kinds.enumerated() {
            let icon = SKSpriteNode(texture: AssetStore.texture(.buffs, kind.iconName))
            icon.size = CGSize(width: 18, height: 18)
            icon.position = CGPoint(x: startX + CGFloat(index) * spacing, y: 0)
            iconsNode.addChild(icon)
        }
    }

    /// Босс иммунен: иконка появляется и тает без эффекта
    private func flashImmuneIcon(_ kind: StatusKind) {
        let icon = SKSpriteNode(texture: AssetStore.texture(.buffs, kind.iconName))
        icon.size = CGSize(width: 22, height: 22)
        icon.position = CGPoint(x: 0, y: iconAnchorY)
        icon.zPosition = GameConfig.Z.effects
        entity?.addChild(icon)
        icon.run(.sequence([.group([.fadeOut(withDuration: 0.6), .moveBy(x: 0, y: 14, duration: 0.6)]), .removeFromParent()]))
    }
}
