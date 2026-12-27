import SpriteKit

/// Коллекция (`Collection`): все вещи (115 с сетами 18.12.2026) — найденные в цвете редкости, ненайденные тёмным силуэтом;
/// справа — сеты (4 вещи) с наградой за собранный. Тап по вещи — её название.
/// Вторая вкладка — бестиарий (`Bestiary`, 17.12.2026): виды врагов и боссы пакета, тап — карточка
/// с описанием, волной появления и счётом убийств; незнакомые — силуэтом
final class CollectionScene: MenuPageScene, FocusHost {
    override var pageTitle: String { L("COLLECTION") }
    override var pageIcon: String? { "book" }

    enum Tab { case items, bestiary }
    var tab: Tab = .items

    private var cells: [(ItemTemplate, CGRect)] = []
    private var nameLabel: SKLabelNode?
    private var beasts: [(entry: Bestiary.Entry, rect: CGRect, box: SKShapeNode)] = []
    private var selected: Bestiary.Entry?
    private var detail: SKNode?
    private var detailRect: CGRect = .zero
    /// Записи бестиария; тест кладёт сюда больше, чем в пакете
    var entries = Bestiary.all
    /// Описание не влезло в карточку и в 9 pt (проверка в тестах)
    private(set) var detailOverflow = false

    override func build() {
        cells.removeAll()
        beasts.removeAll()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demoBestiary") { tab = .bestiary }
        #endif
        let data = ProgressionStore.data
        let found = Set(data.foundItems)
        let all = ItemTemplate.all
        let known = Bestiary.all.filter { Bestiary.isKnown($0, data: data) }.count

        // Вкладки на месте прежнего счётчика «Найдено N из M»
        let tabs: [(Tab, String)] = [
            (.items, L("ITEMS %d/%d", all.filter { found.contains($0.id) }.count, all.count)),
            (.bestiary, L("BESTIARY %d/%d", known, Bestiary.all.count)),
        ]
        for (index, (kind, title)) in tabs.enumerated() {
            let button = GameButton(title: title, size: CGSize(width: 210, height: 26), fontSize: 11)
            button.position = CGPoint(x: index == 0 ? -115 : 115, y: top - 72)
            let active = kind == tab
            button.setTint(active ? SKColor(red: 0.45, green: 0.85, blue: 0.55, alpha: 1) : Skin.ink(0.35, alpha: 1),
                           strength: active ? 0.45 : 0.6)
            button.alpha = active ? 1 : 0.75
            button.onTap = { [weak self] in
                guard let self, self.tab != kind else { return }
                Haptics.light()
                self.tab = kind
                self.rebuild()
            }
            content.addChild(button)
        }

        switch tab {
        case .items: buildItems(found: found, all: all)
        case .bestiary: buildBestiary(data)
        }
    }

    private func buildItems(found: Set<String>, all: [ItemTemplate]) {
        // Сетка: портрет — на всю ширину, альбомная — слева, сеты справа. В альбомной клетка подбирается под
        // место: справа список сетов (до 248 pt), снизу подпись и BACK — на iPhone высотой 375 pt сетка из 13
        // колонок по 30 pt заходила на BACK, а сеты — за правый край (тест `testItemsTabFitsAboveBack`)
        var columns = 11
        var cell: CGFloat = 34
        if !portrait {
            let maxWidth = virtualSize.width - 40 - 30 - 248 - 16
            let maxHeight = (top - 92) - (-top + 32 + 21 + 30)
            var best: CGFloat = 0
            for c in 13...20 {
                let rows = (all.count + c - 1) / c
                let size = min(30, maxWidth / CGFloat(c), maxHeight / CGFloat(rows))
                if size > best + 0.01 { best = size; columns = c }
            }
            cell = floor(best)
        }
        let gridWidth = CGFloat(columns) * cell
        let gridLeft = portrait ? -gridWidth / 2 : -virtualSize.width / 2 + 40
        let gridTop = top - 92
        for (index, template) in all.enumerated() {
            let x = gridLeft + (CGFloat(index % columns) + 0.5) * cell
            let y = gridTop - (CGFloat(index / columns) + 0.5) * cell
            let rarity = template.rarity.color
            let box = SKShapeNode(rectOf: CGSize(width: cell - 3, height: cell - 3), cornerRadius: 4)
            box.position = CGPoint(x: x, y: y)
            box.fillColor = Skin.ink(0.08, alpha: 0.9)
            box.strokeColor = found.contains(template.id) ? SKColor(red: rarity.r, green: rarity.g, blue: rarity.b, alpha: 0.9)
                                                          : Skin.ink(0.22, alpha: 1)
            content.addChild(box)
            if let texture = AssetStore.optionalTexture(subdirectory: "items", template.iconName) {
                let icon = SKSpriteNode(texture: texture, size: CGSize(width: cell * 0.74, height: cell * 0.74))
                if !found.contains(template.id) {
                    icon.color = .black
                    icon.colorBlendFactor = 1
                    icon.alpha = 0.55
                }
                box.addChild(icon)
            }
            if found.contains(template.id) {
                ColorMark.add(ColorMark(template.rarity), to: box, at: CGPoint(x: cell * 0.3, y: cell * 0.3), size: max(8, cell * 0.28))
            }
            cells.append((template, CGRect(x: x - cell / 2, y: y - cell / 2, width: cell, height: cell)))
        }
        let gridBottom = gridTop - CGFloat((all.count + columns - 1) / columns) * cell

        let name = label("", size: 12, bold: true, color: DialogOverlay.gold)
        name.position = CGPoint(x: portrait ? 0 : gridLeft + gridWidth / 2, y: gridBottom - 14)
        content.addChild(name)
        nameLabel = name

        // Сеты: 4 вещи, «собран» — награда уже выдана
        let setsX: CGFloat = portrait ? -gridWidth / 2 : gridLeft + gridWidth + 30
        var y = portrait ? gridBottom - 44 : gridTop - 8
        let head = label(L("SETS: +%d coins each", Collection.setReward), size: 12, bold: true, color: DialogOverlay.gold)
        head.horizontalAlignmentMode = .left
        head.fit(width: 248)
        head.position = CGPoint(x: setsX, y: y)
        content.addChild(head)
        y -= 22
        for set in EquipmentSetID.allCases {
            let pieces = Collection.pieces(of: set)
            let have = pieces.filter(found.contains).count
            let done = ProgressionStore.data.claimedSets.contains(set.rawValue)
            if let icon = UIIcon.sprite(done ? "check" : "lock", size: 13) {
                icon.position = CGPoint(x: setsX + 6, y: y)
                content.addChild(icon)
            }
            let line = label("\(L(set.def.name))  \(have)/\(pieces.count)", size: 11,
                             color: done ? DialogOverlay.green : Skin.ink(0.75, alpha: 1))
            line.horizontalAlignmentMode = .left
            line.position = CGPoint(x: setsX + 18, y: y)
            line.fit(width: 230)
            content.addChild(line)
            y -= 18
        }
    }

    // MARK: Бестиарий

    private func buildBestiary(_ data: ProgressionData) {
        let gridTop = top - 94
        // Верх кнопки BACK (центр −top+32, высота 42) с зазором
        let floor = -top + 32 + 21 + 8
        let columns: Int
        let cell: CGFloat
        let gridLeft: CGFloat
        if portrait {
            // Сетка не выше своей ширины (рядов не больше, чем столбцов): описанию под ней всегда остаётся одно и то же место
            columns = max(6, Int(Double(entries.count).squareRoot().rounded(.up)))
            cell = 560 / CGFloat(columns)
            gridLeft = -280
            let rows = (entries.count + columns - 1) / columns
            let gridBottom = gridTop - CGFloat(rows) * cell
            detailRect = CGRect(x: -280, y: floor, width: 560, height: gridBottom - 12 - floor)
        } else {
            columns = 8
            let left = -virtualSize.width / 2 + 40
            let right = virtualSize.width / 2 - 40
            let detailWidth = min(300, virtualSize.width * 0.34)
            let rows = CGFloat((entries.count + columns - 1) / columns)
            cell = min((right - left - detailWidth - 16) / CGFloat(columns), (gridTop - floor) / rows)
            gridLeft = left
            let detailLeft = left + CGFloat(columns) * cell + 16
            detailRect = CGRect(x: detailLeft, y: floor, width: right - detailLeft, height: gridTop - floor)
        }

        for (index, entry) in entries.enumerated() {
            let known = Bestiary.isKnown(entry, data: data)
            let x = gridLeft + (CGFloat(index % columns) + 0.5) * cell
            let y = gridTop - (CGFloat(index / columns) + 0.5) * cell
            let box = SKShapeNode(rectOf: CGSize(width: cell - 4, height: cell - 4), cornerRadius: 5)
            box.position = CGPoint(x: x, y: y)
            box.fillColor = entry.isBoss ? SKColor(red: 0.14, green: 0.04, blue: 0.05, alpha: 0.92) : Skin.ink(0.08, alpha: 0.92)
            box.lineWidth = 1.5
            content.addChild(box)
            if let texture = entry.texture {
                let picture = Self.fitted(texture, side: cell - 10)
                if !known {
                    picture.color = .black
                    picture.colorBlendFactor = 1
                    picture.alpha = 0.6
                }
                box.addChild(picture)
            }
            if !known {
                let mark = label("?", size: cell * 0.32, bold: true, color: Skin.ink(0.7, alpha: 1))
                mark.zPosition = 1
                box.addChild(mark)
            }
            beasts.append((entry, CGRect(x: x - cell / 2, y: y - cell / 2, width: cell, height: cell), box))
        }
        select(selected ?? entries.first { Bestiary.isKnown($0, data: data) } ?? entries[0])
    }

    /// Картинка, вписанная в квадрат со стороной `side`
    private static func fitted(_ texture: SKTexture, side: CGFloat) -> SKSpriteNode {
        let size = texture.size()
        let scale = side / max(size.width, size.height, 1)
        return SKSpriteNode(texture: texture, size: CGSize(width: size.width * scale, height: size.height * scale))
    }

    func select(_ entry: Bestiary.Entry) {
        selected = entry
        let data = ProgressionStore.data
        for beast in beasts {
            let isSelected = beast.entry == entry
            beast.box.strokeColor = isSelected ? DialogOverlay.gold
                : beast.entry.isBoss ? SKColor(red: 0.55, green: 0.15, blue: 0.15, alpha: 1) : Skin.ink(0.25, alpha: 1)
            beast.box.lineWidth = isSelected ? 2.5 : 1.5
        }
        detail?.removeFromParent()
        let node = SKNode()
        detail = node
        content.addChild(node)

        let rect = detailRect
        let panel = SKShapeNode(rect: rect, cornerRadius: 8)
        panel.fillColor = SKColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 0.92)
        panel.strokeColor = entry.isBoss ? SKColor(red: 0.55, green: 0.15, blue: 0.15, alpha: 1) : Skin.ink(0.28, alpha: 1)
        panel.lineWidth = 1.5
        node.addChild(panel)

        let known = Bestiary.isKnown(entry, data: data)
        let pictureSide = min(120, rect.height * 0.4)
        var y = rect.maxY - 10
        if let texture = entry.texture {
            let picture = Self.fitted(texture, side: pictureSide)
            picture.position = CGPoint(x: rect.midX, y: y - pictureSide / 2)
            if !known {
                picture.color = .black
                picture.colorBlendFactor = 1
                picture.alpha = 0.6
            }
            node.addChild(picture)
        }
        y -= pictureSide + 16

        let name = label(known ? entry.name : "???", size: 15, bold: true,
                         color: entry.isBoss ? SKColor(red: 1, green: 0.45, blue: 0.4, alpha: 1) : DialogOverlay.gold)
        name.position = CGPoint(x: rect.midX, y: y)
        name.fit(width: rect.width - 20)
        node.addChild(name)
        y -= 19

        let wave = entry.isBoss ? L("Boss of wave %d", entry.firstWave) : L("From wave %d", entry.firstWave)
        let kills = data.enemyKills[entry.id] ?? 0
        let info = label(known ? wave + "  ·  " + L("Kills: %d", kills) : wave, size: 11, color: Skin.ink(0.7, alpha: 1))
        info.position = CGPoint(x: rect.midX, y: y)
        info.fit(width: rect.width - 20)
        node.addChild(info)
        y -= 22

        // Описание: 11 pt, если влезает до низа карточки, иначе 10 или 9
        let text = known ? entry.description : L("Reach wave %d to meet it.", entry.firstWave)
        var layout: (size: CGFloat, lines: [String]) = (9, [])
        detailOverflow = true
        for size: CGFloat in [11, 10, 9] {
            let lines = ChoiceCard.wrap([text], font: Skin.font, size: size, width: rect.width - 24)
            let lineHeight = (size * 1.4).rounded(.up)
            layout = (size, lines)
            if y + lineHeight / 2 - CGFloat(lines.count) * lineHeight >= rect.minY + 4 {
                detailOverflow = false
                break
            }
        }
        let lineHeight = (layout.size * 1.4).rounded(.up)
        for line in layout.lines {
            guard y - lineHeight / 2 > rect.minY else { break }
            let row = label(line, size: layout.size, color: Skin.ink(0.9, alpha: 1))
            row.position = CGPoint(x: rect.midX, y: y)
            row.fit(width: rect.width - 20)
            node.addChild(row)
            y -= lineHeight
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let point = touches.first?.location(in: content) else { return }
        if tab == .bestiary {
            guard let hit = beasts.first(where: { $0.rect.contains(point) }) else { return }
            select(hit.entry)
            Haptics.light()
            return
        }
        if let hit = cells.first(where: { $0.1.contains(point) }) { showName(hit.0) }
    }

    private func showName(_ item: ItemTemplate) {
        let found = ProgressionStore.data.foundItems.contains(item.id)
        nameLabel?.text = found ? "\(L(item.name)) · \(item.rarity.title)" : "???"
        Haptics.light()
    }

    var focusAreas: [FocusArea] {
        tab == .bestiary
            ? beasts.map { beast in FocusArea(rect: beast.rect, space: content) { [weak self] in self?.select(beast.entry) } }
            : cells.map { cell in FocusArea(rect: cell.1, space: content) { [weak self] in self?.showName(cell.0) } }
    }
}
