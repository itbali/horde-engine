import SpriteKit

/// Монеты, добыча, сундуки и ящики
extension GameScene {
    /// Монеты: Greed × серия убийств × «Золотая лихорадка» × престиж, общий множитель с потолком (`CoinMath`)
    @discardableResult
    func addCoins(_ amount: Int, combo: Double = 1) -> Int {
        let value = credit(for: amount, combo: combo)
        runCoins += value
        pendingCoins += value
        ProgressionStore.data.coins += value
        return value
    }

    /// Сколько монет выйдет из `amount` прямо сейчас — и обещанию награды, и самой выдаче
    func credit(for amount: Int, combo: Double = 1) -> Int {
        CoinMath.coins(amount, greedLevel: hero.upgradeLevels["greed"] ?? 0,
                       combo: combo, perk: Double(player.stats.coinPerkMult),
                       prestige: hero.prestige)
    }

    // MARK: Дропы

    /// Монеты в упавшей монетке: случайно по `coins.drop` пакета, нет его — ровно `fixed`. Свой генератор здесь не нужен:
    /// добыча случайная и в задании дня
    func groundCoins(_ fixed: Int) -> Int {
        var rng = SystemRandomNumberGenerator()
        return coinDrop?.roll(fixed, using: &rng) ?? fixed
    }

    /// Добыча для стрелок у края экрана: экипировка (цвет редкости), сундуки с баффом и аптечки.
    /// Монеты и патроны не показываются — их на поздних волнах слишком много
    func lootMarkers() -> [(position: CGPoint, color: SKColor, mark: ColorMark)] {
        drops.compactMap { drop in
            switch drop.kind {
            case .item(let item):
                let c = item.rarity.color
                return (drop.position, SKColor(red: c.r, green: c.g, blue: c.b, alpha: 1), ColorMark(item.rarity))
            case .buffChest:
                return (drop.position, DialogOverlay.gold, .chest)
            case .medkit:
                return (drop.position, SKColor(red: 0.45, green: 1, blue: 0.5, alpha: 1), .heal)
            case .coin, .ammoBox:
                return nil
            }
        }
    }

    func addDrop(_ drop: DropEntity) {
        if isElsewhere(drop.position) { drop.position = player.position }
        if let dungeon { drop.position = dungeon.hold(drop.position, inset: 30) }
        // Не внутри препятствия и не в тупике: герой должен суметь подойти
        drop.position = LootSpot.find(near: drop.position, world: physicsWorld, area: dungeon?.arena.insetBy(dx: 30, dy: 30))
        worldNode.addChild(drop)
        drops.append(drop)
    }

    /// Сундук с баффом открывается там, где его подобрали: подпрыгивает, крышка откидывается,
    /// изнутри бьёт свет, вылетает значок баффа; потом сундук тает
    private func openChest(at point: CGPoint, buffIcon: String) {
        let closed = AssetStore.texture(.props, "buff_chest")
        let chest = SKSpriteNode(texture: closed, size: CGSize(width: 40, height: 40))
        chest.position = point
        chest.zPosition = GameConfig.Z.obstacles + 5
        worldNode.addChild(chest)
        let open = AssetStore.optionalTexture(subdirectory: "props", "buff_chest_open")
        chest.run(.sequence([
            .group([.moveBy(x: 0, y: 8, duration: 0.1), .scaleX(to: 0.9, y: 1.12, duration: 0.1)]),
            .group([.moveBy(x: 0, y: -8, duration: 0.1), .scale(to: 1, duration: 0.1)]),
            .run { [weak self] in
                guard let self else { return }
                if let open { chest.texture = open }
                let rays = SKSpriteNode(texture: MenuAmbience.dotTexture)
                rays.color = SKColor(red: 1, green: 0.85, blue: 0.4, alpha: 1)
                rays.colorBlendFactor = 1
                rays.blendMode = .add
                rays.size = CGSize(width: 30, height: 30)
                rays.position = CGPoint(x: 0, y: 6)
                chest.addChild(rays)
                rays.run(.group([.scale(to: 3, duration: 0.4), .sequence([.wait(forDuration: 0.15),
                                                                           .fadeOut(withDuration: 0.4)])]))
                if let texture = AssetStore.optionalTexture(subdirectory: "buffs", buffIcon) {
                    let icon = SKSpriteNode(texture: texture, size: CGSize(width: 22, height: 22))
                    icon.position = CGPoint(x: point.x, y: point.y + 10)
                    icon.zPosition = GameConfig.Z.effects
                    self.worldNode.addChild(icon)
                    let rise = SKAction.moveBy(x: 0, y: 34, duration: 0.6)
                    rise.timingMode = .easeOut
                    icon.run(.sequence([.group([rise, .scale(to: 1.3, duration: 0.6)]),
                                        .fadeOut(withDuration: 0.3), .removeFromParent()]))
                }
            },
            .wait(forDuration: 0.7),
            .fadeOut(withDuration: 0.35),
            .removeFromParent(),
        ]))
    }

    /// false — подобрать нельзя (рюкзак полон), предмет остаётся
    func apply(drop: DropEntity) -> Bool {
        switch drop.kind {
        case .coin(let value):
            let credited = addCoins(value, combo: drop.comboMultiplier)
            SFXManager.shared.play(.pickupCoin, volume: 0.6)
            // Монеты случайные — видно, сколько именно начислено
            floatText(coinDrop == nil ? L("+coin") : "+\(credited)", at: drop.position, color: SKColor(red: 0.35, green: 0.85, blue: 0.35, alpha: 1))
        case .medkit:
            player.heal(25)
            SFXManager.shared.play(.pickupItem, volume: 0.8)
            floatText(L("+%d HP", 25), at: player.position, color: SKColor(red: 0.4, green: 1, blue: 0.4, alpha: 1))
        case .ammoBox:
            #if DEBUG
            benchAmmoBoxes += 1
            #endif
            player.weapon.instantReload()
            SFXManager.shared.play(.pickupItem, volume: 0.8)
            applyAmmoDrop()
        case .buffChest:
            let buff = PlayerBuff.chestPool.randomElement()!
            player.grant(buff, duration: PlayerBuff.chestDuration)
            SFXManager.shared.play(.levelup, volume: 0.7)
            Haptics.light()
            hud.showToast(iconCategory: .buffs, iconName: buff.iconName, text: buff.title)
            openChest(at: drop.position, buffIcon: buff.iconName)
        case .item(let item):
            guard InventoryStore.add(item) else {
                if inventoryFullTextCooldown <= 0 {
                    floatText(L("INVENTORY FULL!"), at: player.position, color: DialogOverlay.red)
                    inventoryFullTextCooldown = 2
                }
                return false
            }
            SFXManager.shared.play(.pickupItem, volume: 0.9)
            Haptics.light()
            hud.showToast(iconCategory: .items, iconName: item.iconName, text: item.displayName)
        }
        return true
    }

    /// Припасы (ящик поддержки и `supply` из разбитых): аптечка, монеты или патроны — если они в этой игре падают
    func supply(coins: Int) -> DropEntity.Kind {
        var kinds: [DropEntity.Kind] = [.medkit, .coin(groundCoins(coins))]
        if ammoDrop?.gives != .nothing { kinds.append(.ammoBox) }
        return kinds.randomElement()!
    }

    /// Что ящик патронов даёт сверх перезарядки (`drops.ammo` пакета). Повтор продлевает, а не складывает
    private func applyAmmoDrop() {
        guard let rule = ammoDrop, let seconds = rule.seconds else { return }
        let text: String
        switch rule.gives {
        case .reload, .nothing: return
        case .buff:
            guard let buff = rule.buff.flatMap(PlayerBuff.init(rawValue:)) else { return }
            player.grant(buff, duration: seconds)
            text = rule.title.map { L($0) } ?? buff.shortTitle
        case .boost:
            text = L(rule.title ?? "")
            player.grant(PlayerEntity.Boost(damage: CGFloat(rule.damage ?? 1), attackSpeed: CGFloat(rule.attackSpeed ?? 1), title: text,
                                            icon: rule.icon ?? GameRules.Drops.Ammo.defaultIcon), duration: seconds)
        }
        // Строкой выше: монеты с того же врага подбираются в тот же миг не дальше 30 от героя, и надписи легли бы друг на друга
        floatText(text, at: CGPoint(x: player.position.x, y: player.position.y + GameConfig.playerHeight * 0.8), color: DialogOverlay.gold)
    }

    /// Лут разбитого ящика — таблица `drops.crate` пакета. Зомби-игра: TS DestructibleObject давал 20% вещь, 25% сундук
    /// баффа, 40% аптечка/патроны/монеты, 15% пусто; ящиков у нас больше, чем в TS, а рюкзак на 20 мест — вещь 10%,
    /// сундук 35%, и вещь без легендарных, как с врагов.
    func crateLoot(at point: CGPoint) {
        SFXManager.shared.play(.explosion, volume: 0.25)
        let crate = GameRules.current.drops.crate
        switch crate.drop(roll: Double.random(in: 0..<1), items: isOwnRun) {
        case "item":
            let item = ItemGenerator.random(allowed: Set(crate.itemRarities))
            addDrop(DropEntity(kind: .item(item), position: point))
        case "chest":
            addDrop(DropEntity(kind: .buffChest, position: point))
        case "supply":
            addDrop(DropEntity(kind: supply(coins: crate.coins), position: point))
        default:
            break
        }
    }
}
