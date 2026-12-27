import SpriteKit

/// Временный эффект на герое для вкладки «Герой и баффы»: бафф сундука, навыка или вражеский статус
struct HeroEffect {
    /// Картинка `buffs/<icon>`
    let icon: String
    let title: String
    let details: String
    let remaining: TimeInterval
    var harmful = false
}

extension PlayerBuff {
    /// Имя без пояснения: «ADRENALINE: SPEED & FIRE RATE» → «ADRENALINE» (в пакете имя может быть своё — «КРЕПКИЙ КОФЕ: …»)
    var shortTitle: String {
        title.split(separator: ":").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? title
    }

    /// Что делает, с числами (числа — `PlayerEntity`: effective…Mult, takeDamage, tick, didDealDamage)
    var details: String {
        switch self {
        case .adrenaline: return L("+50% move and attack speed")
        case .defence: return L("Damage taken is halved")
        case .regeneration: return L("Restores %d%% of max health per second", 5)
        case .unstoppable: return L("Stun, slow and freeze don't affect you")
        case .vampirism: return L("Heals for %d%% of the damage you deal", 5)
        case .infiniteAmmo: return L("Ammo doesn't run out")
        }
    }
}

extension StatusKind {
    var title: String {
        switch self {
        case .burn: return L("Burning")
        case .poison: return L("Poisoned")
        case .slow: return L("Slowed")
        case .frozen: return L("Frozen")
        case .stun: return L("Stunned")
        }
    }

    var details: String {
        switch self {
        case .burn, .poison: return L("-%d health per second", Int(dps))
        case .slow: return L("Move speed is halved")
        case .frozen, .stun: return L("Can't move or attack")
        }
    }
}

extension PlayerEntity {
    /// Всё временное, что действует сейчас: сначала баффы (дольше — выше), потом вражеские статусы
    var heroEffects: [HeroEffect] {
        var good = PlayerBuff.allCases.filter(has).map {
            HeroEffect(icon: $0.iconName, title: $0.shortTitle, details: $0.details, remaining: remaining($0))
        }
        if shoutRemaining > 0 {
            good.append(HeroEffect(icon: "hd_unstoppable", title: SkillDef.named("battle_shout").map { L($0.name) } ?? L("Guard"),
                                   details: L("+50% damage, damage taken is halved"), remaining: shoutRemaining))
        }
        if guardRemaining > 0 {
            good.append(HeroEffect(icon: "hd_defence", title: L("Guard"), details: L("Damage taken is halved"),
                                   remaining: guardRemaining))
        }
        if let boost {
            func percent(_ mult: CGFloat) -> Int { Int(((mult - 1) * 100).rounded()) }
            let parts = [boost.damage > 1 ? L("+%d%% damage", percent(boost.damage)) : nil,
                         boost.attackSpeed > 1 ? L("+%d%% attack speed", percent(boost.attackSpeed)) : nil].compactMap { $0 }
            good.append(HeroEffect(icon: boost.icon, title: boost.title, details: parts.joined(separator: ", "), remaining: boostRemaining))
        }
        let bad = statuses.active.values.map {
            HeroEffect(icon: $0.kind.hudIconName, title: $0.kind.title, details: $0.kind.details,
                       remaining: $0.remaining, harmful: true)
        }
        return good.sorted { $0.remaining > $1.remaining } + bad.sorted { $0.remaining > $1.remaining }
    }
}

/// Прокручиваемый список вкладки инвентаря. Начало координат — левый верхний угол, строки идут вниз (y < 0).
/// Касания ведёт `InventoryOverlay`: кнопки внутри списка не ловят их сами (иначе уехавшая под маску кнопка
/// нажималась бы), а нажимаемые места лежат в `regions`
class InventoryListNode: SKNode {
    static let width: CGFloat = 504
    static var titleFont: CGFloat { 11 * MetaStore.textScale }
    static var detailFont: CGFloat { 9.5 * MetaStore.textScale }
    static var lineStep: CGFloat { 12.5 * MetaStore.textScale }

    fileprivate(set) var height: CGFloat = 0
    fileprivate(set) var regions: [(frame: CGRect, action: () -> Void)] = []

    fileprivate func text(_ text: String, size: CGFloat, bold: Bool = true, color: SKColor = Skin.ink(1),
                          align: SKLabelHorizontalAlignmentMode = .left) -> SKLabelNode {
        let label = SKLabelNode(fontNamed: Skin.font(bold: bold))
        label.text = text
        label.fontSize = size
        label.fontColor = color
        label.horizontalAlignmentMode = align
        label.verticalAlignmentMode = .center
        label.zPosition = 2
        return label
    }

    fileprivate func panel(_ rect: CGRect, stroke: SKColor) {
        let shape = SKShapeNode(rect: rect, cornerRadius: 6)
        shape.fillColor = Skin.ink(0.1, alpha: 0.95)
        shape.strokeColor = stroke
        shape.lineWidth = 1.2
        addChild(shape)
    }

    fileprivate func header(_ title: String) {
        let label = text(title, size: 10.5, color: DialogOverlay.gold)
        label.position = CGPoint(x: 2, y: -height - 9)
        label.fit(width: Self.width - 4, minScale: 0.86)
        addChild(label)
        height += 21
    }

    fileprivate func note(_ string: String) {
        for line in ChoiceCard.wrap([string], font: Skin.font(bold: false), size: 10, width: Self.width - 8) {
            let label = text(line, size: 10, bold: false, color: Skin.ink(0.7, alpha: 1))
            label.position = CGPoint(x: 2, y: -height - 8)
            addChild(label)
            height += 14
        }
        height += 8
    }
}

/// Строка усилений забега сверх самих усилений: собранное сочетание, эволюция оружия, проклятие события
struct RunNote {
    let texture: SKTexture?
    let title: String
    let details: String
    var badge: String?
    var harmful = false
    /// Действует прямо сейчас, а не до конца забега (погода, время суток) — в раздел «Сейчас действует»
    var now = false
}

/// Вкладка «Герой и баффы»: что действует прямо сейчас и сколько осталось, усиления забега, класс с его
/// мастерством и специализациями
final class HeroTabNode: InventoryListNode {
    private struct Entry {
        var texture: SKTexture?
        let title: String
        let details: [String]
        /// Справа: «12 с», «×2»
        var badge: String?
        var color: SKColor = Skin.ink(1)
    }

    private static let harmful = SKColor(red: 1, green: 0.45, blue: 0.4, alpha: 1)

    /// `borrowed` — герой недели: мастерство и специализации показываются его, а не игрока
    init(playerClass: PlayerClass?, effects: [HeroEffect], perks: [RunPerk], notes: [RunNote] = [], companion: RunNote? = nil,
         borrowed: ProgressionData? = nil) {
        super.init()
        if borrowed != nil { note(L("This hero is the same for everyone. Your gear and upgrades wait for you outside.")) }
        let current = notes.filter(\.now), notes = notes.filter { !$0.now }
        header(L("ACTIVE NOW"))
        if effects.isEmpty, current.isEmpty {
            note(L("No temporary buffs right now. They drop from chests inside crates."))
        } else {
            entries(current.map {
                Entry(texture: $0.texture, title: $0.title, details: [$0.details], badge: $0.badge, color: DialogOverlay.gold)
            } + effects.map {
                Entry(texture: AssetStore.texture(.buffs, $0.icon), title: $0.title, details: [$0.details],
                      badge: L("%d s", max(1, Int($0.remaining.rounded(.up)))),
                      color: $0.harmful ? Self.harmful : Skin.ink(1))
            })
        }
        header(L("BOOSTS OF THIS RUN"))
        if perks.isEmpty, notes.isEmpty {
            note(GameRules.current.perkChoice == nil ? L("No boosts yet. Defeat a boss to choose one.")
                                                     : L("No boosts yet. Clear waves to choose one."))
        } else {
            var unique: [RunPerk] = []
            for perk in perks where !unique.contains(perk) { unique.append(perk) }
            // Сначала сочетания, эволюция и проклятия — их меньше, и они важнее
            entries(notes.map {
                Entry(texture: $0.texture, title: $0.title, details: [$0.details], badge: $0.badge,
                      color: $0.harmful ? Self.harmful : DialogOverlay.gold)
            } + unique.map { perk in
                let count = perks.filter { $0 == perk }.count
                return Entry(texture: UIIcon.texture(perk.icon), title: perk.title, details: [perk.details],
                             badge: count > 1 ? "×\(count)" : nil)
            })
        }
        if let companion {
            header(L("COMPANION"))
            entries([Entry(texture: companion.texture, title: companion.title, details: [companion.details], badge: companion.badge)])
        }
        header(L("CLASS"))
        if let playerClass { buildClass(playerClass, hero: borrowed ?? ProgressionStore.data) } else { note(L("No class yet")) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildClass(_ playerClass: PlayerClass, hero: ProgressionData) {
        let kills = hero.classKills[playerClass.rawValue] ?? 0
        let level = ClassMastery.level(kills: kills)
        var list = [Entry(texture: AssetStore.texture(.classes, "\(playerClass.rawValue)_icon"), title: playerClass.title,
                          details: playerClass.def.card.map { L($0) }, color: playerClass.ringColor)]
        list.append(Entry(texture: UIIcon.texture("medal"), title: L("Mastery"),
                          details: [ClassMastery.summary(kills: kills)], badge: "\(level)/\(ClassMastery.maxLevel)"))
        for spec in ClassSpecs.path(playerClass, hero) {
            list.append(Entry(texture: AssetStore.optionalTexture(subdirectory: "classes", spec.icon), title: L(spec.name),
                              details: [L(spec.description)] + (spec.skillNote.isEmpty ? [] : [L(spec.skillNote)])))
        }
        for perk in ClassMastery.perks(playerClass) where perk.level <= level {
            list.append(Entry(texture: UIIcon.texture("check"), title: perk.title, details: [perk.details]))
        }
        entries(list)
    }

    /// Карточки в две колонки; высота ряда — по большей
    private func entries(_ list: [Entry]) {
        let gap: CGFloat = 8, columnWidth = (Self.width - gap) / 2, textLeft: CGFloat = 40
        let textWidth = columnWidth - textLeft - 8
        for start in stride(from: 0, to: list.count, by: 2) {
            let row = list[start..<min(list.count, start + 2)]
            let details = row.map { ChoiceCard.wrap($0.details, font: Skin.font(bold: false), size: Self.detailFont, width: textWidth) }
            let rowHeight = max(38, 22 + CGFloat(details.map(\.count).max() ?? 1) * Self.lineStep + 5)
            for (column, entry) in row.enumerated() {
                let x = CGFloat(column) * (columnWidth + gap)
                panel(CGRect(x: x, y: -height - rowHeight, width: columnWidth, height: rowHeight),
                      stroke: entry.color == Self.harmful ? Self.harmful : Skin.ink(0.3, alpha: 1))
                if let texture = entry.texture {
                    let icon = SKSpriteNode(texture: texture)
                    let k = 28 / max(1, max(icon.size.width, icon.size.height))
                    icon.size = CGSize(width: icon.size.width * k, height: icon.size.height * k)
                    icon.position = CGPoint(x: x + 20, y: -height - rowHeight / 2)
                    icon.zPosition = 2
                    addChild(icon)
                }
                var titleWidth = textWidth
                if let badge = entry.badge {
                    let label = text(badge, size: Self.titleFont, color: DialogOverlay.gold, align: .right)
                    label.position = CGPoint(x: x + columnWidth - 8, y: -height - 12)
                    addChild(label)
                    titleWidth -= label.frame.width + 6
                }
                let title = text(entry.title, size: Self.titleFont, color: entry.color)
                title.position = CGPoint(x: x + textLeft, y: -height - 12)
                title.fit(width: titleWidth, minScale: 0.82)
                addChild(title)
                for (i, line) in details[column].enumerated() {
                    let label = text(line, size: Self.detailFont, bold: false, color: Skin.ink(0.82, alpha: 1))
                    label.position = CGPoint(x: x + textLeft, y: -height - 26 - CGFloat(i) * Self.lineStep)
                    addChild(label)
                }
            }
            height += rowHeight + 6
        }
        height += 4
    }
}

/// Вкладка «Сеты»: все сеты, от которых есть хоть одна вещь. По каждому — четыре гнезда (надето — зелёное, лежит
/// в рюкзаке — золотое, нет — бледное), бонусы (действующие — зелёные) и «Надеть сет», если вещей хватает на бонус
final class SetsTabNode: InventoryListNode {
    private static let on = SKColor(red: 0.4, green: 0.95, blue: 0.45, alpha: 1)
    private static let half = SKColor(red: 1, green: 0.65, blue: 0.2, alpha: 1)

    init(playerClass: PlayerClass?, onItem: @escaping (GameItem, _ equipped: Bool) -> Void,
         onWear: @escaping (EquipmentSetID) -> Void) {
        super.init()
        let equipment = InventoryStore.data.equipment, backpack = InventoryStore.data.backpack
        let counts = EquipmentSets.pieceCounts(equipped: InventoryStore.equipped)
        let rows = EquipmentSets.all.enumerated().map { index, def in
            (index: index, def: def, worn: counts[def.id] ?? 0,
             spares: EquipmentSets.spares(of: def.id, equipment: equipment, backpack: backpack))
        }.filter { $0.worn > 0 || !$0.spares.isEmpty }
            .sorted { ($1.worn, $1.spares.count, $0.index) < ($0.worn, $0.spares.count, $1.index) }
        guard !rows.isEmpty else {
            note(L("No set items yet. Wear 2 and 3 pieces of one set to get its bonuses."))
            return
        }
        legend()
        for row in rows {
            build(row.def, worn: row.worn, spares: row.spares, equipment: equipment, playerClass: playerClass,
                  onItem: onItem, onWear: onWear)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func legend() {
        var x: CGFloat = 2
        for (title, color) in [(L("worn"), Self.on), (L("in backpack"), DialogOverlay.gold), (L("missing"), Skin.ink(0.45, alpha: 1))] {
            let dot = SKShapeNode(rectOf: CGSize(width: 9, height: 9), cornerRadius: 2)
            dot.fillColor = color
            dot.strokeColor = .clear
            dot.position = CGPoint(x: x + 5, y: -height - 8)
            addChild(dot)
            let label = text(title, size: 10, bold: false, color: Skin.ink(0.85, alpha: 1))
            label.position = CGPoint(x: x + 14, y: -height - 8)
            addChild(label)
            x += 14 + label.frame.width + 18
        }
        height += 20
    }

    private func build(_ def: EquipmentSetDef, worn: Int, spares: [GameItem], equipment: [ItemType: GameItem],
                       playerClass: PlayerClass?, onItem: @escaping (GameItem, Bool) -> Void,
                       onWear: @escaping (EquipmentSetID) -> Void) {
        let pieces = Collection.pieces(of: def.id).compactMap(ItemTemplate.named)
        let fits = EquipmentSets.multiplier(for: def, playerClassRaw: playerClass?.rawValue) >= 1
        let socket: CGFloat = 44, step: CGFloat = 50
        let bonusLeft = 14 + CGFloat(max(4, pieces.count)) * step
        let buttonSize = CGSize(width: 104, height: 30)
        // Кнопка — только если наберётся хотя бы первый бонус: ради одной вещи разбивать надетое незачем
        let canWear = !spares.isEmpty && worn + spares.count >= (def.bonuses.first?.piecesRequired ?? 2)
        let bonusWidth = Self.width - bonusLeft - 10 - (canWear ? buttonSize.width + 8 : 0)
        var bonuses: [(String, SKColor)] = def.bonuses.flatMap { tier -> [(String, SKColor)] in
            let color = worn >= tier.piecesRequired ? Self.on : Skin.ink(0.65, alpha: 1)
            return ChoiceCard.wrap([L("%d pcs: %@", tier.piecesRequired, L(tier.description))], font: Skin.font(bold: false),
                                   size: 10, width: bonusWidth).map { ($0, color) }
        }
        if !fits {
            bonuses += ChoiceCard.wrap([L("Other class: bonuses ×½")], font: Skin.font(bold: false), size: 10, width: bonusWidth)
                .map { ($0, Self.half) }
        }
        let rowHeight = max(28 + socket + 8, 26 + CGFloat(bonuses.count) * 13.5 + 6)
        let top = -height
        panel(CGRect(x: 0, y: top - rowHeight, width: Self.width, height: rowHeight),
              stroke: spares.isEmpty ? Skin.ink(0.3, alpha: 1) : DialogOverlay.gold.withAlphaComponent(0.8))

        let c = ItemRarity.set.color
        let target = def.targetClass.flatMap(PlayerClass.init(rawValue:))
        let fitText = text(target.map { L("Set for: %@", $0.title) + (fits ? " ✓" : "") } ?? L("Set for any class ✓"),
                           size: 10, bold: false, color: fits ? Self.on : Self.half, align: .right)
        fitText.position = CGPoint(x: Self.width - 8, y: top - 13)
        fitText.fit(width: Self.width * 0.45, minScale: 0.9)
        addChild(fitText)
        let title = text("\(L(def.name))  \(worn)/\(pieces.count)", size: 12, color: SKColor(red: c.r, green: c.g, blue: c.b, alpha: 1))
        title.position = CGPoint(x: 10, y: top - 13)
        title.fit(width: Self.width - 30 - fitText.frame.width, minScale: 0.8)
        addChild(title)

        for (i, piece) in pieces.enumerated() {
            let center = CGPoint(x: 10 + socket / 2 + CGFloat(i) * step, y: top - 26 - socket / 2)
            let wornItem = equipment[piece.type].flatMap { $0.set == def.id ? $0 : nil }
            let spare = wornItem == nil ? spares.first { $0.type == piece.type } : nil
            let color = wornItem != nil ? Self.on : spare != nil ? DialogOverlay.gold : Skin.ink(0.3, alpha: 1)
            let box = SKShapeNode(rectOf: CGSize(width: socket, height: socket), cornerRadius: 5)
            box.position = center
            box.fillColor = color.withAlphaComponent(wornItem != nil || spare != nil ? 0.16 : 0.05)
            box.strokeColor = color
            box.lineWidth = 1.5
            box.zPosition = 1
            addChild(box)
            if spare != nil { box.run(InventoryOverlay.pulse) }
            if let texture = AssetStore.optionalTexture(subdirectory: "items", piece.iconName) {
                let icon = SKSpriteNode(texture: texture)
                let k = (socket - 10) / max(1, max(icon.size.width, icon.size.height))
                icon.size = CGSize(width: icon.size.width * k, height: icon.size.height * k)
                icon.position = center
                icon.zPosition = 2
                icon.alpha = wornItem != nil || spare != nil ? 1 : 0.25
                addChild(icon)
            }
            if let item = wornItem ?? spare {
                regions.append((CGRect(x: center.x - step / 2, y: center.y - step / 2, width: step, height: step),
                                { onItem(item, wornItem != nil) }))
            }
        }

        for (i, line) in bonuses.enumerated() {
            let label = text(line.0, size: 10, bold: false, color: line.1)
            label.position = CGPoint(x: bonusLeft, y: top - 34 - CGFloat(i) * 13.5)
            addChild(label)
        }

        if canWear {
            let button = GameButton(title: L("WEAR SET"), size: buttonSize, tint: DialogOverlay.green, fontSize: 11)
            button.isUserInteractionEnabled = false
            button.position = CGPoint(x: Self.width - 8 - buttonSize.width / 2, y: top - 26 - socket / 2)
            button.zPosition = 3
            addChild(button)
            regions.append((CGRect(x: button.position.x - buttonSize.width / 2, y: button.position.y - buttonSize.height / 2 - 4,
                                   width: buttonSize.width, height: buttonSize.height + 8), { onWear(def.id) }))
        }
        height += rowHeight + 8
    }
}
