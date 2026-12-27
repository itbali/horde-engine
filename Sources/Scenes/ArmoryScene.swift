import SpriteKit

/// Armory 2.0.1 (`ArmoryScene`), вёрстка снята с IMG_0316–0318 (932×430 pt):
/// шапка — «◄», плашка «ARMORY» с монетами, вкладки WEAPONS / UPGRADES / SKILLS,
/// выбор волны «< Wave N >» и GO; ниже — прокручиваемый список карточек
/// main_menu/weapon_card в две колонки. Зелёная рамка — в лоадауте / MAXED.
final class ArmoryScene: SKScene, FocusHost {

    /// CLASS (18.12.2026) — прокачка навыка класса и развилки специализации (`ClassProgress.swift`)
    /// COMPANION — только если в пакете есть спутники (`companions.json`)
    private enum Tab: Int { case weapons, upgrades, skills, classTab, companions }

    private var tab: Tab = .weapons
    /// Отладка: вкладка при открытии (`-demoArmory upgrades`)
    var initialTab = "weapons"
    private var selectedWave = 1
    /// Волна, которую выбрать при входе (после смерти — волна смерти)
    var preselectWave: Int?
    /// Всё, кроме фона и окон: в портрете iPad увеличено по ширине экрана
    /// (`ScreenLayout`), внутри — координаты iPhone на холсте `canvas`
    private let content = SKNode()
    private var canvas: CGSize = .zero
    private let header = SKNode()
    private let listCrop = SKCropNode()
    /// Затемнение у краёв списка: видно, что карточки продолжаются ниже/выше
    private let bottomFade = SKSpriteNode()
    private let topFade = SKSpriteNode()
    private let moreArrow = SKLabelNode(fontNamed: Skin.boldFont)
    private let list = SKNode()
    private var listViewport: CGRect = .zero
    private var listHeight: CGFloat = 0
    private var scrollOffset: CGFloat = 0
    private var hitAreas: [(frame: CGRect, action: () -> Void)] = []
    private var tabButtons: [GameButton] = []
    private let coinsLabel = SKLabelNode(fontNamed: Skin.boldFont)
    private let waveLabel = SKLabelNode(fontNamed: Skin.font)
    private let loadoutLabel = SKLabelNode(fontNamed: Skin.font)
    private var overlay: SKNode?

    // Касания списка
    private var touchStart: CGPoint = .zero
    private var lastY: CGFloat = 0
    private var didScroll = false
    private var velocity: CGFloat = 0
    private var dragging = false
    // Автоповтор стрелок волны (`waveHoldDirection`, `waveHoldTimer`)
    private var waveHoldDirection = 0
    private var waveHoldTimer: TimeInterval = 0
    private var lastUpdate: TimeInterval = 0

    private static let red = Skin.color("armory.red", SKColor(red: 1, green: 0.13, blue: 0.13, alpha: 1))
    private static let green = Skin.color("armory.green", SKColor(red: 0.2, green: 0.95, blue: 0.2, alpha: 1))
    /// Второстепенный текст карточек. В 2.0.1 — 0.62, на тёмно-серых карточках почти не читался
    private static let grey = Skin.ink(0.8, alpha: 1)
    private static let purple = Skin.color("armory.purple", SKColor(red: 0.72, green: 0.5, blue: 1, alpha: 1))

    override func didMove(to view: SKView) {
        Telemetry.screen("armory")
        backgroundColor = .black
        MusicManager.shared.play(.menu)
        let data = ProgressionStore.data
        selectedWave = max(1, min(data.lastSelectedWave, data.maxWaveReached))
        if data.lastSelectedWave <= 1 { selectedWave = data.maxWaveReached }
        // После смерти — волна, на которой погиб (даже если это первая)
        if let preselectWave { selectedWave = max(1, min(preselectWave, data.maxWaveReached)) }

        // iPad (портрет) — свой фон armory_bg_ipad, как в 2.0.1 (`isIPad`, `bgScale`)
        let portrait = ScreenLayout.isPortrait(size)
        let bgTexture = AssetStore.texture(.mainMenu, portrait ? "armory_bg_ipad" : "armory_bg")
        let bg = SKSpriteNode(texture: bgTexture)
        let scale = max(size.width / bgTexture.size().width, size.height / bgTexture.size().height)
        bg.size = CGSize(width: bgTexture.size().width * scale, height: bgTexture.size().height * scale)
        bg.position = CGPoint(x: size.width / 2, y: size.height / 2)
        bg.zPosition = -10
        addChild(bg)
        MenuAmbience.add(to: self, size: size)

        // Шапка и две колонки карточек занимают ~800 pt из 932 — в портрете растягиваем их на ширину
        let contentScale = ScreenLayout.scale(size, designWidth: 860)
        canvas = ScreenLayout.virtualSize(size, scale: contentScale)
        content.setScale(contentScale)
        addChild(content)

        tab = ["weapons": .weapons, "upgrades": .upgrades, "skills": .skills, "class": .classTab, "companions": .companions][initialTab] ?? .weapons
        if tab == .companions, Companions.all.isEmpty { tab = .weapons }
        content.addChild(header)
        header.zPosition = 10
        buildHeader()

        // Список: от 60 pt сверху до низа экрана (в 2.0.1 на iPhone — до 412 pt, IMG_0316). Обрез на 412
        // давал резкую границу, и не было понятно, что список продолжается; теперь нижние карточки
        // уходят под затемнение у края экрана. Подпись лоадаута навыков лежит поверх затемнения
        let top = p(0, 60).y, bottom: CGFloat = 0
        listViewport = CGRect(x: 0, y: bottom, width: canvas.width, height: top - bottom)
        let mask = SKSpriteNode(color: .white, size: listViewport.size)
        mask.position = CGPoint(x: listViewport.midX, y: listViewport.midY)
        listCrop.maskNode = mask
        listCrop.addChild(list)
        content.addChild(listCrop)
        installFades()

        loadoutLabel.fontSize = 9
        loadoutLabel.fontColor = SKColor(red: 0.35, green: 0.95, blue: 0.4, alpha: 1)
        loadoutLabel.verticalAlignmentMode = .center
        loadoutLabel.position = portrait ? CGPoint(x: canvas.width / 2, y: 17) : p(466, 421)
        loadoutLabel.zPosition = 10
        content.addChild(loadoutLabel)

        rebuildList()
    }

    /// Точка скриншота (от левого верхнего угла 932×430) → координаты сцены;
    /// по горизонтали раскладка центрируется
    private func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: canvas.width / 2 + (x - 466), y: canvas.height - y)
    }

    private func label(_ text: String, size: CGFloat, bold: Bool = true, color: SKColor = Skin.ink(1),
                       align: SKLabelHorizontalAlignmentMode = .left) -> SKLabelNode {
        let label = SKLabelNode(fontNamed: Skin.font(bold: bold))
        label.text = text
        // Крупный текст: растут мелкие строки карточек — самые мелкие надписи игры
        label.fontSize = size <= 10.5 ? size * MetaStore.textScale : size
        label.fontColor = color
        label.horizontalAlignmentMode = align
        label.verticalAlignmentMode = .center
        return label
    }

    // MARK: Шапка

    private func buildHeader() {
        let back = GameButton(title: "◀", size: CGSize(width: 34, height: 36), fontSize: 13)
        back.position = p(87.6, 30)
        back.role = .back
        back.onTap = { [weak self] in self?.goToMenu() }
        header.addChild(back)

        let plate = SKSpriteNode(texture: AssetStore.texture(.hud, "wave_counter"), size: CGSize(width: 112, height: 47))
        plate.position = p(162.8, 30.8)
        header.addChild(plate)
        let title = label(L("ARMORY"), size: 12.5, align: .center)
        title.fit(width: 100)
        title.position = p(162.8, 22.4)
        title.zPosition = 1
        header.addChild(title)
        coinsLabel.fontSize = 10
        coinsLabel.fontColor = DialogOverlay.gold
        coinsLabel.horizontalAlignmentMode = .center
        coinsLabel.verticalAlignmentMode = .center
        coinsLabel.position = p(157, 37.3)
        coinsLabel.zPosition = 1
        header.addChild(coinsLabel)
        let coin = SKSpriteNode(texture: AssetStore.texture(.hud, "coin_icon"), size: CGSize(width: 8, height: 8))
        coin.position = p(186, 37)
        coin.zPosition = 1
        header.addChild(coin)

        // Четыре вкладки по 92 pt (было три по 106) — между плашкой ARMORY и выбором волны
        var tabs: [(String, CGFloat, Tab)] = [(L("WEAPONS"), 320, .weapons), (L("UPGRADES"), 418, .upgrades),
                                              (L("SKILLS"), 516, .skills), (L("CLASS"), 614, .classTab)]
        var tabWidth: CGFloat = 92
        // Есть спутники — пять вкладок поуже на том же месте
        if !Companions.all.isEmpty {
            tabs.append((L("COMPANION"), 0, .companions))
            tabWidth = 87
            for i in tabs.indices { tabs[i].1 = 272 + 91 * CGFloat(i) }
        }
        for (title, x, tab) in tabs {
            let button = GameButton(title: title, size: CGSize(width: tabWidth, height: 38), fontSize: 13)
            button.position = p(x, 30)
            button.onTap = { [weak self] in
                self?.tab = tab
                self?.scrollOffset = 0
                self?.rebuildList()
            }
            header.addChild(button)
            tabButtons.append(button)
            // Открыта развилка специализации, а выбора нет — «!» на вкладке CLASS
            if tab == .classTab,
               !ClassSpecs.pendingTiers(ProgressionStore.data.selectedClass.flatMap(PlayerClass.init)).isEmpty {
                let mark = label("!", size: 14, color: DialogOverlay.gold, align: .center)
                mark.position = CGPoint(x: tabWidth / 2 - 6, y: 13)
                mark.zPosition = 5
                TextPlate.addShadow(to: mark)
                button.addChild(mark)
            }
        }

        let selectorBack = SKShapeNode(rectOf: CGSize(width: 115, height: 40), cornerRadius: 4)
        selectorBack.fillColor = Skin.color("armory.selector", SKColor(red: 0.08, green: 0.16, blue: 0.1, alpha: 0.95))
        selectorBack.strokeColor = Skin.ink(0.4, alpha: 1)
        selectorBack.position = p(745.7, 30.4)
        header.addChild(selectorBack)
        let left = GameButton(title: "<", size: CGSize(width: 26, height: 34), fontSize: 13)
        left.position = p(706, 30)
        left.onTap = { [weak self] in self?.stepWave(-1) }
        header.addChild(left)
        let right = GameButton(title: ">", size: CGSize(width: 26, height: 34), fontSize: 13)
        right.position = p(788, 30)
        right.onTap = { [weak self] in self?.stepWave(1) }
        header.addChild(right)
        waveLabel.fontSize = 11
        waveLabel.verticalAlignmentMode = .center
        waveLabel.position = p(747, 30)
        waveLabel.zPosition = 1
        header.addChild(waveLabel)

        let go = GameButton(title: L("GO"), size: CGSize(width: 57, height: 38), tint: DialogOverlay.green, fontSize: 14)
        go.position = p(835.8, 30)
        go.onTap = { [weak self] in self?.deploy() }
        header.addChild(go)

        refreshHeader()
    }

    private func refreshHeader() {
        coinsLabel.text = "\(ProgressionStore.data.coins)"
        waveLabel.text = L("Wave %d", selectedWave)
        for (index, button) in tabButtons.enumerated() {
            button.setTint(index == tab.rawValue ? DialogOverlay.blue : nil)
        }
    }

    private func stepWave(_ delta: Int) {
        selectedWave = max(1, min(ProgressionStore.data.maxWaveReached, selectedWave + delta))
        ProgressionStore.data.lastSelectedWave = selectedWave
        refreshHeader()
    }

    // MARK: Список

    private func rebuildList() {
        list.removeAllChildren()
        hitAreas.removeAll()
        refreshHeader()
        switch tab {
        case .weapons: buildWeapons()
        case .upgrades: buildUpgrades()
        case .skills: buildSkills()
        case .classTab: buildClassTab()
        case .companions: buildCompanions()
        }
        scrollOffset = max(0, min(maxScroll, scrollOffset))
        list.position.y = scrollOffset
        updateFades()
        refreshHitability()
        let loadout = ProgressionStore.data.skillLoadout.compactMap { SkillDef.named($0).map { L($0.name) } }
        loadoutLabel.text = tab == .skills
            ? (loadout.isEmpty ? L("No skills equipped") : L("Loadout (%d/%d): %@", loadout.count, Self.maxSkills, loadout.joined(separator: ", ")))
            : ""
    }

    /// Градиент «прозрачно → тёмно» (SKCropNode режет по маске без полутонов, поэтому затемнение — отдельный слой)
    private static func fadeTexture(height: CGFloat, darkAtBottom: Bool) -> SKTexture {
        let size = CGSize(width: 4, height: max(2, height))
        let image = UIGraphicsImageRenderer(size: size).image { ctx in
            let colors = [UIColor(white: 0.03, alpha: 0).cgColor, UIColor(white: 0.03, alpha: 0.92).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            // UIKit: y вниз. Тёмный край — внизу картинки для нижнего затемнения
            let start = CGPoint(x: 0, y: darkAtBottom ? 0 : size.height)
            let end = CGPoint(x: 0, y: darkAtBottom ? size.height : 0)
            ctx.cgContext.drawLinearGradient(gradient, start: start, end: end, options: [])
        }
        return SKTexture(image: image)
    }

    private func installFades() {
        let height: CGFloat = 70
        // Только по ширине двух колонок карточек: на всю ширину экрана выходила тёмная полоса поверх фона
        let width: CGFloat = 666.8 - 267.7 + 383.5 + 6
        let midX = p((267.7 + 666.8) / 2, 0).x
        bottomFade.texture = Self.fadeTexture(height: height, darkAtBottom: true)
        bottomFade.size = CGSize(width: width, height: height)
        bottomFade.position = CGPoint(x: midX, y: listViewport.minY + height / 2)
        bottomFade.zPosition = 5
        content.addChild(bottomFade)
        topFade.texture = Self.fadeTexture(height: height * 0.6, darkAtBottom: false)
        topFade.size = CGSize(width: width, height: height * 0.6)
        topFade.position = CGPoint(x: midX, y: listViewport.maxY - height * 0.3)
        topFade.zPosition = 5
        content.addChild(topFade)
        moreArrow.text = "▼"
        moreArrow.fontSize = 16
        moreArrow.fontColor = DialogOverlay.gold
        moreArrow.verticalAlignmentMode = .center
        moreArrow.position = CGPoint(x: midX, y: listViewport.minY + 28)  // выше подписи лоадаута навыков
        moreArrow.zPosition = 6
        moreArrow.run(.repeatForever(.sequence([.moveBy(x: 0, y: -4, duration: 0.45), .moveBy(x: 0, y: 4, duration: 0.45)])))
        content.addChild(moreArrow)
    }

    /// Нижнее затемнение и стрелка — пока есть что листать вниз; верхнее — когда список уже сдвинут
    private func updateFades() {
        let moreBelow = scrollOffset < maxScroll - 2
        bottomFade.isHidden = !moreBelow
        moreArrow.isHidden = !moreBelow
        topFade.isHidden = scrollOffset < 2
    }

    /// SKCropNode не обрезает касания: кнопки карточек, уехавшие за край списка,
    /// выключаем, чтобы тап по шапке или нижней полосе не покупал навык
    private func refreshHitability() {
        // Обход только потомков списка («//» искал бы от корня сцены и задел бы шапку)
        func visit(_ node: SKNode) {
            for child in node.children {
                if let button = child as? GameButton, let parent = button.parent {
                    let point = content.convert(button.position, from: parent)
                    button.isUserInteractionEnabled = listViewport.insetBy(dx: 0, dy: 12).contains(point)
                }
                visit(child)
            }
        }
        visit(list)
    }

    private var maxScroll: CGFloat { max(0, listHeight - listViewport.height + 8) }

    static let maxSkills = 4
    static let maxWeapons = 4

    /// Карточка weapon_card в сетке (колонки — центры 267.7 и 666.8 pt)
    private func card(index: Int, height: CGFloat, step: CGFloat, highlighted: Bool) -> (SKNode, CGRect) {
        let col = index % 2, row = index / 2
        let width: CGFloat = 383.5
        let center = CGPoint(x: p(col == 0 ? 267.7 : 666.8, 0).x,
                             y: listViewport.maxY - 8 - height / 2 - CGFloat(row) * step)
        let node = SKNode()
        node.position = center
        list.addChild(node)
        let back = SKSpriteNode(texture: AssetStore.texture(.mainMenu, "weapon_card"), size: CGSize(width: width, height: height))
        node.addChild(back)
        if highlighted {
            let frame = SKShapeNode(rectOf: CGSize(width: width + 6, height: height + 6), cornerRadius: 3)
            frame.strokeColor = Self.green
            frame.lineWidth = 2
            frame.zPosition = 1
            node.addChild(frame)
        }
        listHeight = max(listHeight, CGFloat(row) * step + height + 16)
        return (node, CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height))
    }

    private func icon(_ category: AssetCategory, _ name: String, maxSize: CGSize, at point: CGPoint, in node: SKNode) {
        guard let texture = AssetStore.optionalTexture(subdirectory: category.rawValue, name) else { return }
        let aspect = texture.size().width / texture.size().height
        var size = CGSize(width: maxSize.height * aspect, height: maxSize.height)
        if size.width > maxSize.width { size = CGSize(width: maxSize.width, height: maxSize.width / aspect) }
        let sprite = SKSpriteNode(texture: texture, size: size)
        sprite.position = point
        sprite.zPosition = 2
        node.addChild(sprite)
    }

    private func price(_ value: Int, in node: SKNode, right: CGFloat, y: CGFloat) {
        let affordable = ProgressionStore.data.coins >= value
        // Хватает монет — золото (как счётчик монет в шапке); красный только когда не хватает.
        // В 2.0.1 доступная цена была оранжево-красной и читалась как «не хватает»
        let text = label(ColorMark.price("\(value)", affordable: affordable), size: 13, color: affordable ? DialogOverlay.gold : Self.red, align: .right)
        text.position = CGPoint(x: right, y: y)
        text.zPosition = 2
        node.addChild(text)
        let coin = SKSpriteNode(texture: AssetStore.texture(.hud, "coin_icon"), size: CGSize(width: 7, height: 7))
        coin.position = CGPoint(x: right - 2, y: y - 17)
        coin.zPosition = 2
        node.addChild(coin)
    }

    // MARK: WEAPONS

    private func buildWeapons() {
        listHeight = 0
        let data = ProgressionStore.data
        for (index, weapon) in WeaponType.armoryOrder.enumerated() {
            let owned = data.unlockedWeapons.contains(weapon.rawValue)
            let inLoadout = data.weaponLoadout.contains(weapon.rawValue)
            let (node, frame) = card(index: index, height: 67.7, step: 81.4, highlighted: inLoadout)
            let left: CGFloat = -383.5 / 2
            icon(.weapons, weapon.iconName, maxSize: CGSize(width: 62, height: 44), at: CGPoint(x: left + 34.4, y: -2), in: node)
            let name = label(weapon.title, size: 13)
            name.fit(width: owned ? 230 : 180)
            // Мастерство ствола: медаль и уровень после названия (`WeaponMastery`)
            let masteryLevel = WeaponMastery.level(kills: data.weaponKills[weapon.rawValue] ?? 0)
            if masteryLevel > 0, let medal = UIIcon.sprite("medal", size: 14) {
                medal.position = CGPoint(x: left + 74 + name.frame.width + 11, y: 20.6)
                medal.zPosition = 2
                node.addChild(medal)
                let lvl = label("\(masteryLevel)", size: 11, color: DialogOverlay.gold)
                lvl.position = CGPoint(x: left + 74 + name.frame.width + 20, y: 20.6)
                lvl.zPosition = 2
                node.addChild(lvl)
            }
            name.position = CGPoint(x: left + 74, y: 20.6)
            name.zPosition = 2
            node.addChild(name)
            let s = weapon.stats
            let textColor = owned ? Skin.ink(0.92, alpha: 1) : Self.grey
            let reload = String(format: "%.1fs", (s.reload * 10).rounded(.toNearestOrEven) / 10)
            let damage = L("DMG") + ": \(s.damage)", magazine = L("MAG") + ": \(s.magazine)"
            // Вторая строка: у ближнего боя магазина нет (бьёт без счёта) — дуга и дальность удара, как в `weapons.json`
            let second = weapon.def.melee.map { (L("ARC") + ": \(Int($0.arc))°", L("RANGE") + ": \(weapon.packRange)") }
                ?? (magazine, L("RLD") + ": \(reload)")
            // Вторая колонка обеих строк — с одной позиции, даже если подпись первой в языке пакета длиннее
            let column = max(10, max(damage.count, second.0.count) + 2)
            func pad(_ text: String) -> String { text.padding(toLength: column, withPad: " ", startingAt: 0) }
            for (line, y) in [(pad(damage) + L("RPM") + ": \(weapon.rpm)", CGFloat(3.6)),
                              (pad(second.0) + second.1, CGFloat(-9.8))] {
                let text = label(line, size: 9.5, bold: false, color: textColor)
                text.position = CGPoint(x: left + 74, y: y)
                text.zPosition = 2
                node.addChild(text)
            }
            if owned {
                // Что даёт мастерство и сколько до следующего уровня
                let mastery = label(WeaponMastery.summary(kills: data.weaponKills[weapon.rawValue] ?? 0), size: 8.5,
                                    bold: false, color: DialogOverlay.gold)
                mastery.position = CGPoint(x: left + 74, y: -23)
                mastery.zPosition = 2
                mastery.fit(width: 383.5 - 74 - 14)
                node.addChild(mastery)
            } else {
                price(weapon.price, in: node, right: 383.5 / 2 - 7, y: 10)
            }
            hitAreas.append((frame, { [weak self] in self?.tapWeapon(weapon) }))
        }
    }

    private func tapWeapon(_ weapon: WeaponType) {
        var data = ProgressionStore.data
        if !data.unlockedWeapons.contains(weapon.rawValue) {
            guard data.coins >= weapon.price else { Haptics.light(); return }
            let confirm = ConfirmOverlay(sceneSize: size, title: L("BUY %@?", weapon.title.uppercased()),
                                         message: L("%d coins", weapon.price), confirmTitle: L("BUY"))
            confirm.position = CGPoint(x: size.width / 2, y: size.height / 2)
            confirm.zPosition = 100
            confirm.onCancel = { [weak self] in self?.closeOverlay() }
            confirm.onConfirm = { [weak self] in
                var d = ProgressionStore.data
                guard d.coins >= weapon.price else { return }
                d.coins -= weapon.price
                Telemetry.spend(coins: weapon.price, item: weapon.rawValue, category: "weapon")
                d.unlockedWeapons.append(weapon.rawValue)
                if d.weaponLoadout.count < Self.maxWeapons { d.weaponLoadout.append(weapon.rawValue) }
                ProgressionStore.data = d
                Haptics.success()
                self?.closeOverlay()
                self?.rebuildList()
            }
            addChild(confirm)
            overlay = confirm
            return
        }
        if let index = data.weaponLoadout.firstIndex(of: weapon.rawValue) {
            guard data.weaponLoadout.count > 1 else { toast(L("At least one weapon must remain.")); return }
            data.weaponLoadout.remove(at: index)
        } else {
            guard data.weaponLoadout.count < Self.maxWeapons else { toast(L("Loadout is full (max 4).")); return }
            data.weaponLoadout.append(weapon.rawValue)
        }
        ProgressionStore.data = data
        Haptics.light()
        rebuildList()
    }

    // MARK: UPGRADES

    private func buildUpgrades() {
        listHeight = 0
        for (index, upgrade) in UpgradeDef.all.enumerated() {
            let level = ProgressionStore.upgradeLevel(upgrade.id)
            let maxed = level >= upgrade.maxLevel
            let (node, frame) = card(index: index, height: 67.7, step: 81.4, highlighted: maxed)
            let left: CGFloat = -383.5 / 2
            icon(.skills, upgrade.icon, maxSize: CGSize(width: 42, height: 40), at: CGPoint(x: left + 26, y: 0), in: node)
            let name = label(L(upgrade.name), size: 11.5)
            name.fit(width: 250)
            // Крупнее строки — шире и шаг между ними
            let spread: CGFloat = MetaStore.textScale > 1 ? 1.5 : 1
            name.position = CGPoint(x: left + 54, y: 10.5 * spread)
            name.zPosition = 2
            node.addChild(name)
            let desc = label(L(upgrade.description), size: 8.5, bold: false, color: Self.grey)
            desc.fit(width: 255)
            desc.position = CGPoint(x: left + 54, y: 0.7)
            desc.zPosition = 2
            node.addChild(desc)
            let lvl = label(L("Level %d / %d", level, upgrade.maxLevel), size: 9.5, bold: false, color: maxed ? Self.green : Self.grey)
            lvl.position = CGPoint(x: left + 54, y: -9.4 * spread)
            lvl.zPosition = 2
            node.addChild(lvl)
            if maxed {
                let text = label(L("MAXED"), size: 12, color: Self.green, align: .right)
                text.position = CGPoint(x: 383.5 / 2 - 12, y: 4.3)
                text.zPosition = 2
                node.addChild(text)
            } else {
                price(upgrade.cost(atLevel: level), in: node, right: 383.5 / 2 - 12, y: 8)
            }
            hitAreas.append((frame, { [weak self] in self?.buyUpgrade(upgrade) }))
        }
    }

    private func buyUpgrade(_ upgrade: UpgradeDef) {
        let level = ProgressionStore.upgradeLevel(upgrade.id)
        guard level < upgrade.maxLevel else { return }
        let cost = upgrade.cost(atLevel: level)
        guard ProgressionStore.data.coins >= cost else { Haptics.light(); return }
        var data = ProgressionStore.data
        data.coins -= cost
        Telemetry.spend(coins: cost, item: upgrade.id, category: "upgrade")
        data.upgradeLevels[upgrade.id] = level + 1
        ProgressionStore.data = data
        SFXManager.shared.play(.pickupCoin)
        Haptics.success()
        rebuildList()
    }

    // MARK: SKILLS

    private func buildSkills() {
        listHeight = 0
        let data = ProgressionStore.data
        let playerClass = data.selectedClass
        // Классовые навыки видны только своему классу
        let skills = SkillDef.all.filter { $0.requiredClass == nil || $0.requiredClass == playerClass }
        for (index, skill) in skills.enumerated() {
            let count = ProgressionStore.skillCount(skill.id)
            let equipped = data.skillLoadout.contains(skill.id)
            let (node, frame) = card(index: index, height: 75, step: 88.6, highlighted: equipped)
            let left: CGFloat = -383.5 / 2
            let right: CGFloat = 383.5 / 2
            icon(.abilities, skill.icon, maxSize: CGSize(width: 36, height: 36), at: CGPoint(x: left + 26, y: -2), in: node)
            let name = label(L(skill.name), size: 13,
                             color: skill.requiredClass != nil ? Self.purple : Skin.ink(1))
            name.fit(width: 235)
            name.position = CGPoint(x: left + 53, y: 20.6)
            name.zPosition = 2
            node.addChild(name)
            // Навык класса — значок медали после названия (раньше — звёздочка-символ)
            if skill.requiredClass != nil, let medal = UIIcon.sprite("medal", size: 14) {
                medal.position = CGPoint(x: left + 53 + name.frame.width + 10, y: 20.6)
                medal.zPosition = 2
                node.addChild(medal)
            }
            let desc = label(L(skill.description), size: 10, bold: false, color: Skin.ink(0.88, alpha: 1))
            desc.fit(width: 235)
            desc.position = CGPoint(x: left + 53, y: 5.4)
            desc.zPosition = 2
            node.addChild(desc)
            let owned = label(L("Owned: %d", count), size: 9.5, bold: false, color: Self.grey)
            owned.position = CGPoint(x: left + 53, y: -8.7)
            owned.zPosition = 2
            node.addChild(owned)

            let full = count >= skill.maxCount
            let price = ColorMark.price("\(skill.cost)", affordable: ProgressionStore.data.coins >= skill.cost)
            let buy = GameButton(title: full ? L("MAX") : (skill.cost == 0 ? L("FREE") : price),
                                 size: CGSize(width: 81, height: 27),
                                 tint: SKColor(red: 0.8, green: 0.68, blue: 0.4, alpha: 1), fontSize: 12)
            buy.position = CGPoint(x: right - 44.5, y: 20)
            buy.zPosition = 3
            buy.label?.fontColor = ProgressionStore.data.coins >= skill.cost || full ? Skin.ink(1) : Self.red
            buy.onTap = { [weak self] in self?.buySkill(skill) }
            node.addChild(buy)
            if equipped || count > 0 {
                let toggle = GameButton(title: equipped ? L("UNEQUIP") : L("EQUIP"), size: CGSize(width: 81, height: 29),
                                        tint: equipped ? SKColor(red: 0.95, green: 0.55, blue: 0.65, alpha: 1) : DialogOverlay.green,
                                        fontSize: 12)
                toggle.position = CGPoint(x: right - 44.5, y: -19)
                toggle.zPosition = 3
                toggle.onTap = { [weak self] in self?.toggleSkill(skill) }
                node.addChild(toggle)
            }
            hitAreas.append((frame, { }))
        }
    }

    private func buySkill(_ skill: SkillDef) {
        let count = ProgressionStore.skillCount(skill.id)
        guard count < skill.maxCount, ProgressionStore.data.coins >= skill.cost else { Haptics.light(); return }
        var data = ProgressionStore.data
        data.coins -= skill.cost
        Telemetry.spend(coins: skill.cost, item: skill.id, category: "skill")
        data.activeSkillCounts[skill.id] = count + 1
        ProgressionStore.data = data
        SFXManager.shared.play(.pickupCoin)
        Haptics.success()
        rebuildList()
    }

    private func toggleSkill(_ skill: SkillDef) {
        var data = ProgressionStore.data
        if let index = data.skillLoadout.firstIndex(of: skill.id) {
            data.skillLoadout.remove(at: index)
        } else {
            guard data.skillLoadout.count < Self.maxSkills else { toast(L("Skill slots full (max 4).")); return }
            data.skillLoadout.append(skill.id)
        }
        ProgressionStore.data = data
        Haptics.light()
        rebuildList()
    }

    // MARK: COMPANION

    /// Карточка на спутника: что умеет сейчас, сколько до следующего уровня; купить, взять с собой, оставить дома
    private func buildCompanions() {
        listHeight = 0
        let data = ProgressionStore.data
        let height: CGFloat = 100, left: CGFloat = -383.5 / 2, right: CGFloat = 383.5 / 2, textWidth: CGFloat = 206
        for (index, def) in Companions.all.enumerated() {
            let kills = data.companions[def.id], chosen = kills != nil && data.companion == def.id
            let level = Companions.level(kills: kills ?? 0)
            let (node, frame) = card(index: index, height: height, step: height + 13, highlighted: chosen)
            icon(.companions, def.sprite, maxSize: CGSize(width: 64, height: 64), at: CGPoint(x: left + 42, y: 0), in: node)
            func text(_ string: String, size: CGFloat, bold: Bool = false, color: SKColor, y: CGFloat) {
                let line = label(string, size: size, bold: bold, color: color)
                line.fit(width: textWidth)
                line.position = CGPoint(x: left + 82, y: y)
                line.zPosition = 2
                node.addChild(line)
            }
            text(L(def.name), size: 13, bold: true, color: Skin.ink(1), y: 32.5)
            let step: CGFloat = 12.5
            var y: CGFloat = 16.5
            let about = ChoiceCard.wrap([L(def.details)], font: Skin.font(bold: false), size: 9.5 * MetaStore.textScale, width: textWidth)
            for line in about.prefix(2) { text(line, size: 9.5, color: Skin.ink(0.88, alpha: 1), y: y); y -= step }
            y = -9
            for line in Companions.summary(def, level: level) { text(line, size: 9.5, color: Self.green, y: y); y -= step }
            if let kills {
                text(Companions.progress(kills: kills), size: 9.5, color: DialogOverlay.gold, y: -35)
                let toggle = GameButton(title: chosen ? L("STAY HOME") : L("TAKE ALONG"), size: CGSize(width: 84, height: 32),
                                        tint: chosen ? SKColor(red: 0.95, green: 0.55, blue: 0.65, alpha: 1) : DialogOverlay.green, fontSize: 12)
                toggle.position = CGPoint(x: right - 48, y: 0)
                toggle.zPosition = 3
                toggle.onTap = { [weak self] in
                    Companions.toggle(def, &ProgressionStore.data)
                    self?.rebuildList()
                }
                node.addChild(toggle)
            } else if !Companions.isUnlocked(def, data) {
                text(L("Reach wave %d", def.unlockWave ?? 1), size: 9.5, color: Self.red, y: -35)
            } else {
                price(def.price, in: node, right: right - 12, y: 8)
            }
            hitAreas.append((frame, { [weak self] in self?.buyCompanion(def) }))
        }
    }

    private func buyCompanion(_ def: CompanionDef) {
        let data = ProgressionStore.data
        guard data.companions[def.id] == nil else { return }
        guard Companions.isUnlocked(def, data), data.coins >= def.price else { Haptics.light(); return }
        let confirm = ConfirmOverlay(sceneSize: size, title: L("BUY %@?", L(def.name).uppercased()), message: L("%d coins", def.price), confirmTitle: L("BUY"))
        confirm.position = CGPoint(x: size.width / 2, y: size.height / 2)
        confirm.zPosition = 100
        confirm.onCancel = { [weak self] in self?.closeOverlay() }
        confirm.onConfirm = { [weak self] in
            if Companions.buy(def, &ProgressionStore.data) {
                Telemetry.spend(coins: def.price, item: def.id, category: "companion")
                Haptics.success()
            }
            self?.closeOverlay()
            self?.rebuildList()
        }
        addChild(confirm)
        overlay = confirm
    }

    // MARK: CLASS

    /// Навык класса (уровни 0…5, тап по карточке — купить следующий) и две развилки специализации
    /// (после 30-й и 100-й волны): по карточке на вариант — выбрать, сменить за монеты, «закрыто»
    private func buildClassTab() {
        listHeight = 0
        let data = ProgressionStore.data
        let left = -383.5 / 2 as CGFloat, right = 383.5 / 2 as CGFloat
        guard let playerClass = data.selectedClass.flatMap(PlayerClass.init) else {
            let note = label(L("The class is chosen after the first boss (wave 10)."), size: 13, color: Self.grey, align: .center)
            note.fit(width: canvas.width - 60)
            note.position = CGPoint(x: p(466, 0).x, y: listViewport.maxY - 60)
            list.addChild(note)
            listHeight = 100
            return
        }
        var top = listViewport.maxY - 6
        func heading(_ text: String) {
            let h = label(text, size: 12, color: DialogOverlay.gold)
            h.fit(width: 760)
            h.position = CGPoint(x: p(267.7, 0).x + left + 4, y: top - 10)
            list.addChild(h)
            top -= 24
        }
        func place(col: Int, height: CGFloat, highlighted: Bool) -> (SKNode, CGRect) {
            let center = CGPoint(x: p(col == 0 ? 267.7 : 666.8, 0).x, y: top - height / 2)
            let node = SKNode()
            node.position = center
            list.addChild(node)
            let back = SKSpriteNode(texture: AssetStore.texture(.mainMenu, "weapon_card"), size: CGSize(width: 383.5, height: height))
            node.addChild(back)
            if highlighted {
                let frame = SKShapeNode(rectOf: CGSize(width: 389.5, height: height + 6), cornerRadius: 3)
                frame.strokeColor = Self.green
                frame.lineWidth = 2
                frame.zPosition = 1
                node.addChild(frame)
            }
            return (node, CGRect(x: center.x - 383.5 / 2, y: center.y - height / 2, width: 383.5, height: height))
        }
        func text(_ string: String, size: CGFloat, bold: Bool = false, color: SKColor = Skin.ink(1),
                  at point: CGPoint, width: CGFloat, in node: SKNode) {
            let l = label(string, size: size, bold: bold, color: color)
            l.fit(width: width, minScale: 0.85 * size / l.fontSize)
            l.position = point
            l.zPosition = 2
            node.addChild(l)
        }

        heading(L("CLASS SKILL · %@", playerClass.title))
        let mod = ClassSpecs.skillMod(playerClass, data)
        let skillHeight: CGFloat = 80
        for (index, skill) in ClassSkillUpgrade.skills(for: playerClass).enumerated() {
            let level = ClassSkillUpgrade.level(skill.id, data)
            let maxed = level >= ClassSkillUpgrade.maxLevel
            let (node, frame) = place(col: index % 2, height: skillHeight, highlighted: maxed)
            icon(.abilities, skill.icon, maxSize: CGSize(width: 38, height: 38), at: CGPoint(x: left + 27, y: 0), in: node)
            text(L(skill.name), size: 13, bold: true, color: Self.purple, at: CGPoint(x: left + 54, y: 24), width: 230, in: node)
            text(L("Level %d / %d", level, ClassSkillUpgrade.maxLevel), size: 10, color: maxed ? Self.green : Self.grey,
                 at: CGPoint(x: left + 54, y: 9), width: 230, in: node)
            if level > 0 {
                text(L("Now: %@", ClassSkillUpgrade.summary(skill.id, level: level, mod: mod)), size: 10,
                     at: CGPoint(x: left + 54, y: -6), width: 255, in: node)
            }
            if !maxed {
                text(L("Next: %@", ClassSkillUpgrade.summary(skill.id, level: level + 1, mod: mod)), size: 10, color: Self.green,
                     at: CGPoint(x: left + 54, y: level > 0 ? -21 : -6), width: 255, in: node)
                price(ClassSkillUpgrade.cost(atLevel: level), in: node, right: right - 12, y: 14)
                hitAreas.append((frame, { [weak self] in self?.buySkillLevel(skill) }))
            } else {
                let done = label(L("MAXED"), size: 12, color: Self.green, align: .right)
                done.position = CGPoint(x: right - 12, y: 14)
                done.zPosition = 2
                node.addChild(done)
            }
        }
        top -= skillHeight + 14

        // Карточка: значок, имя, характер, до четырёх строк бонусов; внизу во всю ширину — как меняется навык класса
        let specHeight: CGFloat = 150
        for tier in ClassSpecs.tiers {
            heading(L("SPECIALIZATION · AFTER WAVE %d", tier))
            let unlocked = ClassSpecs.isUnlocked(tier: tier, data)
            let current = ClassSpecs.chosen(playerClass, tier: tier, data)
            let options = ClassSpecs.options(playerClass, tier: tier, data)
            // 100-я растёт из выбранной на 30-й: без неё вариантов нет
            if options.isEmpty {
                let note = label(L("Choose the wave %d specialization first: each has its own two here.", 30), size: 12,
                                 color: Self.grey, align: .center)
                note.fit(width: canvas.width - 80)
                note.position = CGPoint(x: p(466, 0).x, y: top - 18)
                list.addChild(note)
                top -= 50
                continue
            }
            for (index, spec) in options.enumerated() {
                let active = current == spec
                let (node, _) = place(col: index, height: specHeight, highlighted: active)
                let half = specHeight / 2
                icon(.classes, spec.icon, maxSize: CGSize(width: 44, height: 44), at: CGPoint(x: left + 30, y: half - 37), in: node)
                text(L(spec.name), size: 13, bold: true, color: playerClass.ringColor, at: CGPoint(x: left + 60, y: half - 17),
                     width: 200, in: node)
                text(L(spec.description), size: 10, color: Self.grey, at: CGPoint(x: left + 60, y: half - 32), width: 205, in: node)
                for (row, stat) in spec.stats.nonZero.enumerated() {
                    text(ItemStats.statText(stat.key, stat.value), size: 10, color: Skin.ink(0.92, alpha: 1),
                         at: CGPoint(x: left + 60, y: half - 49 - CGFloat(row) * 13), width: 205, in: node)
                }
                // Навык: до двух строк по 10 pt во всю ширину карточки
                // У инженера навыков два — строка сама называет мину и стену, без подписи
                let skills = ClassSkillUpgrade.skills(for: playerClass)
                let prefix = skills.count == 1 ? L(skills[0].name) + ": " : ""
                let skillLines = ChoiceCard.wrap([prefix + L(spec.skillNote)], font: Skin.font, size: 10, width: 350)
                for (row, line) in skillLines.prefix(2).enumerated() {
                    text(line, size: 10, color: Self.purple, at: CGPoint(x: left + 14, y: -half + 32 - CGFloat(row) * 13),
                         width: 355, in: node)
                }
                let buttonPoint = CGPoint(x: right - 52, y: half - 82)
                if !unlocked {
                    // Гаснет содержимое, подложка остаётся плотной (иначе сквозь неё видно фон)
                    for child in node.children where (child as? SKSpriteNode)?.size.width != 383.5 { child.alpha = 0.5 }
                    let lock = label(L("After wave %d", tier), size: 10, color: Self.grey, align: .center)
                    lock.fit(width: 92)
                    lock.position = buttonPoint
                    lock.zPosition = 2
                    node.addChild(lock)
                } else if active {
                    let on = label(L("ACTIVE"), size: 12, color: Self.green, align: .center)
                    on.position = buttonPoint
                    on.zPosition = 2
                    node.addChild(on)
                } else {
                    let cost = current == nil ? 0 : ClassSpecs.respecCost(tier: tier)
                    let title = cost == 0 ? L("CHOOSE") : ColorMark.price(L("SWITCH %d", cost), affordable: data.coins >= cost)
                    let button = GameButton(title: title, size: CGSize(width: 96, height: 28),
                                            tint: cost == 0 ? DialogOverlay.green : SKColor(red: 0.8, green: 0.68, blue: 0.4, alpha: 1),
                                            fontSize: 11)
                    button.label?.fontColor = data.coins >= cost ? Skin.ink(1) : Self.red
                    button.position = buttonPoint
                    button.zPosition = 3
                    button.onTap = { [weak self] in self?.pickSpec(spec) }
                    node.addChild(button)
                }
            }
            top -= specHeight + 14
        }
        listHeight = listViewport.maxY - top + 8
    }

    private func buySkillLevel(_ skill: SkillDef) {
        let level = ClassSkillUpgrade.level(skill.id)
        guard level < ClassSkillUpgrade.maxLevel else { return }
        let cost = ClassSkillUpgrade.cost(atLevel: level)
        guard ProgressionStore.data.coins >= cost else { Haptics.light(); return }
        var data = ProgressionStore.data
        data.coins -= cost
        Telemetry.spend(coins: cost, item: skill.id, category: "skill_level")
        data.skillLevels[skill.id] = level + 1
        ProgressionStore.data = data
        SFXManager.shared.play(.pickupCoin)
        Haptics.success()
        rebuildList()
    }

    /// Первый выбор — сразу; смена — за монеты, через подтверждение
    private func pickSpec(_ spec: ClassSpec) {
        let data = ProgressionStore.data
        let switching = ClassSpecs.chosen(spec.playerClass, tier: spec.tier, data) != nil
        let apply = { [weak self] in
            var d = ProgressionStore.data
            let coinsBefore = d.coins
            guard ClassSpecs.choose(spec, &d) else { Haptics.light(); return }
            ProgressionStore.data = d
            Telemetry.specSelected(spec.id, classID: spec.classID, tier: spec.tier)
            if coinsBefore > d.coins { Telemetry.spend(coins: coinsBefore - d.coins, item: spec.id, category: "respec") }
            Haptics.success()
            self?.closeOverlay()
            self?.rebuildList()
        }
        guard switching else { apply(); return }
        let cost = ClassSpecs.respecCost(tier: spec.tier)
        guard data.coins >= cost else { toast(L("Not enough coins")); return }
        let confirm = ConfirmOverlay(sceneSize: size, title: L("SWITCH TO %@?", L(spec.name).uppercased()),
                                     message: L("%d coins", cost), confirmTitle: L("SWITCH"))
        confirm.position = CGPoint(x: size.width / 2, y: size.height / 2)
        confirm.zPosition = 100
        confirm.onCancel = { [weak self] in self?.closeOverlay() }
        confirm.onConfirm = apply
        addChild(confirm)
        overlay = confirm
    }

    // MARK: Переходы

    private func deploy() {
        ProgressionStore.data.lastSelectedWave = selectedWave
        // Есть незаконченный забег — сначала спросить: новый его закончит
        guard overlay == nil else { return }
        if let save = RunSaveStore.current() { showResume(save) } else { startRun() }
    }

    private func showResume(_ save: RunSave) {
        let window = ResumeOverlay(sceneSize: size, save: save, choosing: true)
        window.position = CGPoint(x: size.width / 2, y: size.height / 2)
        window.zPosition = 100
        window.onClose = { [weak self] in self?.closeOverlay() }
        window.onNewRun = { [weak self] in self?.startRun() }
        window.onContinue = { [weak self] in
            guard let view = self?.view, let scene = GameScene.resuming(size: view.bounds.size) else { return }
            view.presentScene(scene, transition: .fade(withDuration: 0.5))
        }
        addChild(window)
        overlay = window
    }

    private func startRun() {
        guard let view else { return }
        let scene = GameScene(size: view.bounds.size, startWave: selectedWave)
        scene.scaleMode = .resizeFill
        view.presentScene(scene, transition: .fade(withDuration: 0.5))
    }

    private func goToMenu() {
        guard let view else { return }
        let menu = MenuScene(size: view.bounds.size)
        menu.scaleMode = .resizeFill
        view.presentScene(menu, transition: .fade(withDuration: 0.3))
    }

    private func closeOverlay() {
        overlay?.removeFromParent()
        overlay = nil
    }

    private func toast(_ text: String) {
        let message = label(text, size: 13, color: Self.red, align: .center)
        TextPlate.attach(to: message, padding: CGSize(width: 40, height: 20))
        message.position = CGPoint(x: size.width / 2, y: size.height / 2)
        message.zPosition = 50
        addChild(message)
        message.run(.sequence([.wait(forDuration: 1.2), .fadeOut(withDuration: 0.3), .removeFromParent()]))
        Haptics.light()
    }

    // MARK: Выбор без пальца

    var focusScroll: (node: SKNode, viewport: CGRect)? { (list, listViewport) }

    func focusScroll(by delta: CGFloat) {
        velocity = 0
        scrollOffset = max(0, min(maxScroll, scrollOffset + delta))
        list.position.y = scrollOffset
        updateFades()
        refreshHitability()
    }

    /// Карточки-кнопки; у навыков нажимаются кнопки внутри карточки, а не она сама
    var focusAreas: [FocusArea] {
        tab == .skills ? [] : hitAreas.map { FocusArea(rect: $0.frame, space: list, action: $0.action) }
    }

    // MARK: Касания: прокрутка с инерцией и тапы по карточкам

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard overlay == nil, let point = touches.first?.location(in: content) else { return }
        touchStart = point
        lastY = point.y
        didScroll = false
        dragging = listViewport.contains(point)
        velocity = 0
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard dragging, let point = touches.first?.location(in: content) else { return }
        if abs(point.y - touchStart.y) > 8 { didScroll = true }
        guard didScroll else { return }
        let delta = point.y - lastY
        velocity = delta
        scrollOffset = max(0, min(maxScroll, scrollOffset + delta))
        list.position.y = scrollOffset
        updateFades()
        refreshHitability()
        lastY = point.y
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        defer { dragging = false }
        guard overlay == nil, dragging, !didScroll, let point = touches.first?.location(in: content) else { return }
        let listPoint = CGPoint(x: point.x, y: point.y - scrollOffset)
        hitAreas.first { $0.frame.contains(listPoint) }?.action()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { dragging = false }

    override func update(_ currentTime: TimeInterval) {
        // Инерция прокрутки (`scrollVelocity`)
        if !dragging, abs(velocity) > 0.3 {
            scrollOffset = max(0, min(maxScroll, scrollOffset + velocity))
            list.position.y = scrollOffset
        updateFades()
        refreshHitability()
            velocity *= 0.92
        }
    }
}
