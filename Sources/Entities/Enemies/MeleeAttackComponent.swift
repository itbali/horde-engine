import SpriteKit

/// Контактная атака по игроку: удар с кулдауном при входе в радиус.
/// Элементальные враги вдобавок накладывают статус (DECISIONS.md).
/// Для exploder — единственный удар с самоподрывом.
final class MeleeAttackComponent: Component {
    weak var entity: Entity?
    weak var target: PlayerEntity?

    let damage: Int
    let range: CGFloat
    let cooldown: TimeInterval
    let explodesOnAttack: Bool
    /// Статус, накладываемый на игрока при ударе (элементальный вариант)
    let inflicts: (kind: StatusKind, duration: TimeInterval)?
    /// Шанс наложить статус за удар
    let inflictChance: Double

    private var timeSinceAttack: TimeInterval = .infinity
    /// Удар состоялся — для анимации атаки
    var onAttack: (() -> Void)?

    init(target: PlayerEntity,
         damage: Int,
         range: CGFloat,
         cooldown: TimeInterval,
         explodesOnAttack: Bool,
         inflicts: (kind: StatusKind, duration: TimeInterval)? = nil,
         inflictChance: Double = 1) {
        self.target = target
        self.damage = damage
        self.range = range
        self.cooldown = cooldown
        self.explodesOnAttack = explodesOnAttack
        self.inflicts = inflicts
        self.inflictChance = inflictChance
    }

    func update(deltaTime dt: TimeInterval) {
        timeSinceAttack += dt
        guard
            let entity, let target, target.hp > 0,
            timeSinceAttack >= cooldown,
            entity.component(ofType: StatusEffectsComponent.self)?.canAct ?? true
        else { return }

        // Мёртвые не кусаются, землерой под землёй — тоже (бьёт, когда вылезает)
        if let enemy = entity as? EnemyEntity, enemy.isDead || enemy.isBurrowed { return }
        if let boss = entity as? BossEntity, boss.isDead { return }

        let dx = target.position.x - entity.position.x
        let dy = target.position.y - entity.position.y
        guard dx * dx + dy * dy <= range * range else {
            if !hitObjective() { hitBarricade() }
            return
        }

        timeSinceAttack = 0
        onAttack?()
        // Удар подрывника — это его взрыв: не уворачивается
        let landed = target.takeDamage(damage, source: explodesOnAttack ? .explosion : .melee, by: .of(entity))
        // «Шипы» усилений: ударивший вплотную получает в ответ
        if landed, target.extras.thorns > 0 {
            (entity as? DamageableTarget)?.receiveDamage(target.extras.thorns, isCrit: false)
        }
        if let inflicts, Double.random(in: 0..<1) < inflictChance {
            target.statuses.apply(inflicts.kind, duration: inflicts.duration)
        }

        if explodesOnAttack, let enemy = entity as? EnemyEntity {
            enemy.explode()
        }
    }

    /// Налётчик дошёл до точки или повозки встречи — бьёт её; остальные враги — только если задели по дороге к герою
    private func hitObjective() -> Bool {
        guard let entity, let objective = Siege.objective, !objective.isBroken else { return false }
        let raids = entity.component(ofType: ChaseComponent.self)?.target === objective
        guard objective.distance(to: entity.position) <= (raids ? range : range * 0.4) else { return false }
        timeSinceAttack = 0
        onAttack?()
        objective.receiveHit(damage)
        if explodesOnAttack { (entity as? EnemyEntity)?.explode() }
        return true
    }

    /// Упёрся в баррикаду инженера (`BarricadeEffect`) — бьёт её тем же ударом; подрывник подрывается о неё.
    /// Касание — край тела ближе радиуса тела врага (круг 0.28 роста ≈ половина дальности удара) с запасом
    private func hitBarricade() {
        guard let entity, !BarricadeEffect.active.isEmpty else { return }
        if let enemy = entity as? EnemyEntity, enemy.type.stats.isEthereal { return }
        let reach = range * 0.5 + 10
        guard let wall = BarricadeEffect.active.first(where: { !$0.isBroken && $0.distance(to: entity.position) <= reach })
        else { return }
        timeSinceAttack = 0
        onAttack?()
        wall.receiveHit(damage)
        if let enemy = entity as? EnemyEntity {
            if explodesOnAttack {
                enemy.explode()
            } else {
                // Остаётся грызть: иначе физика сдвигала врага вдоль стенки и он обходил её, почти не тронув
                // (замер 52-й волны: 55 урона за 90 с из ~900 прочности). Боссы не задерживаются
                enemy.holdStill(for: cooldown + 0.05)
            }
        }
    }
}
