import Foundation

/// Кто или что ранило героя — для «что меня убило» на экране гибели
enum DamageOrigin: Hashable {
    case enemy(String)
    case boss(String)
    case status(StatusKind)

    static func of(_ entity: Entity?) -> DamageOrigin? {
        if let enemy = entity as? EnemyEntity { return .enemy(enemy.type.rawValue) }
        if let boss = entity as? BossEntity { return .boss(boss.type.rawValue) }
        return nil
    }

    var title: String {
        switch self {
        case .enemy(let id): return (EnemyType(rawValue: id)?.def.name).map { L($0) } ?? id
        case .boss(let id): return BossType(rawValue: id)?.title ?? id
        case .status(let kind): return kind.title
        }
    }

    /// Совет пакета против этого врага или босса (`deathTip`)
    var ownTip: String? {
        switch self {
        case .enemy(let id): return (EnemyType(rawValue: id)?.def.deathTip).map { L($0) }
        case .boss(let id): return (BossType(rawValue: id)?.def.deathTip).map { L($0) }
        case .status: return nil
        }
    }
}

/// Урон последних секунд: кто добил, кто нанёс больше всего и что с этим делать
struct DamageLog {
    /// Вид удара — от него совет
    enum Kind { case melee, projectile, explosion, overTime }

    struct Hit {
        let time: TimeInterval
        let amount: Int
        let kind: Kind
        let origin: DamageOrigin?
    }

    /// Сколько секунд помним
    static let window: TimeInterval = 10

    private(set) var hits: [Hit] = []

    mutating func add(_ amount: Int, kind: Kind, origin: DamageOrigin?, at time: TimeInterval) {
        hits.append(Hit(time: time, amount: amount, kind: kind, origin: origin))
        hits.removeAll { time - $0.time > Self.window }
    }

    mutating func reset() { hits.removeAll() }

    /// Итог для экрана гибели; nil — урона не было (сдался из DEV-панели)
    var report: DeathReport? {
        guard let last = hits.last else { return nil }
        var totals: [(origin: DamageOrigin, amount: Int)] = []
        for hit in hits {
            guard let origin = hit.origin else { continue }
            if let i = totals.firstIndex(where: { $0.origin == origin }) { totals[i].amount += hit.amount } else { totals.append((origin, hit.amount)) }
        }
        totals.sort { $0.amount > $1.amount }
        var byKind: [Kind: Int] = [:]
        for hit in hits { byKind[hit.kind, default: 0] += hit.amount }
        // Совет — против того, что ранило сильнее всего; поровну — против добившего
        let worst = byKind.values.max() ?? 0
        let kind = byKind[last.kind] == worst ? last.kind : (byKind.first { $0.value == worst }?.key ?? last.kind)
        return DeathReport(killer: last.origin, amount: last.amount, top: Array(totals.prefix(3)), kind: kind)
    }
}

struct DeathReport {
    let killer: DamageOrigin?
    /// Последний удар
    let amount: Int
    /// Кто нанёс больше всего за последние секунды
    let top: [(origin: DamageOrigin, amount: Int)]
    let kind: DamageLog.Kind

    /// Строка «кто добил»; nil — неизвестно
    var killerLine: String? { killer.map { L("Killed by: %@ (−%d)", $0.title, amount) } }

    /// «Последние секунды: A −62 · B −40»; один и тот же враг, что добил, — не повторяем
    var topLine: String? {
        guard top.count > 1 || top.first.map({ $0.amount > amount }) == true else { return nil }
        return L("Last %d seconds: %@", Int(DamageLog.window), top.map { "\($0.origin.title) −\($0.amount)" }.joined(separator: " · "))
    }

    var tip: String {
        if let own = killer?.ownTip { return own }
        switch kind {
        case .melee: return L("Tip: do not get surrounded, dash through a gap")
        case .projectile: return L("Tip: shots fly straight, step sideways")
        case .explosion: return L("Tip: leave the mark on the ground before the blast")
        case .overTime: return L("Tip: fire and poison keep hurting, leave the puddle at once")
        }
    }
}
