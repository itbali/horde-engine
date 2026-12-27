import SpriteKit

/// Спутник героя (`companions.json`). В задании дня его нет: там у всех всё поровну
extension GameScene {
    func installCompanion() {
        guard isOwnRun, let (def, level) = Companions.current(ProgressionStore.data) else { return }
        setCompanion(def, level: level)
    }

    func setCompanion(_ def: CompanionDef?, level: Int = 1) {
        companion?.removeFromParent()
        companion = def.map { CompanionNode(def: $0, level: level) }
        guard let companion else { return }
        companion.join(player)
        worldNode.addChild(companion)
    }

    func updateCompanion(_ dt: TimeInterval) {
        companion?.tick(deltaTime: dt, player: player, targets: allTargets, drops: drops,
                        wants: { needs($0) }, take: { fetch($0) },
                        fire: { origin, angle, spec in launchProjectile(from: origin, angle: angle, spec: spec) })
    }

    /// Аптечку здоровому и патроны с полным магазином спутник не несёт: пусть полежат
    private func needs(_ drop: DropEntity) -> Bool {
        switch drop.kind {
        case .medkit: return player.hp < player.maxHP
        case .ammoBox where ammoDrop?.gives == .buff || ammoDrop?.gives == .boost: return true
        case .ammoBox: return player.weapon.type.def.melee == nil && player.weapon.ammo * 2 < player.weapon.effectiveMagazine
        case .coin, .item, .buffChest: return true
        }
    }

    private func fetch(_ drop: DropEntity) -> Bool {
        guard apply(drop: drop) else { return false }
        drops.removeAll { $0 === drop }
        drop.removeFromParent()
        return true
    }

    /// Убийства записаны в сохранение — спутник мог вырасти
    func companionGrew(to level: Int) {
        guard let companion else { return }
        companion.grow(to: level)
        hud.showToast(texture: CompanionNode.texture(companion.def), text: L("%@ grows up: level %d", L(companion.def.name), level))
    }

    /// Строка о спутнике для вкладки «Герой»
    var companionNote: RunNote? {
        guard let companion else { return nil }
        return RunNote(texture: CompanionNode.texture(companion.def), title: L(companion.def.name),
                       details: Companions.summary(companion.def, level: companion.level).joined(separator: " · "),
                       badge: "\(companion.level)/\(Companions.maxLevel)")
    }
}
