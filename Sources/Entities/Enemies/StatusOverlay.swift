import SpriteKit

/// Статус поверх врага: зацикленный эффект `effects/status_burn`, `status_poison`, `status_slow`, `status_frozen` —
/// один набор картинок на все виды. Нужен видам без своих статусных кадров (`_fire`, `_poison`…): у них статус
/// показывает одна подкраска, а её в толпе почти не видно. Папки в пакете нет — эффекта нет, остаётся подкраска.
///
/// Лежит на спрайте врага, поэтому уходит с ним в прыжок и под землю. Кадры листает `update`, а не SKAction: на паузе
/// эффект стоит вместе с врагом, продление статуса его не трогает
final class StatusOverlay {
    /// Снизу вверх: иней под огнём, пузыри яда поверх огня, глыба льда поверх зверя
    static let kinds: [StatusKind] = [.slow, .burn, .poison, .frozen]
    /// Сколько эффектов рисуется разом: горит и отравлена толпа в 60 с лишним. Кому не хватило — с подкраской
    static var limit: Int { MetaStore.lowEndMode ? 40 : 160 }

    /// Слой первого эффекта над спрайтом, шаг между ними и место над всеми (сектор щита) — всё внутри одной полосы глубины
    private static let (base, step): (CGFloat, CGFloat) = (0.004, 0.002)
    static let top = base + step * CGFloat(kinds.count)

    /// Полос глубины по высоте экрана и сколько слоя они занимают (следующий, босс, — на единицу выше)
    private static let (bands, span): (CGFloat, CGFloat) = (40, 0.8)

    static let fadeIn: TimeInterval = 0.12
    static let fadeOut: TimeInterval = 0.2

    // MARK: Картинки пакета

    private struct Look {
        let textures: [SKTexture]
        let fps: Double
        /// Ширина и высота эффекта в размерах видимого тела (`cover` в meta.json)
        let cover: CGSize
    }

    /// Во сколько раз эффект больше тела, если в meta.json нет `cover`
    static let cover = CGSize(width: 1.12, height: 1.15)

    /// Папка эффекта для статуса; тесты и `-demoStatusArt` подставляют другой эффект пакета
    static var effect: (StatusKind) -> String = defaultEffect {
        didSet { (looks, available) = ([:], nil) }
    }
    static func defaultEffect(_ kind: StatusKind) -> String {
        #if DEBUG
        // `-demoStatusArt burn=flame,frozen=ice_burst` — посмотреть на другом эффекте пакета
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-demoStatusArt"), i + 1 < args.count,
           let pair = args[i + 1].split(separator: ",").first(where: { $0.hasPrefix(kind.rawValue + "=") }) {
            return String(pair.dropFirst(kind.rawValue.count + 1))
        }
        #endif
        return "status_" + kind.rawValue
    }

    private static var looks: [StatusKind: Look?] = [:]
    private static var available: Bool?

    /// Есть ли в пакете хоть один эффект статуса (картинки при этом не читаются)
    static var isAvailable: Bool {
        if let available { return available }
        let found = kinds.contains { AssetStore.data(subdirectory: "effects/" + effect($0), "meta", ext: "json") != nil }
        available = found
        return found
    }

    private static func look(_ kind: StatusKind) -> Look? {
        if let cached = looks[kind] { return cached }
        let look = VFX.frames(effect(kind)).map { Look(textures: $0.textures("play"), fps: $0.fps, cover: $0.cover ?? cover) }
        looks[kind] = look
        return look
    }

    // MARK: Предел на кадр

    private static var area = CGRect.infinite
    private static var used = 0

    /// Новый кадр сцены: места свободны; за краем экрана (`area`) эффект не нужен
    static func beginFrame(area: CGRect) {
        self.area = area
        used = 0
    }

    /// Глубина врага, у которого ноги на высоте `feet`: кто ниже на экране, тот ближе — вместе со своим огнём.
    /// Без неё огонь всей кучи ложился поверх всех, и в горящей толпе было не разобрать, кто это
    static func depth(feet: CGFloat) -> CGFloat {
        guard !area.isInfinite, area.height > 0 else { return 0 }
        let near = min(1, max(0, (area.maxY - feet) / area.height))
        return (near * (bands - 1)).rounded() / bands * span
    }

    // MARK: Эффекты одного врага

    private struct Layer {
        let kind: StatusKind
        let look: Look
        let node: SKSpriteNode
        /// Начинается со случайного кадра, чтобы толпа не полыхала в такт
        var phase: Double
        var shown: Int
    }

    private unowned let sprite: SKSpriteNode
    /// Видимое тело в координатах спрайта (спрайт смотрит вправо)
    private let body: CGRect
    private var layers: [Layer] = []

    init(sprite: SKSpriteNode, body: CGRect) {
        self.sprite = sprite
        self.body = body
    }

    /// Что сейчас на враге, снизу вверх (угасающие — тоже)
    var isEmpty: Bool { layers.isEmpty }
    var shownKinds: [StatusKind] { layers.map(\.kind) }
    func node(_ kind: StatusKind) -> SKSpriteNode? { layers.first { $0.kind == kind }?.node }

    /// Кадр: `active` — статусы врага, `isOver` — рисовать их поверх (нет — у вида свои кадры этого статуса)
    func update(_ active: [StatusKind: StatusInstance], isOver: Bool, at position: CGPoint, dt: TimeInterval) {
        guard isOver || !layers.isEmpty else { return }
        let inView = isOver && Self.area.contains(position)
        for (order, kind) in Self.kinds.enumerated() {
            let index = layers.firstIndex { $0.kind == kind }
            // Замёрзший — только глыба
            let wanted = inView && active[kind] != nil && (kind == .frozen || active[.frozen] == nil)
            if wanted, Self.used < Self.limit, let look = Self.look(kind) {
                Self.used += 1
                if let index { step(index, dt: dt) } else { add(kind, look, order: order) }
            } else if let index {
                leave(index, dt: dt)
            }
        }
    }

    /// Убрать всё сразу: умер, ушёл под землю
    func clear() {
        layers.forEach { $0.node.removeFromParent() }
        layers.removeAll()
    }

    private func add(_ kind: StatusKind, _ look: Look, order: Int) {
        guard !look.textures.isEmpty else { return }
        let first = Int.random(in: 0..<look.textures.count)
        let node = SKSpriteNode(texture: look.textures[first])
        node.size = CGSize(width: body.width * look.cover.width, height: body.height * look.cover.height)
        node.anchorPoint = CGPoint(x: 0.5, y: 0)
        node.position = CGPoint(x: body.midX, y: body.minY)
        node.zPosition = Self.base + Self.step * CGFloat(order)
        node.alpha = 0
        sprite.addChild(node)
        layers.append(Layer(kind: kind, look: look, node: node, phase: Double(first), shown: first))
        layers.sort { $0.node.zPosition < $1.node.zPosition }
        face(node)
    }

    private func step(_ index: Int, dt: TimeInterval) {
        let look = layers[index].look, node = layers[index].node
        if node.alpha < 1 { node.alpha = min(1, node.alpha + CGFloat(dt / Self.fadeIn)) }
        layers[index].phase = (layers[index].phase + dt * look.fps).truncatingRemainder(dividingBy: Double(look.textures.count))
        let frame = Int(layers[index].phase)
        if frame != layers[index].shown {
            layers[index].shown = frame
            node.texture = look.textures[frame]
        }
        face(node)
    }

    /// Статус кончился: гаснет; лёд пропадает сразу — на его месте уже летят осколки
    private func leave(_ index: Int, dt: TimeInterval) {
        let node = layers[index].node
        node.alpha -= CGFloat(dt / Self.fadeOut)
        guard node.alpha <= 0.01 || layers[index].kind == .frozen else { return }
        node.removeFromParent()
        layers.remove(at: index)
    }

    /// Зверь повернулся — эффект переезжает с телом (хвост и морда не посередине), но сам рисунок не зеркалится
    private func face(_ node: SKSpriteNode) {
        node.xScale = sprite.xScale < 0 ? -1 : 1
    }
}
