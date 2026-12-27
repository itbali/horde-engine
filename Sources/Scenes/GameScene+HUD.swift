import SpriteKit

/// Экран забега: HUD, метка цели, подсказки первого забега, всплывающие тексты
extension GameScene {
    /// HUD и место джойстика — по настройкам «Удобства»
    func installHUD() {
        comfortVersion = MetaStore.comfortVersion
        hintsVersion = -1
        // Джойстик в покое: центр ~67 pt от края и ~77 pt от низа (IMG_0313); для левши — у правого края
        let left = MetaStore.isOn(.leftHand)
        let x = size.width / 2 - (left ? viewInsets.right : viewInsets.left) - 67
        joystick.restPosition = CGPoint(x: left ? x : -x, y: -size.height / 2 + 77)
        hud?.removeFromParent()
        hud = HUDNode(sceneSize: size, insets: viewInsets)
        hud.onPause = { [weak self] in self?.presentPause() }
        hud.onBackpack = { [weak self] in self?.presentInventory() }
        hud.dashButton.onDash = { [weak self] in self?.dash() }
        cameraNode.addChild(hud)
    }

    /// «Удобство» поменяли в паузе — HUD собирается заново, с тем же боем
    func reloadHUD() {
        guard comfortVersion != MetaStore.comfortVersion else { return }
        installHUD()
        hud.installAbilities(abilitySlots)
        refreshSkillCounts()
        hud.installWeaponSlots(weaponLoadout)
        hud.setCurrentWeaponSlot(weaponIndex)
        if let boss = bosses.first(where: { !$0.type.isMini }) { hud.showBoss(name: boss.type.title) }
        #if DEBUG
        devHUDButton = nil
        refreshDevHUDButton()
        #endif
    }

    func updateAimMarker() {
        guard MetaStore.aimMarker, state == .playing, let target = player.weapon.currentTarget, !target.isDeadTarget else {
            aimMarker?.isHidden = true
            return
        }
        let marker = aimMarker ?? makeAimMarker()
        marker.isHidden = false
        marker.position = target.targetPosition
        let side = max(26, min(90, target.bodyRadius * 2.2))
        marker.setScale(side / 40)
    }

    private func makeAimMarker() -> SKNode {
        let node = SKNode()
        node.zPosition = GameConfig.Z.effects - 1
        // Пульс — на вложенном узле: масштаб самого узла ставится каждый кадр по размеру цели
        let pulse = SKNode()
        node.addChild(pulse)
        let color = SKColor(red: 1, green: 0.35, blue: 0.25, alpha: 0.9)
        // Четыре уголка рамки 40×40: пиксельно, без кольца (кольцо читалось как метка атаки)
        for (sx, sy) in [(-1, -1), (-1, 1), (1, -1), (1, 1)] as [(CGFloat, CGFloat)] {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: sx * 20, y: sy * 10))
            path.addLine(to: CGPoint(x: sx * 20, y: sy * 20))
            path.addLine(to: CGPoint(x: sx * 10, y: sy * 20))
            let corner = SKShapeNode(path: path)
            corner.strokeColor = color
            corner.lineWidth = 3
            corner.lineCap = .square
            pulse.addChild(corner)
        }
        pulse.run(.repeatForever(.sequence([.scale(by: 1.12, duration: 0.35), .scale(by: 1 / 1.12, duration: 0.35)])))
        worldNode.addChild(node)
        aimMarker = node
        return node
    }

    func refreshHUD() {
        hud.update(hp: player.hp, maxHP: player.maxHP, elapsed: elapsed, kills: kills,
                   coins: purse)
        if let d = dungeon {
            hud.setCounter(d.def.floorTitle(d.floor), killed: max(0, d.spawned - enemies.count), total: d.plan.enemies)
        } else {
            hud.setWave(waves.wave, killed: waves.hostilesKilled, total: waves.total)
        }
        hud.updateAmmo(player.weapon.ammo, magazine: player.weapon.effectiveMagazine,
                       reloading: player.weapon.isReloading, progress: player.weapon.reloadProgress,
                       endless: player.weapon.type.def.melee != nil)
        hud.dashButton.setCooldown(remaining: dashCooldownRemaining, total: player.stats.dashCooldown)
        refreshInputHints()
        // Миникарта и стрелки — по вкладке SCREEN настроек
        hud.minimap.isHidden = !MetaStore.isOn(.minimap)
        if !hud.minimap.isHidden {
            hud.minimap.update(time: elapsed, center: player.position,
                               enemies: enemies.map(\.position), bosses: bosses.map(\.position), marks: encounterMarkers.map(\.position))
        }
        let zoom = cameraZoom
        let center = cameraNode.position
        func offset(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - center.x) / zoom, y: (p.y - center.y) / zoom) }
        if MetaStore.isOn(.enemyArrows) {
            let enemyPoints = enemies.lazy.map(\.position) + bosses.map(\.position)
            hud.updateArrows(offsets: enemyPoints.map(offset))
        } else {
            hud.updateArrows(offsets: [])
        }
        // К встрече стрелка есть всегда и первой: без неё задачу за краем экрана не найти
        let marked = encounterMarkers
        hud.updateLootArrows((marked + (MetaStore.isOn(.lootArrows) ? lootMarkers() : [])).map { (offset($0.position), $0.color, $0.mark) },
                             pinned: marked.count)
        hud.isUnderTitle = false
        hud.isChoosing = dungeon?.isCleared == true
        let task = taskLine
        hud.setTask(task?.text, icon: task?.icon, urgent: task?.urgent ?? false)

        let statusKinds = player.statuses.active.keys.sorted { $0.rawValue < $1.rawValue }
        var buffs: [String] = []
        if player.adrenalineRemaining > 0 { buffs.append("hd_adrenaline") }
        if player.shoutRemaining > 0 { buffs.append("hd_unstoppable") }
        for buff in PlayerBuff.allCases where buff != .adrenaline && player.has(buff) && !buffs.contains(buff.iconName) {
            buffs.append(buff.iconName)
        }
        // Кончающиеся (< 2 с) баффы мигают в HUD
        var expiring: Set<String> = []
        if player.adrenalineRemaining > 0, player.adrenalineRemaining < 2 { expiring.insert("hd_adrenaline") }
        if player.shoutRemaining > 0, player.shoutRemaining < 2 { expiring.insert("hd_unstoppable") }
        for buff in PlayerBuff.allCases where buff != .adrenaline && player.has(buff) && player.remaining(buff) < 2 {
            expiring.insert(buff.iconName)
        }
        if let boost = player.boost, !buffs.contains(boost.icon) {
            buffs.append(boost.icon)
            if player.boostRemaining < 2 { expiring.insert(boost.icon) }
        }
        for (kind, instance) in player.statuses.active where instance.remaining < 1.5 { expiring.insert(kind.hudIconName) }
        hud.updatePlayerStatuses(statusKinds, extraBuffs: buffs, expiring: expiring, field: fieldIcons)

        if let boss = bosses.first(where: { !$0.type.isMini }) {
            hud.updateBoss(fraction: CGFloat(boss.hp) / CGFloat(boss.maxHP))
        }
    }

    func cameraVisibleRect() -> CGRect {
        let zoom = cameraZoom
        return CGRect(x: cameraNode.position.x - size.width * zoom / 2,
                      y: cameraNode.position.y - size.height * zoom / 2,
                      width: size.width * zoom, height: size.height * zoom)
    }

    // MARK: Туториал (первый забег)

    func startTutorialIfNeeded() {
        guard !ProgressionStore.data.tutorialComplete else { return }
        #if DEBUG
        if Self.shotsMode { return }
        #endif
        tutorialStage = 1
        showTutorialText(L("Drag anywhere to move"))
    }

    func updateTutorial() {
        guard tutorialStage == 1, moveInput != .zero else { return }
        tutorialStage = 2
        showTutorialText(L("Shooting is automatic · skills on the right"))
        run(.sequence([.wait(forDuration: 5), .run { [weak self] in
            self?.tutorialLabel?.run(.sequence([.fadeOut(withDuration: 0.5), .removeFromParent()]))
            self?.tutorialLabel = nil
            self?.tutorialStage = 0
            ProgressionStore.data.tutorialComplete = true
        }]))
    }

    private func showTutorialText(_ text: String) {
        tutorialLabel?.removeFromParent()
        let label = SKLabelNode(fontNamed: Skin.boldFont)
        label.text = text
        label.fontSize = 15 * MetaStore.textScale
        label.fontColor = .white
        label.fit(width: size.width - 80)
        TextPlate.attach(to: label)
        label.position = CGPoint(x: 0, y: -size.height / 4)
        label.zPosition = GameConfig.Z.hud + 5
        cameraNode.addChild(label)
        label.run(.repeatForever(.sequence([.fadeAlpha(to: 0.45, duration: 0.8), .fadeAlpha(to: 1, duration: 0.8)])))
        tutorialLabel = label
    }

    // MARK: Всплывающие тексты

    func floatText(_ text: String, at point: CGPoint, color: SKColor) {
        let label = SKLabelNode(fontNamed: Skin.boldFont)
        label.text = text
        label.fontSize = 22 * MetaStore.textScale
        label.fontColor = color
        // Предупреждения («INVENTORY FULL!», «No Grenade!») — на плашке, мелочь — с тенью.
        // «DODGE!» частый (прокачанный уворот — на каждом ударе), плашки громоздились бы над героем
        if text.hasSuffix("!"), text != L("DODGE!") {
            label.fontSize = 18 * MetaStore.textScale
            TextPlate.attach(to: label, padding: CGSize(width: 28, height: 14))
        } else {
            TextPlate.addShadow(to: label)
        }
        label.position = CGPoint(x: point.x, y: point.y + GameConfig.playerHeight * 0.7)
        label.zPosition = GameConfig.Z.effects + 5
        worldNode.addChild(label)
        label.run(.sequence([
            .group([.moveBy(x: 0, y: 45, duration: 0.8), .sequence([.wait(forDuration: 0.4), .fadeOut(withDuration: 0.4)])]),
            .removeFromParent(),
        ]))
    }

    func showDodge() {
        guard dodgeTextCooldown <= 0 else { return }
        dodgeTextCooldown = 0.5
        floatText(L("DODGE!"), at: player.position, color: SKColor(red: 0.5, green: 0.85, blue: 1, alpha: 1))
    }
}
