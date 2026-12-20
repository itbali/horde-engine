import CoreGraphics
import Foundation

/// Итоговые статы игрока 2.0.1 (`Player`: maxHP, moveSpeed, armor, dodge, critChance,
/// critMultiplier). Собираются из апгрейдов Armory, класса и экипировки с сетами
/// (`PlayerStatsBuilder`), пересчитываются при смене экипировки.
struct PlayerStats {
    /// Неуязвимость после рывка, с
    static let dashInvulnerability: TimeInterval = 0.35
    /// Нижний предел отката рывка. Был 0,1 с — при откате короче неуязвимости рывки шли цепочкой и герой
    /// не получал урона вовсе (выносливость 5 + сапоги −25% + 3 «Быстрых рывка» давали 0,24 с; с сетом
    /// сапёра 18.12.2026 — 0,18 с). 0,5 с — заметно дольше неуязвимости; обычные сборки до него не доходят
    static let minDashCooldown: TimeInterval = 0.5
    var maxHP: Int = GameConfig.playerMaxHP
    /// Скорость, единиц мира/с
    var moveSpeed: CGFloat = GameConfig.playerMoveSpeed
    /// Броня: входящий урон ×100/(100+armor)
    var armor: CGFloat = 0
    /// Шанс полного уворота, 0…0.9
    var dodgeChance: CGFloat = 0
    var critChance: CGFloat = 0.15
    /// Бонус крита: урон ×(1 + critDamage)
    var critDamage: CGFloat = 0.5
    var damageMult: CGFloat = 1
    /// Задержка выстрела = база / fireRateMult
    var fireRateMult: CGFloat = 1
    /// Время перезарядки = база / reloadMult
    var reloadMult: CGFloat = 1
    var magazineMult: CGFloat = 1
    var projSpeedMult: CGFloat = 1
    var rangeMult: CGFloat = 1
    /// Множитель монет (Greed)
    var coinMult: CGFloat = 1
    /// Радиус притяжения пикапов, единиц мира
    var pickupRadius: CGFloat = 50 * EnemyType.worldScale
    /// Длительность статусов, которые вешает оружие игрока
    var statusDurationMult: CGFloat = 1
    /// Сокращение КД навыков, 0…0.75
    var cooldownReduction: CGFloat = 0
    /// Бонус урона турели и мины
    var minionDamage: CGFloat = 0
    /// Длительность турели (engineer ×1.5)
    var minionDurationMult: CGFloat = 1
    /// КД рывка, с
    var dashCooldown: TimeInterval = 2
    /// Дальность рывка, единиц мира
    var dashDistance: CGFloat = 100 * EnemyType.worldScale
    /// Реген HP в секунду (experimenter: 1 HP / 5 с)
    var hpRegenPerSecond: CGFloat = 0
    /// Сквозь сколько ещё врагов летят все снаряды (ветеран-солдат, усиление «Пробитие»)
    var extraPierce = 0
    /// Цепная молния у всех стволов (усиление «Искра»)
    var extraChain = 0
    /// «Последний рубеж» солдата: +30% урона ниже 30% здоровья
    var lastStand = false
    /// Множитель монет усиления «Золотая лихорадка» (идёт в `CoinMath`, а не в Greed)
    var coinPerkMult: CGFloat = 1
    /// «Жажда крови»: 1 HP за каждые 5 убийств
    var bloodlust = false
    /// Рывок оставляет мину
    var dashMine = false
}

enum PlayerStatsBuilder {
    /// Статы героя: апгрейды Арсенала, класс (бонусы и перки мастерства — из пакета), экипировка с сетами,
    /// развилки класса, престиж.
    static func build(playerClass: PlayerClass?,
                      upgrades: [String: Int] = ProgressionStore.data.upgradeLevels,
                      equipped: [GameItem] = InventoryStore.equipped,
                      prestige: Int = ProgressionStore.data.prestige,
                      classKills: [String: Int] = ProgressionStore.data.classKills,
                      specs: ItemStats? = nil) -> PlayerStats {
        // Сила апгрейда: уровень из сохранения × эффект за уровень из пакета (`content/upgrades.json`)
        func up(_ id: String) -> CGFloat { CGFloat(UpgradeDef.effect(id, level: upgrades[id] ?? 0)) }
        // Специализации класса (`ClassSpecs`; nil — выбранные в сохранении) складываются с экипировкой
        let e = EquipmentSets.totalStats(equipped: equipped, playerClassRaw: playerClass?.rawValue)
            + (specs ?? ClassSpecs.bonus(playerClass))
        var s = PlayerStats()

        var hp = 100 + up("vitality") + CGFloat(e.maxHp)
        var speed = 220 * (1 + up("agility")) + CGFloat(e.speed)
        var armor = CGFloat(e.armor)
        var speedClassMult: CGFloat = 1
        var magazineBonus: CGFloat = up("deep_pockets") + CGFloat(e.magazineSize)
        // Урон и скорострельность вещей (и сетов) — отдельный множитель поверх прокачки, а не прибавка к ней:
        // иначе «+7% урона» на Ballistics 20 давало +2% (замер 10.12.2026, DECISIONS.md)
        var damage = 1 + up("ballistics")
        var pickupClassMult: CGFloat = 1

        // Бонусы класса из пакета (`content/classes.json`, `passive`)
        if let passive = playerClass?.def.passive {
            hp += passive.maxHp
            armor += passive.armor
            damage += passive.damage
            magazineBonus += passive.magazine
            speedClassMult = passive.speedMult
            pickupClassMult = passive.pickupMult
            s.minionDurationMult = passive.minionDurationMult
            s.statusDurationMult = passive.statusDurationMult
            s.hpRegenPerSecond = passive.regen
        }

        speed *= speedClassMult
        s.maxHP = Int(hp.rounded())
        s.moveSpeed = speed * EnemyType.worldScale
        s.armor = max(0, armor)
        s.dodgeChance = min(0.9, up("dodge") + CGFloat(e.dodge))
        s.critChance = min(1, 0.15 + up("crit_chance") + CGFloat(e.critChance))
        s.critDamage = 0.5 + up("crit_damage") + CGFloat(e.critDamage)
        s.damageMult = damage * max(0.2, 1 + CGFloat(e.damage))
        s.fireRateMult = max(0.2, (1 + up("trigger_happy")) * (1 + CGFloat(e.fireRate)))
        s.reloadMult = max(0.2, 1 + up("sleight_hand") + CGFloat(e.reloadSpeed))
        s.magazineMult = 1 + magazineBonus
        s.coinMult = 1 + up("greed")
        s.pickupRadius = basePickupRadius * (1 + up("magnetism"))
            * (1 + CGFloat(e.pickupRange)) * pickupClassMult
        s.statusDurationMult *= 1 + CGFloat(e.statusEffectDuration)
        s.cooldownReduction = min(0.75, CGFloat(e.cooldownReduction))
        s.minionDamage = CGFloat(e.minionDamage)
        s.dashCooldown = max(PlayerStats.minDashCooldown, 2 * (1 - Double(up("endurance"))) * (1 + e.dashCooldown))

        // Престиж и мастерство класса (+доля урона за уровень, перки класса с их уровней; `rules.json`)
        s.damageMult *= CGFloat(Prestige.damageMultiplier(prestige))
        if let playerClass {
            let lvl = ClassMastery.level(kills: classKills[playerClass.rawValue] ?? 0)
            s.damageMult *= 1 + CGFloat(ClassMastery.damagePerLevel) * CGFloat(lvl)
            // Перки мастерства класса (`perks` в пакете): с уровня перка
            for perk in playerClass.def.perks where lvl >= perk.level { perk.effect.apply(to: &s) }
        }
        // Подбор — с потолком, после всех множителей
        s.pickupRadius = softCapPickup(s.pickupRadius)
        return s
    }

    /// Радиус подбора без прибавок
    static let basePickupRadius: CGFloat = 50 * EnemyType.worldScale

    /// Потолок подбора. Прокачка, вещи, класс и мастерство перемножаются: инженер с частью сета
    /// мародёра собирал всё с 400–600 единиц — с целого экрана, не сходя с места. До ×2 к базе —
    /// как есть, выше прибавка идёт на четверть, но не больше ×3 (≈200 единиц, меньше половины высоты кадра)
    static func softCapPickup(_ radius: CGFloat) -> CGFloat {
        let m = radius / basePickupRadius
        let capped = m <= 2 ? m : min(3, 2 + (m - 2) * 0.25)
        return basePickupRadius * capped
    }

    /// Монеты с учётом Greed: floor(n × (1 + 0.1·L))
    static func coinsWithGreed(_ amount: Int) -> Int {
        let greed = UpgradeDef.effect("greed", level: ProgressionStore.upgradeLevel("greed"))
        return Int(floor(Double(amount) * (1 + greed)))
    }
}
