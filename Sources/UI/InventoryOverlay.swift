import SpriteKit

/// Инвентарь 2.0.1 (`InventoryOverlay` из InventoryScene.swift), исходная вёрстка снята с IMG_0314
/// (932×430 pt), с 17.12.2026 — манекен с надетым слева (`Layout`); было: слева 5 слотов «Equipped»
/// с подписями; блоки «Stats» и «Combat Stats»; «Backpack (N/20)» и прокручиваемая
/// сетка 4 колонки карточек (иконка, имя, тип, цена продажи); снизу — навыки с количеством.
/// Тап по карточке — карточка предмета со сравнением и кнопками EQUIP / SELL;
/// тап по слоту — снять. SELL ALL — «Sell items by rarity».
/// Справа — три вкладки (22.12.2026, просьба владельца): рюкзак, «Герой и баффы» (`HeroTabNode`: что действует и
/// сколько осталось — в бою прочитать не успеть) и «Сеты» (`SetsTabNode`)
final class InventoryOverlay: SKNode, FocusLayer, FocusHost {
    enum Tab: CaseIterable { case backpack, hero, sets }

    var onClose: (() -> Void)?

    /// Мигание того, что добирает надетый сет
    static var pulse: SKAction {
        .repeatForever(.sequence([.fadeAlpha(to: 0.45, duration: 0.6), .fadeAlpha(to: 1, duration: 0.6)]))
    }

    private var tab: Tab
    private let effects: [HeroEffect]
    private let perks: [RunPerk]
    private let notes: [RunNote]
    private let companion: RunNote?
    /// Герой недели (`WeeklyRun.hero`): вещей у него нет — ни рюкзака, ни сетов, ни продажи, только вкладка героя
    private let borrowed: ProgressionData?
    /// Чьи вещи показывать: у героя недели — ничьи
    private var inventory: InventoryData { borrowed == nil ? InventoryStore.data : InventoryData() }
    private var worn: [GameItem] { borrowed == nil ? InventoryStore.equipped : [] }
    /// Характеристики героя с такой экипировкой: в забеге — с его усилениями (`GameScene.stats(equipped:)`)
    private let statsFor: ([GameItem]) -> PlayerStats
    private var regions: [(frame: CGRect, action: () -> Void)] = []

    private let sceneSize: CGSize
    private let playerClass: PlayerClass?
    private let content = SKNode()
    private let gridCrop = SKCropNode()
    private let grid = SKNode()
    private var gridHeight: CGFloat = 0
    private var gridViewport: CGRect = .zero
    private var cards: [(id: UUID, frame: CGRect)] = []
    private var slots: [(type: ItemType, frame: CGRect)] = []
    private var popup: SKNode?

    // Прокрутка
    private var touchStart: CGPoint = .zero
    private var lastTouchY: CGFloat = 0
    private var didScroll = false
    private var scrollOffset: CGFloat = 0
    private var sort = BackpackSort.saved

    /// Раскладка «как в Diablo» (17.12.2026, по просьбе владельца): слева — манекен, надетое — слотами
    /// прямо на нём (шлем на голове, броня на груди, перчатки у левой руки, мод у правой, ботинки на
    /// ногах), под ним характеристики, сеты и навыки; справа — рюкзак. Координаты — от левого верхнего
    /// угла кадра 932×430, как у 2.0.1
    private enum Layout {
        static let titleY: CGFloat = 19.9
        /// Колонка манекена: центр и панель
        static let dollX: CGFloat = 200
        /// Панель до 386: под характеристиками внутри неё до четырёх строк сетов
        static let dollPanel = CGRect(x: 66, y: 38, width: 268, height: 348)
        /// Манекен: верх и рост (арт 67×134). Был 250 pt — ниже на 26 pt, чтобы сеты шли читаемым
        /// шрифтом, а не строкой в 4–5 pt под панелью (18.12.2026, жалоба владельца)
        static let mannequinTop: CGFloat = 46
        static let mannequinHeight: CGFloat = 224
        static let slotSize: CGFloat = 52
        /// Центры слотов на манекене (прежние точки, сжатые к верху манекена вместе с ним)
        static let slotCenters: [ItemType: CGPoint] = [
            .helmet: CGPoint(x: 200, y: 80), .armor: CGPoint(x: 200, y: 141),
            .gloves: CGPoint(x: 112, y: 189), .weaponMod: CGPoint(x: 288, y: 189),
            .boots: CGPoint(x: 200, y: 245),
        ]
        static let statsTop: CGFloat = 282
        static let statsStep: CGFloat = 14
        static let statsFont: CGFloat = 11
        /// Строки сетов: первая, шаг, шрифт; больше четырёх не бывает (у сетов по 4 вещи из 4 слотов)
        static let setLinesTop: CGFloat = 339
        static let setLineStep: CGFloat = 12.5
        static let setFont: CGFloat = 10
        /// Навыки — в панели по бокам от ботинок: ряд под панелью (y 408) на экранах ниже 430 pt (iPhone 17 — 402)
        /// наполовину уходил за край. Третий и четвёртый — справа
        static let skillY: CGFloat = 246
        static let skillXs: [CGFloat] = [92, 130, 270, 308]
        /// Рюкзак справа: 3 колонки
        static let gridLeft: CGFloat = 352
        static let backpackY: CGFloat = 52
        static let gridTop: CGFloat = 68
        static let gridBottom: CGFloat = 418
        static let columns = 3
        static let cardSize = CGSize(width: 164, height: 80)
        static let cardStepX: CGFloat = 172
        static let cardStepY: CGFloat = 86
        /// Вкладки над списком: левый край и ширина; сортировка рюкзака — справа от них
        static let tabs: [(x: CGFloat, width: CGFloat)] = [(352, 128), (485, 160), (650, 96)]
        static let tabHeight: CGFloat = 27
        static let sort = CGPoint(x: 806, y: 52)
        /// Кнопки сверху справа; «X» — на месте 2.0.1
        static let sellAll = CGPoint(x: 712, y: 21.7)
        static let close = CGPoint(x: 832, y: 21.7)
    }

    /// В портрете iPad раскладка 932 pt растянута по ширине экрана, рюкзак — до низа
    private static let designWidth: CGFloat = 880

    init(sceneSize: CGSize, playerClass: PlayerClass?, tab: Tab = .backpack, effects: [HeroEffect] = [],
         perks: [RunPerk] = [], notes: [RunNote] = [], companion: RunNote? = nil, borrowed: ProgressionData? = nil,
         stats: (([GameItem]) -> PlayerStats)? = nil) {
        self.tab = borrowed == nil ? tab : .hero
        self.borrowed = borrowed
        self.effects = effects
        self.perks = perks
        self.notes = notes
        self.companion = companion
        statsFor = stats ?? { PlayerStatsBuilder.build(playerClass: playerClass, equipped: $0) }
        let scale = ScreenLayout.scale(sceneSize, designWidth: Self.designWidth)
        self.sceneSize = ScreenLayout.virtualSize(sceneSize, scale: scale)
        self.playerClass = playerClass
        super.init()
        setScale(scale)
        isUserInteractionEnabled = true
        // Плотнее, чем было (0,82): сквозь затемнение проступали надписи HUD за строкой класса
        addChild(SKSpriteNode(color: Skin.ink(0, alpha: 0.9), size: self.sceneSize))
        addChild(content)
        rebuild()
        #if DEBUG
        // `-demoDetail N` — сразу карточка N-й вещи рюкзака (в текущем порядке); `-demoDetail armor` — надетой
        let args = ProcessInfo.processInfo.arguments
        // `-demoSellAll` — сразу окно «Продать всё»
        if args.contains("-demoSellAll") { showSellAll() }
        if let i = args.firstIndex(of: "-demoDetail"), i + 1 < args.count {
            if let n = Int(args[i + 1]) {
                let items = sorted(InventoryStore.data.backpack)
                if n < items.count { showDetail(items[n], equipped: false) }
            } else if let type = ItemType(rawValue: args[i + 1]), let item = InventoryStore.data.equipment[type] {
                showDetail(item, equipped: true)
            }
        }
        #endif
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Координаты скриншота (от левого верхнего угла 932×430) → узел; по горизонтали
    /// раскладка центрируется на экранах другой ширины
    private func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: x - 466, y: sceneSize.height / 2 - y)
    }

    /// iPhone — замеры IMG_0314 от верха; iPad (портрет) — рюкзак до низа экрана,
    /// навыки над полосой «домой»
    private func bottomY(_ iPhoneY: CGFloat, fromEnd: CGFloat) -> CGFloat {
        ScreenLayout.isPortrait(sceneSize) ? sceneSize.height - fromEnd : iPhoneY
    }

    private func label(_ text: String, size: CGFloat, bold: Bool = true, color: SKColor = Skin.ink(1),
                       align: SKLabelHorizontalAlignmentMode = .center) -> SKLabelNode {
        let label = SKLabelNode(fontNamed: Skin.font(bold: bold))
        label.text = text
        label.fontSize = size
        label.fontColor = color
        label.horizontalAlignmentMode = align
        label.verticalAlignmentMode = .center
        return label
    }

    private static func color(_ rarity: ItemRarity, alpha: CGFloat = 1) -> SKColor {
        let c = rarity.color
        return SKColor(red: c.r, green: c.g, blue: c.b, alpha: alpha)
    }

    // MARK: Построение

    private func rebuild() {
        content.removeAllChildren()
        cards.removeAll()
        slots.removeAll()
        regions.removeAll()
        let data = inventory

        let title = label(L("INVENTORY"), size: 20)
        title.position = p(Layout.dollX, Layout.titleY)
        content.addChild(title)
        buildClassBadge(left: Layout.gridLeft)

        let close = GameButton(title: "X", size: CGSize(width: 53, height: 40), fontSize: 16)
        close.position = p(Layout.close.x, Layout.close.y)
        close.role = .back
        close.onTap = { [weak self] in
            // Всё, что лежит в рюкзаке сейчас, — уже увиденное (метка «НОВОЕ» гаснет)
            if self?.borrowed == nil { InventoryStore.markAllSeen() }
            self?.onClose?()
        }
        content.addChild(close)

        if borrowed == nil {
            let sell = GameButton(title: L("SELL ALL"), size: CGSize(width: 116, height: 36),
                                  tint: SKColor(red: 1, green: 0.75, blue: 0.85, alpha: 1), fontSize: 13)
            sell.position = p(Layout.sellAll.x, Layout.sellAll.y)
            sell.onTap = { [weak self] in self?.showSellAll() }
            content.addChild(sell)
        }

        buildDoll(data)
        buildStats()

        buildTabs(data)
        buildSetLines()
        switch tab {
        case .backpack: buildGrid(sorted(data.backpack))
        case .hero: buildList(HeroTabNode(playerClass: playerClass, effects: effects, perks: perks, notes: notes, companion: companion,
                                         borrowed: borrowed))
        case .sets:
            buildList(SetsTabNode(playerClass: playerClass, onItem: { [weak self] in self?.showDetail($0, equipped: $1) },
                                  onWear: { [weak self] in self?.wear($0) }))
        }
        buildSkillBar()
    }

    /// Вкладки; на «Герой и баффы» — сколько всего действует временного, на «Сеты» — сколько вещей рюкзака
    /// добирают надетые сеты
    private func buildTabs(_ data: InventoryData) {
        let completing = Set(data.backpack.filter { EquipmentSets.wornCount(completedBy: $0, equipment: data.equipment) != nil }
            .map(\.templateId)).count
        let titles: [Tab: String] = [
            .backpack: L("Backpack (%d/%d)", data.backpack.count, InventoryStore.maxBackpackSize),
            .hero: L("Hero & buffs") + (effects.isEmpty ? "" : " (\(effects.count))"),
            .sets: L("Sets") + (completing == 0 ? "" : " (+\(completing))"),
        ]
        for (tab, place) in zip(Tab.allCases, Layout.tabs) where borrowed == nil || tab == .hero {
            let button = GameButton(title: titles[tab] ?? "", size: CGSize(width: place.width, height: Layout.tabHeight),
                                    tint: tab == self.tab ? DialogOverlay.green : nil, fontSize: 10.5)
            button.name = "tab"
            button.position = p((borrowed == nil ? place.x : Layout.gridLeft) + place.width / 2, Layout.backpackY)
            button.onTap = { [weak self] in self?.select(tab) }
            content.addChild(button)
        }
        guard tab == .backpack else { return }
        // Порядок показа рюкзака: слот → редкость → лучшие сначала (сохраняется в настройках)
        let sortButton = GameButton(title: L("SORT: %@", sort.title), size: CGSize(width: 104, height: 24), fontSize: 9.5)
        sortButton.position = p(Layout.sort.x, Layout.sort.y)
        sortButton.onTap = { [weak self] in
            guard let self else { return }
            self.sort = self.sort.next
            BackpackSort.saved = self.sort
            Haptics.light()
            self.scrollOffset = 0
            self.rebuild()
        }
        content.addChild(sortButton)
    }

    private func select(_ tab: Tab) {
        guard tab != self.tab, popup == nil else { return }
        self.tab = tab
        scrollOffset = 0
        rebuild()
    }

    /// «Надеть сет»: всё, чего не хватает и что лежит в рюкзаке
    private func wear(_ set: EquipmentSetID) {
        let data = InventoryStore.data
        for item in EquipmentSets.spares(of: set, equipment: data.equipment, backpack: data.backpack) {
            InventoryStore.equip(item.id)
        }
        Haptics.light()
        rebuild()
    }

    /// Манекен (`hud/doll_mannequin`) на тёмной панели и слоты на нём: рамка `hud/slot_frame`, внутри —
    /// надетая вещь с подсветкой цвета редкости или бледный значок слота (`hud/slot_<тип>`), пока пусто
    private func buildDoll(_ data: InventoryData) {
        let panelRect = Layout.dollPanel
        let panel = SKShapeNode(rect: CGRect(x: 0, y: 0, width: panelRect.width, height: panelRect.height), cornerRadius: 8)
        panel.position = p(panelRect.minX, panelRect.maxY)
        panel.fillColor = Skin.color("inventory.panel", SKColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 0.9))
        panel.strokeColor = Skin.ink(0.28, alpha: 1)
        panel.lineWidth = 1.5
        content.addChild(panel)

        let mannequin = SKSpriteNode(texture: Self.pixelTexture("doll_mannequin"))
        let aspect = mannequin.size.width / max(1, mannequin.size.height)
        mannequin.size = CGSize(width: Layout.mannequinHeight * aspect, height: Layout.mannequinHeight)
        mannequin.position = p(Layout.dollX, Layout.mannequinTop + Layout.mannequinHeight / 2)
        mannequin.alpha = 0.92
        content.addChild(mannequin)

        let size = Layout.slotSize
        for type in ItemType.allCases {
            guard let spot = Layout.slotCenters[type] else { continue }
            let center = p(spot.x, spot.y)
            let item = data.equipment[type]
            let slot = SKNode()
            slot.position = center
            slot.zPosition = 2
            content.addChild(slot)

            let frame = SKSpriteNode(texture: Self.pixelTexture("slot_frame"), size: CGSize(width: size, height: size))
            slot.addChild(frame)
            let inner = size * 0.74
            if let item {
                // Подсветка редкости: заливка и светящийся край внутреннего гнезда
                let glow = SKShapeNode(rectOf: CGSize(width: inner, height: inner), cornerRadius: 3)
                glow.fillColor = Self.color(item.rarity, alpha: 0.16)
                glow.strokeColor = Self.color(item.rarity, alpha: 0.9)
                glow.lineWidth = 1.5
                glow.glowWidth = 2
                glow.zPosition = 1
                slot.addChild(glow)
                let picture = icon(item, size: inner * 0.92)
                picture.zPosition = 2
                slot.addChild(picture)
                ColorMark.add(ColorMark(item.rarity), to: slot, at: CGPoint(x: -size / 2 + 11, y: size / 2 - 11), size: 13)
                if let fit = setFit(item) {
                    let marker = setFitMarker(fit, portrait: 0)
                    marker.position = CGPoint(x: size / 2 - 9, y: -size / 2 + 10)
                    marker.zPosition = 3
                    slot.addChild(marker)
                }
                // Сколько ещё вещей этого сета лежит в рюкзаке
                let spares = item.set.map { EquipmentSets.spares(of: $0, equipment: data.equipment, backpack: data.backpack).count } ?? 0
                if spares > 0 {
                    let badge = label("+\(spares)", size: 11, color: DialogOverlay.gold)
                    badge.position = CGPoint(x: size / 2 - 11, y: size / 2 - 11)
                    badge.zPosition = 3
                    TextPlate.addShadow(to: badge)
                    slot.addChild(badge)
                }
            } else {
                let ghost = SKSpriteNode(texture: Self.pixelTexture("slot_\(type.rawValue)"))
                let fit = inner * 0.78 / max(ghost.size.width, ghost.size.height)
                ghost.size = CGSize(width: ghost.size.width * fit, height: ghost.size.height * fit)
                ghost.alpha = 0.35
                ghost.zPosition = 1
                slot.addChild(ghost)
            }
            slots.append((type, CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)))
        }
    }

    /// Пиксельная текстура HUD без сглаживания при увеличении
    private static func pixelTexture(_ name: String) -> SKTexture {
        let texture = AssetStore.texture(.hud, name)
        texture.filteringMode = .nearest
        return texture
    }

    private func icon(_ item: GameItem, size: CGFloat) -> SKSpriteNode {
        let texture = AssetStore.optionalTexture(subdirectory: "items", item.iconName)
        let sprite = SKSpriteNode(texture: texture)
        if let texture {
            let aspect = texture.size().width / texture.size().height
            sprite.size = aspect >= 1 ? CGSize(width: size, height: size / aspect) : CGSize(width: size * aspect, height: size)
        }
        sprite.zPosition = 1
        return sprite
    }

    /// Характеристики героя — под манекеном, две колонки по четыре строки
    private func buildStats() {
        let s = statsFor(worn)
        let k = EnemyType.worldScale
        let left: [(String, String)] = [
            ("stat_hp", L("HP") + ": \(s.maxHP)"),
            ("stat_speed", L("SPD") + ": \(Int((s.moveSpeed / k).rounded()))"),
            ("stat_armor", L("ARM") + ": \(Int(s.armor.rounded()))"),
            ("stat_dodge", L("DDG") + ": \(Int((s.dodgeChance * 100).rounded()))%"),
        ]
        let right: [(String, String)] = [
            ("stat_crit", L("CRT") + ": \(Int((s.critChance * 100).rounded()))%"),
            ("stat_critdmg", L("C.D") + String(format: ": %.1fx", 1 + s.critDamage)),
            ("stat_damage", L("DMG") + ": \(Int((s.damageMult * 100).rounded()))%"),
            ("stat_firerate", L("F.R") + ": +\(Int(((s.fireRateMult - 1) * 100).rounded()))%"),
        ]
        let columnX: [CGFloat] = [Layout.dollPanel.minX + 18, Layout.dollX + 8]
        for (column, x) in [(left, columnX[0]), (right, columnX[1])] {
            for (row, entry) in column.enumerated() {
                let y = Layout.statsTop + CGFloat(row) * Layout.statsStep
                // Иконка характеристики (`UIIcon`, вместо эмодзи)
                if let icon = UIIcon.sprite(entry.0, size: Layout.statsFont) {
                    icon.position = p(x + 4, y)
                    content.addChild(icon)
                }
                let text = label(entry.1, size: Layout.statsFont, bold: false, align: .left)
                text.position = p(x + 16, y)
                text.fit(width: Layout.dollPanel.width / 2 - 34)
                content.addChild(text)
            }
        }
    }

    /// Окно прокрутки справа — общее для сетки рюкзака и списков вкладок; возвращает верх окна
    private func openViewport() -> CGFloat {
        let top = p(0, Layout.gridTop).y
        let bottom = p(0, bottomY(Layout.gridBottom, fromEnd: 62)).y
        // Только правая половина: перетаскивание по манекену рюкзак не листает
        let left = p(Layout.gridLeft - 6, 0).x
        gridViewport = CGRect(x: left, y: bottom, width: sceneSize.width / 2 - left, height: top - bottom)
        let mask = SKSpriteNode(color: .white, size: gridViewport.size)
        mask.position = CGPoint(x: gridViewport.midX, y: gridViewport.midY)
        gridCrop.maskNode = mask
        gridCrop.removeFromParent()
        grid.removeAllChildren()
        gridCrop.removeAllChildren()
        gridCrop.addChild(grid)
        content.addChild(gridCrop)
        return top
    }

    private func buildList(_ list: InventoryListNode) {
        let top = openViewport()
        let origin = CGPoint(x: p(Layout.gridLeft, 0).x, y: top - 4)
        list.position = origin
        grid.addChild(list)
        regions = list.regions.map { ($0.frame.offsetBy(dx: origin.x, dy: origin.y), $0.action) }
        gridHeight = list.height + 4
        scrollOffset = min(scrollOffset, maxScroll)
        grid.position.y = scrollOffset
    }

    private func buildGrid(_ items: [GameItem]) {
        let top = openViewport()
        let equipment = InventoryStore.data.equipment
        let w = Layout.cardSize.width, h = Layout.cardSize.height
        for (index, item) in items.enumerated() {
            let col = index % Layout.columns, row = index / Layout.columns
            let center = CGPoint(x: p(Layout.gridLeft + w / 2 + CGFloat(col) * Layout.cardStepX, 0).x,
                                 y: top - h / 2 - CGFloat(row) * Layout.cardStepY)
            let card = SKShapeNode(rectOf: Layout.cardSize, cornerRadius: 6)
            card.position = center
            switch item.rarity {
            case .common:
                card.fillColor = Skin.ink(0.1, alpha: 0.95)
                card.strokeColor = Skin.ink(0.3, alpha: 1)
            default:
                let c = item.rarity.color
                card.fillColor = SKColor(red: c.r * 0.18, green: c.g * 0.18, blue: c.b * 0.25 + 0.04, alpha: 0.95)
                card.strokeColor = Self.color(item.rarity, alpha: 0.85)
            }
            card.lineWidth = 1.2
            grid.addChild(card)

            // Добирает сет, который уже надет, — мигающая золотая рамка
            let wornOfSet = EquipmentSets.wornCount(completedBy: item, equipment: equipment)
            if wornOfSet != nil {
                let glow = SKShapeNode(rectOf: Layout.cardSize, cornerRadius: 6)
                glow.fillColor = DialogOverlay.gold.withAlphaComponent(0.1)
                glow.strokeColor = DialogOverlay.gold
                glow.lineWidth = 2.5
                glow.run(Self.pulse)
                card.addChild(glow)
            }

            let iconNode = icon(item, size: 34)
            iconNode.position = CGPoint(x: 0, y: h / 2 - 22)
            card.addChild(iconNode)

            // Цена продажи — в левом верхнем углу
            let price = label("\(item.value)", size: 8.5, color: DialogOverlay.gold, align: .left)
            price.position = CGPoint(x: -w / 2 + 7, y: h / 2 - 10)
            card.addChild(price)
            let coin = SKSpriteNode(texture: AssetStore.texture(.hud, "coin_icon"), size: CGSize(width: 7, height: 7))
            coin.position = CGPoint(x: price.frame.maxX + 6, y: price.position.y - 0.5)
            card.addChild(coin)
            // Закреплена — замок после цены; ещё не видели — «НОВОЕ» под ценой
            if InventoryStore.isLocked(item.id), let lock = UIIcon.sprite("lock", size: 11) {
                lock.position = CGPoint(x: coin.position.x + 12, y: price.position.y)
                lock.zPosition = 2
                card.addChild(lock)
            }
            if InventoryStore.isNew(item.id) {
                let fresh = label(L("NEW"), size: 7.5, color: DialogOverlay.gold, align: .left)
                fresh.position = CGPoint(x: -w / 2 + 7, y: h / 2 - 21)
                fresh.zPosition = 2
                card.addChild(fresh)
                fresh.run(.repeatForever(.sequence([.fadeAlpha(to: 0.45, duration: 0.6), .fadeAlpha(to: 1, duration: 0.6)])))
            }

            ColorMark.add(ColorMark(item.rarity), to: card, at: CGPoint(x: 27, y: h / 2 - 12), size: 13)

            // Лучше или хуже надетого в том же слоте (с учётом сет-бонусов)
            let delta = upgradeDelta(item)
            if abs(delta) >= 0.5 {
                let arrow = label(delta > 0 ? "▲" : "▼", size: 12, color: delta > 0 ? Self.better : Self.worse)
                arrow.position = CGPoint(x: w / 2 - 11, y: h / 2 - 11)
                card.addChild(arrow)
            }

            // Вещь из сета: портрет класса сета и ✓ — сет твоего класса, ½ — чужого (бонусы вполовину)
            if let fit = setFit(item) {
                let marker = setFitMarker(fit, portrait: 18)
                marker.position = CGPoint(x: w / 2 - 22, y: h / 2 - 29)
                card.addChild(marker)
            }

            let name = label(item.displayName, size: 9.5 * MetaStore.textScale)
            name.zPosition = 1
            // У вещи сета строкой ниже — какой это сет и сколько его надето
            name.position = CGPoint(x: 0, y: item.set == nil ? -12 : -5)
            if name.frame.width > w - 8 { name.setScale((w - 8) / name.frame.width) }
            card.addChild(name)

            let keyStats = item.stats.byContribution.prefix(2).map { ItemStats.shortText($0.key, $0.value) }
            let stats = label(keyStats.joined(separator: "  "), size: 8 * MetaStore.textScale, bold: false, color: Skin.ink(0.88, alpha: 1))
            stats.zPosition = 1
            stats.position = CGPoint(x: 0, y: item.set == nil ? -27 : -17)
            if stats.frame.width > w - 8 { stats.setScale((w - 8) / stats.frame.width) }
            card.addChild(stats)

            if let set = item.set {
                let total = Collection.pieces(of: set).count
                let worn = EquipmentSets.pieceCounts(equipped: Array(equipment.values))[set] ?? 0
                let progress = wornOfSet.map { "\($0)→\($0 + 1)/\(total)" } ?? "\(worn)/\(total)"
                let line = label("\(L(set.def.shortName)) \(progress)", size: 10,
                                 color: wornOfSet == nil ? Self.color(.set) : DialogOverlay.gold)
                line.position = CGPoint(x: 0, y: -30)
                line.zPosition = 1
                line.fit(width: w - 10, minScale: 0.9)
                card.addChild(line)
            }

            cards.append((item.id, CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)))
        }
        let rows = (items.count + Layout.columns - 1) / Layout.columns
        gridHeight = CGFloat(rows) * Layout.cardStepY
        scrollOffset = min(scrollOffset, maxScroll)
        grid.position.y = scrollOffset

        if items.isEmpty {
            let empty = label(L("Backpack is empty — loot drops from enemies and bosses"), size: 11, bold: false,
                              color: Skin.ink(0.7, alpha: 1))
            // По центру рюкзака, а не экрана: от центра экрана левая часть фразы уходила под маску
            // («‹ пуст — добыча…»); длинная фраза ужимается под ширину рюкзака
            empty.position = CGPoint(x: gridViewport.midX, y: top - 40)
            empty.fit(width: gridViewport.width - 16)
            grid.addChild(empty)
        }
    }

    private static let better = SKColor(red: 0.4, green: 0.95, blue: 0.45, alpha: 1)
    private static let worse = SKColor(red: 1, green: 0.4, blue: 0.4, alpha: 1)
    /// Сет чужого класса: бонусы ×½
    private static let half = SKColor(red: 1, green: 0.65, blue: 0.2, alpha: 1)

    /// Текущий класс справа от заголовка: портрет и «Класс: ИНЖЕНЕР» цветом класса; до первого босса — «Класс не выбран»
    private func buildClassBadge(left: CGFloat) {
        let right: CGFloat = Layout.sellAll.x - 66   // левый край «Продать всё»
        guard let playerClass else {
            let none = label(L("No class yet"), size: 11, bold: false, color: Skin.ink(0.7, alpha: 1), align: .left)
            none.position = p(left, Layout.titleY)
            none.fit(width: right - left)
            content.addChild(none)
            return
        }
        let portrait = classPortrait(playerClass, height: 30)
        portrait.position = p(left + portrait.size.width / 2, Layout.titleY)
        content.addChild(portrait)
        let textLeft = left + portrait.size.width + 6
        let name = label(L("Class: %@", playerClass.title), size: 11, color: playerClass.ringColor, align: .left)
        name.position = p(textLeft, Layout.titleY)
        name.fit(width: right - textLeft)
        content.addChild(name)
    }

    private func classPortrait(_ playerClass: PlayerClass, height: CGFloat) -> SKSpriteNode {
        let sprite = SKSpriteNode(texture: AssetStore.texture(.classes, "\(playerClass.rawValue)_icon"))
        let aspect = sprite.size.width / max(1, sprite.size.height)
        sprite.size = CGSize(width: height * aspect, height: height)
        return sprite
    }

    /// Сет вещи и класс героя: подходит ли (бонусы целиком) и для какого класса сет (nil — для всех).
    /// nil — вещь не из сета
    private func setFit(_ item: GameItem) -> (fits: Bool, target: PlayerClass?)? {
        guard let id = item.set else { return nil }
        let def = id.def
        let fits = EquipmentSets.multiplier(for: def, playerClassRaw: playerClass?.rawValue) >= 1
        return (fits, def.targetClass.flatMap(PlayerClass.init(rawValue:)))
    }

    /// Пометка вещи из сета: портрет класса сета (`portrait` — высота, 0 — без него) и ✓ / ½
    private func setFitMarker(_ fit: (fits: Bool, target: PlayerClass?), portrait: CGFloat) -> SKNode {
        let node = SKNode()
        node.zPosition = 2
        var markX: CGFloat = 0
        if portrait > 0, let target = fit.target {
            let sprite = classPortrait(target, height: portrait)
            sprite.position = CGPoint(x: -sprite.size.width / 2, y: 0)
            node.addChild(sprite)
            markX = 7
        }
        let mark = label(fit.fits ? "✓" : "½", size: 11, color: fit.fits ? Self.better : Self.half)
        mark.position = CGPoint(x: markX, y: portrait > 0 ? -portrait * 0.3 : 0)
        TextPlate.addShadow(to: mark)
        node.addChild(mark)
        return node
    }

    /// Надетое, если поставить `item` в его слот
    private func equipment(with item: GameItem?) -> [GameItem] {
        var e = InventoryStore.data.equipment
        if let item { e[item.type] = item }
        return ItemType.allCases.compactMap { e[$0] }
    }

    /// Насколько вырастет сила всей экипировки (вещи + сет-бонусы), если надеть `item`
    private func upgradeDelta(_ item: GameItem) -> Double {
        let cls = playerClass?.rawValue
        let now = EquipmentSets.totalStats(equipped: InventoryStore.equipped, playerClassRaw: cls).power
        return EquipmentSets.totalStats(equipped: equipment(with: item), playerClassRaw: cls).power - now
    }

    private func sorted(_ items: [GameItem]) -> [GameItem] {
        let rarityOrder: [ItemRarity] = [.set, .legendary, .rare, .magic, .common]
        func r(_ i: GameItem) -> Int { rarityOrder.firstIndex(of: i.rarity) ?? 0 }
        func s(_ i: GameItem) -> Int { ItemType.allCases.firstIndex(of: i.type) ?? 0 }
        switch sort {
        case .slot:
            return items.sorted { (s($0), r($0), -$0.stats.power) < (s($1), r($1), -$1.stats.power) }
        case .rarity:
            return items.sorted { (r($0), s($0), -$0.stats.power) < (r($1), s($1), -$1.stats.power) }
        case .best:
            let delta = Dictionary(uniqueKeysWithValues: items.map { ($0.id, upgradeDelta($0)) })
            return items.sorted { (-(delta[$0.id] ?? 0), s($0)) < (-(delta[$1.id] ?? 0), s($1)) }
        }
    }

    /// Сеты внизу панели манекена, по строке на сет, больше вещей — выше: «Берсерк 3/4: +8% шанса крита,
    /// +25% крит. урона» цветом сета; пока бонуса нет — серым, что даст вторая вещь. Раньше всё шло одной-двумя
    /// строками в 8 pt с ужатием под ширину — на телефоне выходило 4–5 pt, не читалось (18.12.2026)
    private func buildSetLines() {
        let counts = EquipmentSets.pieceCounts(equipped: worn)
        let cls = playerClass?.rawValue
        let width = Layout.dollPanel.width - 16
        let worn = EquipmentSets.all.enumerated()
            .compactMap { index, def in counts[def.id].map { (index, def, $0) } }
            .filter { $0.2 > 0 }
            .sorted { ($1.2, $0.0) < ($0.2, $1.0) }
        var rows: [(text: String, color: SKColor)] = []
        for (_, def, n) in worn {
            // Короткое имя (`shortName` в items.json): «Комплект чумного доктора» в строку не помещался
            let title = "\(L(def.shortName)) \(n)/\(Collection.pieces(of: def.id).count)"
            let half = EquipmentSets.multiplier(for: def, playerClassRaw: cls) < 1 ? " ×½" : ""
            let active = def.bonuses.filter { n >= $0.piecesRequired }.map { L($0.description) }
            if active.isEmpty, let next = def.bonuses.first {
                rows.append(("\(title) (\(next.piecesRequired): \(L(next.description)))\(half)", Skin.ink(0.7, alpha: 1)))
                continue
            }
            let bonuses = active.joined(separator: ", ")
            let one = "\(title): \(bonuses)\(half)"
            // Не влезает и при 85% шрифта — бонусы второй строкой («Ingeniero 3/4 ×½:» / «  +20% …, +25% …»)
            if label(one, size: Layout.setFont).frame.width * 0.85 <= width {
                rows.append((one, Self.color(.set)))
            } else {
                rows.append(("\(title)\(half):", Self.color(.set)))
                rows.append(("  " + bonuses, Self.color(.set)))
            }
        }
        for (index, row) in rows.prefix(4).enumerated() {
            let line = label(row.text, size: Layout.setFont, color: row.color, align: .left)
            line.position = p(Layout.dollPanel.minX + 8, Layout.setLinesTop + CGFloat(index) * Layout.setLineStep)
            line.fit(width: width, minScale: 0.8)
            if line.frame.width > width { line.setScale(width / line.frame.width) }
            content.addChild(line)
        }
    }

    private var maxScroll: CGFloat { max(0, gridHeight - gridViewport.height + 6) }

    private func buildSkillBar() {
        let hero = borrowed ?? ProgressionStore.data
        let ids = hero.skillLoadout.prefix(4)
        let c = Layout.dollX
        // iPad (портрет): места под панелью много — ряд внизу экрана
        let portrait = ScreenLayout.isPortrait(sceneSize)
        let row: [CGFloat] = ids.count > 3 ? [c - 60, c - 20, c + 20, c + 60] : [c - 40, c, c + 40]
        let xs = portrait ? row : Layout.skillXs
        for (index, id) in ids.enumerated() where index < xs.count {
            let center = p(xs[index], bottomY(Layout.skillY, fromEnd: 40))
            let box = SKShapeNode(rectOf: CGSize(width: 34, height: 34), cornerRadius: 6)
            box.name = "skill"
            box.position = center
            box.fillColor = Skin.ink(0.12, alpha: 0.95)
            box.strokeColor = Skin.ink(0.3, alpha: 1)
            box.zPosition = 3
            content.addChild(box)
            let iconNode = SKSpriteNode(texture: AssetStore.texture(.abilities, id), size: CGSize(width: 26, height: 26))
            iconNode.zPosition = 1
            box.addChild(iconNode)
            let count = label("\(hero.activeSkillCounts[id] ?? 0)", size: 9, color: DialogOverlay.gold)
            count.position = CGPoint(x: 11, y: -11)
            count.zPosition = 2
            box.addChild(count)
        }
    }

    // MARK: Карточка предмета

    /// Подписи характеристик — общие с карточками специализаций (`ItemStats.statText`)
    private static func number(_ key: String, _ value: Double) -> String { ItemStats.number(key, value) }
    private static func statText(_ key: String, _ value: Double) -> String { ItemStats.statText(key, value) }
    private static func statName(_ key: String) -> String { ItemStats.statName(key) }

    /// Строки карточки: характеристика вещи и разница с надетым в том же слоте.
    /// Для КД рывка меньше — лучше.
    private func statRows(_ item: GameItem, compare: Bool) -> [(text: String, textColor: SKColor, delta: String?, deltaColor: SKColor)] {
        let current = compare ? (InventoryStore.data.equipment[item.type]?.stats ?? .zero) : item.stats
        var rows: [(String, SKColor, String?, SKColor)] = []
        for f in ItemStats.fields {
            let v = item.stats[keyPath: f.path], c = current[keyPath: f.path]
            guard abs(v) > 0.0001 || abs(c) > 0.0001 else { continue }
            let d = v - c
            let good = f.key == "dashCooldown" ? d < 0 : d > 0
            let text = abs(v) > 0.0001 ? Self.statText(f.key, v) : "— \(Self.statName(f.key))"
            let textColor = abs(v) > 0.0001 ? Skin.ink(1) : Skin.ink(0.6, alpha: 1)
            let delta = compare && abs(d) > 0.0001 ? Self.number(f.key, d) : nil
            rows.append((text, textColor, delta, good ? Self.better : Self.worse))
        }
        return rows
    }

    /// Итог героя до и после: только изменившиеся (HP, SPD, ARM, DDG, CRT, C.D, DMG, F.R)
    private func heroChanges(_ item: GameItem) -> [(String, SKColor)] {
        let a = statsFor(InventoryStore.equipped)
        let b = statsFor(equipment(with: item))
        let k = EnemyType.worldScale
        func pct(_ x: CGFloat) -> Int { Int((x * 100).rounded()) }
        let pairs: [(String, Int, Int, String)] = [
            (L("HP"), a.maxHP, b.maxHP, ""),
            (L("SPD"), Int((a.moveSpeed / k).rounded()), Int((b.moveSpeed / k).rounded()), ""),
            (L("ARM"), Int(a.armor.rounded()), Int(b.armor.rounded()), ""),
            (L("DDG"), pct(a.dodgeChance), pct(b.dodgeChance), "%"),
            (L("CRT"), pct(a.critChance), pct(b.critChance), "%"),
            (L("C.D"), pct(1 + a.critDamage), pct(1 + b.critDamage), "%"),
            (L("DMG"), pct(a.damageMult), pct(b.damageMult), "%"),
            (L("F.R"), pct(a.fireRateMult), pct(b.fireRateMult), "%"),
        ]
        return pairs.filter { $0.1 != $0.2 }.map {
            ("\($0.0) \($0.1)\($0.3)→\($0.2)\($0.3)", $0.2 > $0.1 ? Self.better : Self.worse)
        }
    }

    /// Блок сета в карточке: «Toxicologist Set — 2/4 equipped» и бонусы (собранные — зелёные)
    private func setLines(_ item: GameItem, equipped: Bool) -> [(String, SKColor)] {
        guard let id = item.set else { return [] }
        let def = id.def
        let pieces = equipped ? InventoryStore.equipped : equipment(with: item)
        let n = EquipmentSets.pieceCounts(equipped: pieces)[id] ?? 0
        var lines: [(String, SKColor)] = [(equipped ? L("%@ — %d/4", L(def.name), n) : L("%@ — %d/4 if equipped", L(def.name), n), Self.color(.set))]
        if let fit = setFit(item) {
            let text = fit.target.map { L("Set for: %@", $0.title) + (fit.fits ? " ✓" : "") } ?? L("Set for any class ✓")
            lines.append((text, fit.fits ? Self.better : Self.half))
        }
        for tier in def.bonuses {
            let on = n >= tier.piecesRequired
            lines.append((L("%d pcs: %@", tier.piecesRequired, L(tier.description)), on ? Self.better : Skin.ink(0.6, alpha: 1)))
        }
        if EquipmentSets.multiplier(for: def, playerClassRaw: playerClass?.rawValue) < 1 {
            lines.append((L("Other class: bonuses ×½"), Skin.ink(0.7, alpha: 1)))
        }
        // Остальное от этого сета, что уже лежит в рюкзаке
        let data = InventoryStore.data
        let spares = EquipmentSets.spares(of: id, equipment: data.equipment, backpack: data.backpack).filter { $0.type != item.type }
        if !spares.isEmpty {
            lines.append((L("In backpack: %@", spares.map(\.type.title).joined(separator: ", ")), DialogOverlay.gold))
        }
        return lines
    }

    /// Фон карточки вещи (`hud/item_card`, Codex 10.12.2026, art/item-card): шапка с гнездом под иконку
    /// и лоток под кнопки не растягиваются, тянется полоса середины. Доли — по высоте исходника 1194 px.
    private enum Card {
        static let pt: CGFloat = 0.27            // pt на пиксель исходника шириной 1179
        static let width: CGFloat = 1179 * pt
        static let topPx: CGFloat = 660, midPx: CGFloat = 40, bottomPx: CGFloat = 494, totalPx: CGFloat = 1194
        static var top: CGFloat { topPx * pt }
        static var bottom: CGFloat { bottomPx * pt }
        static let socketY: CGFloat = 255 * pt   // центр гнезда от верха
        static let socketInner: CGFloat = 56
        static let bodyTop: CGFloat = 580 * pt   // под разделителем шапки
        static let footer: CGFloat = 314 * pt    // лоток снизу
        static let buttonY: CGFloat = 51.7       // центр кнопок от низа
        /// Низ карточки на месте при любой высоте — кнопки всегда в одной точке (UI-тесты тапают по ним)
        static let bottomEdge: CGFloat = -196
    }

    private func cardBackground(height: CGFloat) -> SKNode {
        let node = SKNode()
        let texture = AssetStore.texture(.hud, "item_card")
        let t = Card.totalPx
        let pieces: [(CGRect, CGFloat, CGFloat)] = [   // (часть текстуры, высота, центр от верха)
            (CGRect(x: 0, y: (t - Card.topPx) / t, width: 1, height: Card.topPx / t), Card.top, Card.top / 2),
            (CGRect(x: 0, y: Card.bottomPx / t, width: 1, height: Card.midPx / t), height - Card.top - Card.bottom,
             Card.top + (height - Card.top - Card.bottom) / 2),
            (CGRect(x: 0, y: 0, width: 1, height: Card.bottomPx / t), Card.bottom, height - Card.bottom / 2),
        ]
        for (rect, h, center) in pieces where h > 0 {
            let sprite = SKSpriteNode(texture: SKTexture(rect: rect, in: texture), size: CGSize(width: Card.width, height: h + 0.5))
            sprite.position = CGPoint(x: 0, y: height / 2 - center)
            node.addChild(sprite)
        }
        return node
    }

    private func showDetail(_ item: GameItem, equipped: Bool) {
        let compare = !equipped && InventoryStore.data.equipment[item.type] != nil
        let rows = Array(statRows(item, compare: compare).prefix(7))
        let sets = setLines(item, equipped: equipped)
        let hero = equipped ? [] : heroChanges(item)
        let heroLines = hero.isEmpty ? 0 : (hero.count + 3) / 4

        // Высота по содержимому: шапка, строки, сет, итог героя, лоток с кнопками
        var body: CGFloat = 30 + CGFloat(rows.count) * 15
        if compare { body += 14 }
        if !sets.isEmpty { body += 8 + CGFloat(sets.count) * 13 }
        if heroLines > 0 { body += 10 + CGFloat(heroLines) * 14 }
        let height = max(Card.top + Card.bottom + 20, Card.bodyTop + body + 6 + Card.footer)
        let maxHeight = sceneSize.height / 2 - Card.bottomEdge - 8

        let node = DialogOverlay(sceneSize: sceneSize, dim: 0.6)
        node.zPosition = 50
        let panel = SKNode()
        panel.zPosition = 1
        // Слишком длинная карточка (много характеристик и сет) ужимается целиком, низ остаётся на месте
        let k = min(MetaStore.textScale, maxHeight / height)
        panel.setScale(k)
        panel.position = CGPoint(x: 0, y: Card.bottomEdge + height * k / 2)
        node.addChild(panel)
        let background = cardBackground(height: height)
        background.zPosition = -1   // ниже текста: у сцены ignoresSiblingOrder, порядок добавления не держит слои
        panel.addChild(background)

        let topY = height / 2
        // Иконка в гнезде шапки, рамка гнезда — цветом редкости
        let socket = SKShapeNode(rectOf: CGSize(width: Card.socketInner, height: Card.socketInner), cornerRadius: 4)
        socket.position = CGPoint(x: 0, y: topY - Card.socketY)
        socket.fillColor = .clear
        socket.strokeColor = Self.color(item.rarity, alpha: 0.9)
        socket.lineWidth = 1.5
        socket.zPosition = 1
        panel.addChild(socket)
        let iconNode = icon(item, size: 44)
        iconNode.position = socket.position
        iconNode.zPosition = 2
        panel.addChild(iconNode)

        // Замок: закреплённую вещь не продают ни кнопкой, ни «Продать всё»
        let locked = InventoryStore.isLocked(item.id)
        let lock = GameButton(title: "", size: CGSize(width: 40, height: 34), tint: locked ? DialogOverlay.gold : nil, icon: "lock")
        lock.position = CGPoint(x: Card.socketInner / 2 + 48, y: socket.position.y)
        lock.zPosition = 3
        lock.alpha = locked ? 1 : 0.55
        lock.onTap = { [weak self] in
            InventoryStore.toggleLock(item.id)
            Haptics.light()
            self?.closePopup(rebuild: true)
            self?.showDetail(item, equipped: equipped)
        }
        panel.addChild(lock)

        // Поля от внутреннего края рамки: плашка шапки ~267 pt, текст не шире 246 pt
        let textWidth = Card.width - 72
        var y = topY - 120
        let name = label(item.displayName, size: 14, color: Self.color(item.rarity))
        name.position = CGPoint(x: 0, y: y)
        if name.frame.width > textWidth { name.setScale(textWidth / name.frame.width) }
        panel.addChild(name)
        y -= 15
        let type = label("\(item.type.title) · \(item.rarity.title)", size: 9, bold: false, color: Skin.ink(0.75, alpha: 1))
        type.position = CGPoint(x: 0, y: y)
        panel.addChild(type)

        // Описание — первой строкой под шапкой (в шапке под гнездом место только на имя и тип)
        y = topY - Card.bodyTop - 13
        let desc = label(item.itemDescription, size: 8.5, bold: false, color: Skin.ink(0.7, alpha: 1))
        desc.position = CGPoint(x: 0, y: y)
        if desc.frame.width > textWidth { desc.setScale(textWidth / desc.frame.width) }
        panel.addChild(desc)
        y -= 17
        let left = -Card.width / 2 + 34, right = Card.width / 2 - 34
        if compare {
            let vs = label(L("vs equipped"), size: 8.5, bold: false, color: Skin.ink(0.65, alpha: 1), align: .right)
            vs.position = CGPoint(x: right, y: y)
            panel.addChild(vs)
            y -= 14
        }
        for row in rows {
            let text = label(row.text, size: 10.5, color: row.textColor, align: .left)
            text.position = CGPoint(x: left, y: y)
            panel.addChild(text)
            if let delta = row.delta {
                let d = label(delta, size: 10.5, color: row.deltaColor, align: .right)
                d.position = CGPoint(x: right, y: y)
                panel.addChild(d)
            }
            y -= 15
        }

        if !sets.isEmpty {
            y -= 8
            for (text, color) in sets {
                let line = label(text, size: 9.5, bold: color == Self.color(.set), color: color, align: .left)
                line.position = CGPoint(x: left, y: y)
                if line.frame.width > right - left { line.setScale((right - left) / line.frame.width) }
                panel.addChild(line)
                y -= 13
            }
        }

        if heroLines > 0 {
            y -= 10
            for lineIndex in 0..<heroLines {
                let chunk = hero[(lineIndex * 4)..<min(hero.count, lineIndex * 4 + 4)]
                // Каждая пара «было→стало» своим цветом; строка по центру
                let parts = chunk.map { label($0.0, size: 9, color: $0.1) }
                let gap: CGFloat = 10
                let total = parts.reduce(0) { $0 + $1.frame.width } + gap * CGFloat(max(0, parts.count - 1))
                let fit = min(1, (right - left) / total)
                var x = -total * fit / 2
                for part in parts {
                    part.setScale(fit)
                    part.horizontalAlignmentMode = .left
                    part.position = CGPoint(x: x, y: y)
                    panel.addChild(part)
                    x += part.frame.width + gap * fit
                }
                y -= 14
            }
        }

        let bottom = -height / 2 + Card.buttonY
        if equipped {
            let unequip = GameButton(title: L("UNEQUIP"), size: CGSize(width: 112, height: 32), fontSize: 11)
            unequip.position = CGPoint(x: -62, y: bottom)
            unequip.zPosition = 2
            unequip.onTap = { [weak self] in
                InventoryStore.unequip(item.type)
                self?.closePopup(rebuild: true)
            }
            panel.addChild(unequip)
        } else {
            let equip = GameButton(title: L("EQUIP"), size: CGSize(width: 80, height: 32),
                                   tint: DialogOverlay.green, fontSize: 11)
            equip.position = CGPoint(x: -86, y: bottom)
            equip.role = .main
            equip.zPosition = 2
            equip.onTap = { [weak self] in
                InventoryStore.equip(item.id)
                Haptics.light()
                self?.closePopup(rebuild: true)
            }
            panel.addChild(equip)
            let sell = GameButton(title: L("SELL %d", item.value), size: CGSize(width: 80, height: 32),
                                  tint: DialogOverlay.gold, fontSize: 11)
            sell.position = CGPoint(x: 0, y: bottom)
            sell.zPosition = 2
            sell.onTap = { [weak self] in
                InventoryStore.sell(item.id)
                SFXManager.shared.play(.pickupCoin)
                self?.closePopup(rebuild: true)
            }
            sell.isEnabled = !locked
            panel.addChild(sell)
        }
        let close = GameButton(title: L("CLOSE"), size: CGSize(width: 80, height: 32), fontSize: 11)
        close.position = CGPoint(x: equipped ? 62 : 86, y: bottom)
        close.role = .back
        close.zPosition = 2
        close.onTap = { [weak self] in self?.closePopup(rebuild: false) }
        panel.addChild(close)

        addChild(node)
        popup = node
    }

    /// «Sell items by rarity»
    private func showSellAll() {
        let node = DialogOverlay(sceneSize: sceneSize, dim: 0.7)
        node.zPosition = 50
        node.addLabel(L("SELL ALL"), y: 110, size: 24, bold: true)
        node.addLabel(L("Sell items by rarity · locked items are kept"), y: 80, size: 12, color: Skin.ink(0.75, alpha: 1))
        let rarities: [ItemRarity] = [.common, .magic, .rare, .legendary]
        for (index, rarity) in rarities.enumerated() {
            let count = InventoryStore.sellable(rarities: [rarity]).count
            let x = CGFloat(index) * 140 - 210
            let button = node.addButton("\(rarity.title) (\(count))", at: CGPoint(x: x, y: 20),
                                        size: CGSize(width: 130, height: 44), tint: Self.color(rarity)) { [weak self] in
                let coins = InventoryStore.sellAll(rarities: [rarity])
                if coins > 0 { SFXManager.shared.play(.pickupCoin) }
                self?.closePopup(rebuild: true)
            }
            button.isEnabled = count > 0
        }
        // Всё, кроме сетовых и закреплённых: первое нажатие показывает выручку, второе продаёт
        let all = Set(rarities)
        let everything = InventoryStore.sellable(rarities: all)
        var armed = false
        var sellEverything: GameButton?
        sellEverything = node.addButton(L("ALL EXCEPT SET (%d)", everything.count), at: CGPoint(x: -100, y: -45),
                                        size: CGSize(width: 260, height: 44), tint: DialogOverlay.red) { [weak self] in
            guard armed else {
                armed = true
                sellEverything?.setTitle(L("SURE? +%d coins", InventoryStore.price(everything)))
                Haptics.light()
                return
            }
            let coins = InventoryStore.sellAll(rarities: all)
            if coins > 0 { SFXManager.shared.play(.pickupCoin) }
            self?.closePopup(rebuild: true)
        }
        sellEverything?.isEnabled = !everything.isEmpty
        node.addButton(L("CANCEL"), at: CGPoint(x: 120, y: -45), size: CGSize(width: 160, height: 44), role: .back) { [weak self] in
            self?.closePopup(rebuild: false)
        }
        addChild(node)
        popup = node
    }

    private func closePopup(rebuild shouldRebuild: Bool) {
        popup?.removeFromParent()
        popup = nil
        if shouldRebuild { rebuild() }
    }

    // MARK: Выбор без пальца

    var focusScroll: (node: SKNode, viewport: CGRect)? { (grid, gridViewport) }

    func focusScroll(by delta: CGFloat) {
        scrollOffset = max(0, min(maxScroll, scrollOffset + delta))
        grid.position.y = scrollOffset
    }

    var focusAreas: [FocusArea] {
        guard popup == nil else { return [] }
        let worn = slots.compactMap { slot in
            inventory.equipment[slot.type].map { item in
                FocusArea(rect: slot.frame, space: content) { [weak self] in self?.showDetail(item, equipped: true) }
            }
        }
        return worn + regions.map { FocusArea(rect: $0.frame, space: grid, action: $0.action) } + cards.map { card in
            FocusArea(rect: card.frame, space: grid) { [weak self] in
                guard let item = InventoryStore.data.backpack.first(where: { $0.id == card.id }) else { return }
                self?.showDetail(item, equipped: false)
            }
        }
    }

    // MARK: Касания (прокрутка и тапы)

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let point = touches.first?.location(in: self) else { return }
        touchStart = point
        lastTouchY = point.y
        didScroll = false
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard popup == nil, let point = touches.first?.location(in: self) else { return }
        if abs(point.y - touchStart.y) > 8 { didScroll = true }
        guard didScroll, gridViewport.contains(touchStart) else { return }
        scrollOffset = max(0, min(maxScroll, scrollOffset + point.y - lastTouchY))
        grid.position.y = scrollOffset
        lastTouchY = point.y
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard popup == nil, !didScroll, let point = touches.first?.location(in: self) else { return }
        if let slot = slots.first(where: { $0.frame.contains(point) }),
           let item = inventory.equipment[slot.type] {
            showDetail(item, equipped: true)
            return
        }
        guard gridViewport.contains(point) else { return }
        let gridPoint = CGPoint(x: point.x, y: point.y - scrollOffset)
        if let region = regions.first(where: { $0.frame.contains(gridPoint) }) {
            region.action()
            return
        }
        if let card = cards.first(where: { $0.frame.contains(gridPoint) }),
           let item = InventoryStore.data.backpack.first(where: { $0.id == card.id }) {
            showDetail(item, equipped: false)
        }
    }
}
