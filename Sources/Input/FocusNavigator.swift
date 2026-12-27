import SpriteKit

/// Окно, которое накрывает всё под собой: пока оно открыто, выбор с геймпада и клавиатуры — только внутри него
protocol FocusLayer: SKNode {}

/// Зона, которую узел или сцена обслуживает сама, а не кнопкой (`GameButton`): карточка, ячейка, ползунок
struct FocusArea {
    /// В координатах `space` — узла, внутри которого зона нарисована
    let rect: CGRect
    let space: SKNode
    let action: () -> Void
    /// Влево (−1) или вправо (+1) на ползунке
    var adjust: ((CGFloat) -> Void)?
}

/// Узел или сцена со своими зонами и, если нужно, с прокруткой
protocol FocusHost: AnyObject {
    var focusAreas: [FocusArea] { get }
    /// Окно прокрутки: узел, в котором едет содержимое, и видимая часть в координатах этого узла
    var focusScroll: (node: SKNode, viewport: CGRect)? { get }
    /// Сдвинуть содержимое вверх на столько очков узла прокрутки (отрицательное — вниз)
    func focusScroll(by delta: CGFloat)
}

extension FocusHost {
    var focusScroll: (node: SKNode, viewport: CGRect)? { nil }
    func focusScroll(by delta: CGFloat) {}
}

enum FocusDirection {
    case up, down, left, right

    init?(_ v: CGVector, threshold: CGFloat = 0.5) {
        guard max(abs(v.dx), abs(v.dy)) >= threshold else { return nil }
        if abs(v.dx) > abs(v.dy) { self = v.dx > 0 ? .right : .left } else { self = v.dy > 0 ? .up : .down }
    }

    var vector: CGVector {
        switch self {
        case .up: return CGVector(dx: 0, dy: 1)
        case .down: return CGVector(dx: 0, dy: -1)
        case .left: return CGVector(dx: -1, dy: 0)
        case .right: return CGVector(dx: 1, dy: 0)
        }
    }
}

/// Выбор без пальца на любом экране: сам находит верхнее окно и всё, что в нём нажимается, ходит к ближайшему в нужную
/// сторону и обводит выбранное рамкой. Экранам ничего вести не надо — достаточно `GameButton`, а своим зонам — `FocusHost`
final class FocusNavigator {
    struct Item {
        /// В координатах окна
        var rect: CGRect
        let activate: () -> Void
        var adjust: ((CGFloat) -> Void)?
        var role: GameButton.Role = .normal
        /// Внутри прокрутки этого узла
        var scroll: FocusHost?
        /// Видно на экране (не уехало за край прокрутки)
        var visible = true
        var isArea = false
    }

    private weak var layer: SKNode?
    private var ring: SKNode?
    /// Где стояла рамка в каждом окне: закрылась карточка вещи — рамка снова на той же вещи
    private let places = NSMapTable<SKNode, NSValue>.weakToStrongObjects()

    // MARK: Что нажимается

    /// Верхнее окно сцены, а если окон нет — сама сцена
    static func topLayer(of scene: SKNode) -> SKNode {
        var best: (node: SKNode, z: CGFloat)?
        func visit(_ node: SKNode, z: CGFloat) {
            guard !node.isHidden else { return }
            let z = z + node.zPosition
            // Окно внутри окна выше внешнего и при равной высоте
            if node is FocusLayer, best == nil || z >= best!.z { best = (node, z) }
            for child in node.children { visit(child, z: z) }
        }
        visit(scene, z: 0)
        return best?.node ?? scene
    }

    static func items(in layer: SKNode) -> [Item] {
        var items: [Item] = []
        func convert(_ rect: CGRect, from node: SKNode) -> CGRect {
            let a = layer.convert(CGPoint(x: rect.minX, y: rect.minY), from: node)
            let b = layer.convert(CGPoint(x: rect.maxX, y: rect.maxY), from: node)
            return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        }
        func visit(_ node: SKNode, scroll: (host: FocusHost, node: SKNode, view: CGRect)?) {
            guard !node.isHidden, node.alpha > 0.05 else { return }
            var scroll = scroll
            func add(_ rect: CGRect, from space: SKNode, inScroll: Bool, role: GameButton.Role, isArea: Bool,
                     adjust: ((CGFloat) -> Void)?, activate: @escaping () -> Void) {
                let rect = convert(rect, from: space)
                let inside = inScroll ? scroll : nil
                items.append(Item(rect: rect, activate: activate, adjust: adjust, role: role, scroll: inside?.host,
                                  visible: inside.map { $0.view.contains(CGPoint(x: rect.midX, y: rect.midY)) } ?? true, isArea: isArea))
            }
            if let host = node as? FocusHost {
                if let own = host.focusScroll { scroll = (host, own.node, convert(own.viewport, from: own.node.parent ?? own.node)) }
                for area in host.focusAreas {
                    let inScroll = scroll.map { area.space === $0.node || area.space.inParentHierarchy($0.node) } ?? false
                    add(area.rect, from: area.space, inScroll: inScroll, role: .normal, isArea: true, adjust: area.adjust, activate: area.action)
                }
            }
            if let button = node as? GameButton {
                if button.isEnabled, button.onTap != nil {
                    let inScroll = scroll.map { button.inParentHierarchy($0.node) } ?? false
                    add(button.hitRect, from: button, inScroll: inScroll, role: button.role, isArea: false, adjust: nil) { [weak button] in
                        button?.press()
                    }
                }
                return
            }
            for child in node.children where child === layer || !(child is FocusLayer) { visit(child, scroll: scroll) }
        }
        visit(layer, scroll: nil)
        return items
    }

    /// Куда ставить рамку в только что открытом окне: главная кнопка, иначе первая карточка, иначе верхняя левая кнопка
    static func initial(_ items: [Item]) -> Int? {
        let seen = items.indices.filter { items[$0].visible }
        if let main = seen.first(where: { items[$0].role == .main }) { return main }
        func first(_ candidates: [Int]) -> Int? {
            candidates.min { a, b in
                let p = items[a].rect, q = items[b].rect
                return abs(p.midY - q.midY) > 8 ? p.midY > q.midY : p.midX < q.midX
            }
        }
        return first(seen.filter { items[$0].isArea }) ?? first(seen.filter { items[$0].role != .back }) ?? first(seen)
    }

    /// Ближайший сосед в сторону `direction`. Внутри списка с прокруткой сначала идём по списку, даже за край экрана;
    /// снаружи в список попадаем только на видимое
    static func next(from index: Int, _ direction: FocusDirection, in items: [Item]) -> Int? {
        let current = items[index], d = direction.vector
        func score(_ item: Item) -> CGFloat? {
            let dx = item.rect.midX - current.rect.midX, dy = item.rect.midY - current.rect.midY
            let along = dx * d.dx + dy * d.dy
            guard along > 2 else { return nil }
            // Зазор поперёк хода: ноль, если зоны перекрываются
            let gap = d.dx == 0
                ? max(0, max(item.rect.minX - current.rect.maxX, current.rect.minX - item.rect.maxX))
                : max(0, max(item.rect.minY - current.rect.maxY, current.rect.minY - item.rect.maxY))
            // Соседний ряд перекрывается краем и центром почти наравне — это не «вбок»
            let edge = d.dx == 0
                ? max(item.rect.minY - current.rect.maxY, current.rect.minY - item.rect.maxY)
                : max(item.rect.minX - current.rect.maxX, current.rect.minX - item.rect.maxX)
            guard edge > -min(d.dx == 0 ? item.rect.height : item.rect.width, d.dx == 0 ? current.rect.height : current.rect.width) * 0.6 else { return nil }
            let across = abs(d.dx == 0 ? dx : dy)
            return max(0, edge) + gap * 2.5 + across * 0.3
        }
        func best(_ candidates: [Int]) -> Int? {
            candidates.compactMap { i in score(items[i]).map { (i, $0) } }.min { $0.1 < $1.1 }?.0
        }
        let others = items.indices.filter { $0 != index }
        if let scroll = current.scroll, let inside = best(others.filter { items[$0].scroll === scroll }) { return inside }
        return best(others.filter { items[$0].visible && (current.scroll == nil || items[$0].scroll !== current.scroll) })
    }

    // MARK: Рамка

    /// Окно, его зоны и выбранная из них (по месту рамки)
    private func current(in scene: SKNode) -> (layer: SKNode, items: [Item], index: Int)? {
        let layer = Self.topLayer(of: scene)
        guard !Self.isEntering(layer) else { return nil }
        let items = Self.items(in: layer)
        guard !items.isEmpty else { return nil }
        if let place = places.object(forKey: layer)?.cgPointValue {
            let nearest = items.indices.min { a, b in
                func distance(_ i: Int) -> CGFloat {
                    let r = items[i].rect
                    return hypot(r.midX - place.x, r.midY - place.y) + (r.contains(place) ? 0 : 40)
                }
                return distance(a) < distance(b)
            }
            if let nearest { return (layer, items, nearest) }
        }
        guard let index = Self.initial(items) else { return nil }
        return (layer, items, index)
    }

    private func select(_ item: Item, in layer: SKNode) {
        var rect = item.rect
        // Уехало за край прокрутки — подтянуть список
        if let host = item.scroll, let (node, viewport) = host.focusScroll {
            let parent = node.parent ?? node
            let low = parent.convert(CGPoint(x: rect.minX, y: rect.minY), from: layer).y
            let high = parent.convert(CGPoint(x: rect.maxX, y: rect.maxY), from: layer).y
            let before = node.position.y
            if high > viewport.maxY - 6 { host.focusScroll(by: viewport.maxY - 6 - high) } else if low < viewport.minY + 6 {
                host.focusScroll(by: viewport.minY + 6 - low)
            }
            let shift = layer.convert(CGPoint(x: 0, y: node.position.y - before), from: parent).y - layer.convert(.zero, from: parent).y
            rect = rect.offsetBy(dx: 0, dy: shift)
        }
        places.setObject(NSValue(cgPoint: CGPoint(x: rect.midX, y: rect.midY)), forKey: layer)
        showRing(rect, in: layer)
    }

    private var ringRect: CGRect = .null

    private func showRing(_ rect: CGRect, in layer: SKNode) {
        guard ring?.parent !== layer || rect != ringRect else { return }
        hide()
        ringRect = rect
        self.layer = layer
        let node = SKNode()
        node.name = "focusRing"
        node.position = CGPoint(x: rect.midX, y: rect.midY)
        node.zPosition = 500
        let size = CGSize(width: rect.width + 6, height: rect.height + 6)
        // Тёмная подводка под золотой: рамка видна и на светлом, и на тёмном
        for (color, width) in [(Skin.ink(0, alpha: 0.8), 6.0), (DialogOverlay.gold, 2.5)] as [(SKColor, CGFloat)] {
            let shape = SKShapeNode(rectOf: size, cornerRadius: min(10, size.height / 4))
            shape.strokeColor = color
            shape.fillColor = .clear
            shape.lineWidth = width
            shape.zPosition = width < 5 ? 1 : 0
            node.addChild(shape)
        }
        node.run(.repeatForever(.sequence([.fadeAlpha(to: 0.6, duration: 0.45), .fadeAlpha(to: 1, duration: 0.45)])))
        layer.addChild(node)
        ring = node
    }

    func hide() {
        ring?.removeFromParent()
        ring = nil
        ringRect = .null
    }

    // MARK: Команды

    /// Рамка на месте: окно сменилось или пересобралось — встать заново
    func refresh(in scene: SKNode) {
        guard let state = current(in: scene) else { hide(); return }
        select(state.items[state.index], in: state.layer)
    }

    func move(_ direction: FocusDirection, in scene: SKNode) {
        guard let state = current(in: scene) else { return }
        // Рамки ещё не было — первое нажатие только показывает её
        guard ring?.parent === state.layer else { select(state.items[state.index], in: state.layer); return }
        let item = state.items[state.index]
        if let adjust = item.adjust, direction == .left || direction == .right {
            adjust(direction == .left ? -1 : 1)
            return
        }
        guard let next = Self.next(from: state.index, direction, in: state.items) else { return }
        select(state.items[next], in: state.layer)
    }

    func confirm(in scene: SKNode) {
        guard let state = current(in: scene) else { return }
        guard ring?.parent === state.layer else { select(state.items[state.index], in: state.layer); return }
        state.items[state.index].activate()
    }

    /// «Назад»: кнопка окна с ролью `.back`; нет такой — окно требует выбора
    func back(in scene: SKNode) {
        let layer = Self.topLayer(of: scene)
        guard !Self.isEntering(layer) else { return }
        Self.items(in: layer).first { $0.role == .back }?.activate()
    }

    /// Окно всплыло посреди боя и ещё появляется (`DialogOverlay.enter`): кнопки геймпада жмут вслепую так же, как пальцы
    private static func isEntering(_ layer: SKNode) -> Bool { (layer as? DialogOverlay)?.isEntering == true }
}
