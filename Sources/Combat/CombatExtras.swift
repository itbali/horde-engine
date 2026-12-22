import CoreGraphics
import Foundation

/// Боевые эффекты усилений поверх `PlayerStats`: статусы и урон при попадании, взрывы убитых, шипы, щит. Отдельно от
/// статов: без них всё считается как раньше, а в `ShotSpec` едет nil. Складываются так: шансы, доли и шипы — суммой,
/// множители — произведением, длительность и радиус — наибольшие, «раз в N» — частотой (два «раз в 10» — раз в 5)
struct CombatExtras {
    struct Hit { var chance: Double; var duration: TimeInterval }

    var onHit: [StatusKind: Hit] = [:]
    var blastChance: Double = 0
    var blastRadius: CGFloat = 0
    var blastShare: CGFloat = 0
    /// Лечение за убийство, HP (сумма 1/N)
    var lifePerKill: Double = 0
    var versusStatus: [StatusKind: CGFloat] = [:]
    var lowHpDamageMult: CGFloat = 1
    var fullHpDamageMult: CGFloat = 1
    var bossDamageMult: CGFloat = 1
    var arcMult: CGFloat = 1
    var thorns = 0
    /// Рывок бьёт на пути: доля удара и радиус (`dashStrike`)
    var dashShare: CGFloat = 0
    var dashRadius: CGFloat = 0
    /// Множитель урона падающих деревьев (`crush` препятствий биома)
    var crushMult: CGFloat = 1
    /// Щитов в секунду (сумма 1/N)
    var shieldRate: Double = 0

    /// Щит снимает один удар и заряжается заново столько секунд; nil — щита нет
    var shieldEvery: TimeInterval? { shieldRate > 0 ? 1 / shieldRate : nil }
    /// Ниже этой доли здоровья действует `lowHpDamageMult` (как «Последний рубеж»)
    static let lowHP: CGFloat = 0.3

    /// `base` — перки мастерства класса (без потолков), `run` — усиления, сочетания и проклятия забега
    init(base: [StatEffect] = [], run: [StatEffect] = [], caps: PerkCaps? = nil) {
        for e in run { add(e) }
        if let caps { clamp(caps) }
        for e in base { add(e) }
    }

    private mutating func add(_ e: StatEffect) {
        for h in e.onHit {
            let was = onHit[h.kind] ?? Hit(chance: 0, duration: 0)
            onHit[h.kind] = Hit(chance: was.chance + h.chance, duration: max(was.duration, h.duration))
        }
        if let b = e.onKillBlast {
            blastChance += b.chance; blastRadius = max(blastRadius, b.radius); blastShare += b.damageShare
        }
        if e.lifeOnKillEvery > 0 { lifePerKill += 1 / Double(e.lifeOnKillEvery) }
        for (kind, mult) in e.versusStatus { versusStatus[kind, default: 1] *= mult }
        lowHpDamageMult *= e.lowHpDamageMult; fullHpDamageMult *= e.fullHpDamageMult; bossDamageMult *= e.bossDamageMult
        arcMult *= e.arcMult; crushMult *= e.crushMult
        if let d = e.dashStrike { dashShare += d.damageShare; dashRadius = max(dashRadius, d.radius) }
        thorns += e.thorns
        if e.shieldEvery > 0 { shieldRate += 1 / e.shieldEvery }
    }

    private mutating func clamp(_ caps: PerkCaps) {
        for kind in onHit.keys { onHit[kind]!.chance = caps.limit(onHit[kind]!.chance, "onHitChance") }
        blastChance = caps.limit(blastChance, "onKillBlastChance"); blastShare = caps.limit(blastShare, "onKillBlastShare")
        for kind in versusStatus.keys { versusStatus[kind] = caps.limit(versusStatus[kind]!, "versusStatus") }
        lowHpDamageMult = caps.limit(lowHpDamageMult, "lowHpDamageMult")
        fullHpDamageMult = caps.limit(fullHpDamageMult, "fullHpDamageMult")
        bossDamageMult = caps.limit(bossDamageMult, "bossDamageMult"); arcMult = caps.limit(arcMult, "arcMult")
        thorns = Int(caps.limit(Double(thorns), "thorns"))
        if lifePerKill > 0 { lifePerKill = 1 / caps.limit(1 / lifePerKill, "lifeOnKillEvery") }
        if shieldRate > 0 { shieldRate = 1 / caps.limit(1 / shieldRate, "shieldEvery") }
    }

    /// Меняет ли хоть что-то в самом попадании
    var changesHits: Bool { !onHit.isEmpty || !versusStatus.isEmpty || bossDamageMult != 1 }

    /// Урон попадания по этой цели: статусы на ней сейчас и надбавка по боссам
    func damage(_ amount: Int, to target: DamageableTarget) -> Int {
        var mult: CGFloat = target.isBossTarget ? bossDamageMult : 1
        for (kind, m) in versusStatus where target.hasStatus(kind) { mult *= m }
        return mult == 1 ? amount : max(1, Int((CGFloat(amount) * mult).rounded()))
    }

    /// Статусы от попадания (длительность — уже с `statusDurationMult` героя)
    func inflict(on target: DamageableTarget, durationMult: CGFloat) {
        for (kind, hit) in onHit where !target.isDeadTarget && Double.random(in: 0..<1) < hit.chance {
            target.receiveStatus(kind, duration: hit.duration * TimeInterval(durationMult))
        }
    }
}

/// Что снаряд или удар героя делает сверх урона (в `ShotSpec`; у турели и без эффектов — nil)
struct HitExtras {
    let combat: CombatExtras
    let durationMult: CGFloat
}

extension Optional where Wrapped == HitExtras {
    func damage(_ amount: Int, to target: DamageableTarget) -> Int { self?.combat.damage(amount, to: target) ?? amount }
    func inflict(on target: DamageableTarget) {
        guard let self else { return }
        self.combat.inflict(on: target, durationMult: self.durationMult)
    }
}
