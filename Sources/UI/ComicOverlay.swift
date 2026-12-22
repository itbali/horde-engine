import SpriteKit

/// Комиксы пакета (`story/story.json` скина): сцены из панелей-картинок `story/<image>.webp` с подписями.
/// Нет файла — нет комиксов (у демо-игры движка их нет). Сцены: `intro` — перед первым забегом,
/// `boss_<id>` — при первой встрече с боссом, финал (`finale`) — после первой победы над боссом `finaleAfter`.
struct StoryContent: Decodable {
    struct Panel: Decodable {
        /// Картинка `story/<image>.webp`
        let image: String
        /// Подпись (ключ перевода); нет — панель без подписи
        var caption: String?
    }
    struct Scene: Decodable {
        let panels: [Panel]
    }
    let scenes: [String: Scene]
    /// id босса, после первой победы над которым показывается `finale`
    var finaleAfter: String?

    static let current: StoryContent? = AssetStore.data(subdirectory: "story", "story", ext: "json")
        .flatMap { try? JSONDecoder().decode(StoryContent.self, from: $0) }

    func scene(_ id: String) -> Scene? { scenes[id].flatMap { $0.panels.isEmpty ? nil : $0 } }
}

/// Какие сцены игрок уже видел (отдельный ключ, сохранение забега не трогаем)
enum StoryStore {
    private static let key = "story_seen"
    static var seen: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: key) }
    }

    /// Сцена, которую ещё не показывали (и она есть в пакете); `markSeen` — сразу отметить показанной
    static func unseen(_ id: String) -> StoryContent.Scene? {
        #if DEBUG
        if id == forced { return StoryContent.current?.scene(id) }
        #endif
        guard let scene = StoryContent.current?.scene(id), !seen.contains(id) else { return nil }
        #if DEBUG
        // Замеры и проверки других экранов комиксами не прерываются
        if BalanceSweep.isRunning { return nil }
        let args = ProcessInfo.processInfo.arguments
        if ["-demoBench", "-demoZoo", "-demoNoStory", "-demoShots"].contains(where: args.contains) { return nil }
        #endif
        return scene
    }

    static func markSeen(_ id: String) { seen.insert(id) }

    /// Сцена в начале забега: вступление; `-demoStory boss_grizzly` (отладка) — любая сцена сразу, даже виденная
    static var startScene: String {
        #if DEBUG
        if let forced { return forced }
        #endif
        return "intro"
    }

    #if DEBUG
    static let forced: String? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-demoStory"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }()
    #endif
}

/// Страница комикса: панели одна за другой влетают на бумагу косо срезанными кусками (как в старых комиксах
/// и на загрузочных экранах GTA), у каждой — жёлтая плашка подписи. Тап — следующая панель, после последней —
/// закрыть; «ПРОПУСТИТЬ» — сразу закрыть.
final class ComicOverlay: SKNode, FocusLayer, FocusHost {
    var onFinish: (() -> Void)?

    private let sceneSize: CGSize
    private let story: StoryContent.Scene
    private let insets: UIEdgeInsets
    private var shown = 0
    private var panelNodes: [SKNode] = []
    private let hint = SKLabelNode(fontNamed: Skin.font(bold: true))
    private var finished = false

    /// Бумага, контур панели и плашка подписи в духе комиксов 60-х
    static let paper = SKColor(red: 0.96, green: 0.92, blue: 0.82, alpha: 1)
    static let ink = SKColor(red: 0.08, green: 0.07, blue: 0.06, alpha: 1)
    static let captionFill = SKColor(red: 1, green: 0.93, blue: 0.55, alpha: 1)

    init(sceneSize: CGSize, story: StoryContent.Scene, insets: UIEdgeInsets = .zero) {
        self.sceneSize = sceneSize
        self.story = story
        self.insets = insets
        super.init()
        isUserInteractionEnabled = true

        let backdrop = SKSpriteNode(color: Self.paper, size: CGSize(width: sceneSize.width * 1.2, height: sceneSize.height * 1.2))
        addChild(backdrop)
        let page = Self.pageRect(sceneSize, insets: insets)
        let polygons = Self.layout(count: story.panels.count)
        for (i, panel) in story.panels.enumerated() {
            let poly = polygons[min(i, polygons.count - 1)].map {
                CGPoint(x: page.minX + $0.x * page.width, y: page.minY + $0.y * page.height)
            }
            let node = makePanel(panel, polygon: Self.inset(poly, by: 5), index: i)
            node.alpha = 0
            addChild(node)
            panelNodes.append(node)
        }

        hint.text = L("TAP TO CONTINUE")
        hint.fontSize = 12
        hint.fontColor = Self.ink.withAlphaComponent(0.7)
        // Выше системной полоски «домой», но под страницей
        hint.position = CGPoint(x: 0, y: -sceneSize.height / 2 + (insets.bottom > 0 ? 23 : 10))
        hint.zPosition = 30
        hint.run(.repeatForever(.sequence([.fadeAlpha(to: 0.3, duration: 0.6), .fadeAlpha(to: 1, duration: 0.6)])))
        addChild(hint)

        let skip = GameButton(title: L("SKIP"), size: CGSize(width: 110, height: 34), tint: nil, fontSize: 12)
        skip.position = CGPoint(x: sceneSize.width / 2 - insets.right - 70,
                                y: sceneSize.height / 2 - 26)
        skip.zPosition = 40
        skip.role = .back
        skip.onTap = { [weak self] in self?.finish() }
        addChild(skip)

        showNext()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Касания

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { advance() }

    private func advance() {
        if shown < panelNodes.count { showNext() } else { finish() }
    }

    /// Выбор без пальца: «дальше» — на подписи внизу
    var focusAreas: [FocusArea] {
        [FocusArea(rect: hint.frame.insetBy(dx: -12, dy: -5), space: self) { [weak self] in self?.advance() }]
    }

    private func showNext() {
        guard shown < panelNodes.count else { return }
        let node = panelNodes[shown]
        // Влетает со стороны своего угла, чуть крупнее, и садится на место с лёгкой отдачей
        let from = CGVector(dx: (shown % 2 == 0 ? -1 : 1) * 40, dy: (shown < 2 ? 1 : -1) * 24)
        node.position = CGPoint(x: from.dx, y: from.dy)
        node.setScale(1.06)
        let move = SKAction.move(to: .zero, duration: 0.28)
        move.timingMode = .easeOut
        let scale = SKAction.scale(to: 1, duration: 0.28)
        scale.timingMode = .easeOut
        node.run(.group([.fadeIn(withDuration: 0.18), move, scale]))
        SFXManager.shared.play(.pickupItem, volume: 0.35)
        shown += 1
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        isUserInteractionEnabled = false
        run(.sequence([.fadeOut(withDuration: 0.2), .run { [weak self] in self?.onFinish?() }]))
    }

    // MARK: Панель

    private func makePanel(_ panel: StoryContent.Panel, polygon: [CGPoint], index: Int) -> SKNode {
        let node = SKNode()
        node.zPosition = CGFloat(10 + index)
        let path = CGMutablePath()
        path.addLines(between: polygon)
        path.closeSubpath()
        let box = path.boundingBox

        let crop = SKCropNode()
        let mask = SKShapeNode(path: path)
        mask.fillColor = .white
        mask.strokeColor = .clear
        crop.maskNode = mask
        if let texture = AssetStore.optionalTexture(subdirectory: "story", panel.image) {
            let image = SKSpriteNode(texture: texture)
            // Заполнить рамку панели целиком (лишнее срезается маской)
            let k = max(box.width / texture.size().width, box.height / texture.size().height)
            image.size = CGSize(width: texture.size().width * k, height: texture.size().height * k)
            image.position = CGPoint(x: box.midX, y: box.midY)
            crop.addChild(image)
        } else {
            let blank = SKShapeNode(path: path)
            blank.fillColor = SKColor(white: 0.3, alpha: 1)
            crop.addChild(blank)
        }
        node.addChild(crop)

        let frame = SKShapeNode(path: path)
        frame.fillColor = .clear
        frame.strokeColor = Self.ink
        frame.lineWidth = 4
        frame.lineJoin = .miter
        node.addChild(frame)

        if let key = panel.caption {
            node.addChild(makeCaption(L(key), in: polygon, box: box))
        }
        return node
    }

    /// Жёлтая плашка подписи у верхнего края панели (у нижней панели — у нижнего), с переносом строк
    private func makeCaption(_ text: String, in polygon: [CGPoint], box: CGRect) -> SKNode {
        let maxWidth = max(140, min(box.width * 0.86, 360))
        let lines = ChoiceCard.wrap([text], font: Skin.font(bold: true), size: 13, width: maxWidth - 16)
        let lineHeight: CGFloat = 16
        let height = CGFloat(lines.count) * lineHeight + 10
        let width = min(maxWidth, (lines.map { Self.textWidth($0, size: 13) }.max() ?? 100) + 18)
        let plate = SKShapeNode(rect: CGRect(x: 0, y: 0, width: width, height: height))
        plate.fillColor = Self.captionFill
        plate.strokeColor = Self.ink
        plate.lineWidth = 2.5
        // Отступ внутрь: косые края срезают углы рамки
        let topEdge = box.maxY - 12 - height
        let top = box.midY > 0 || box.height > sceneSize.height * 0.6
        plate.position = CGPoint(x: box.minX + box.width * 0.06, y: top ? topEdge : box.minY + 12)
        plate.zPosition = 3
        for (i, line) in lines.enumerated() {
            let label = SKLabelNode(fontNamed: Skin.font(bold: true))
            label.text = line
            label.fontSize = 13
            label.fontColor = Self.ink
            label.horizontalAlignmentMode = .left
            label.verticalAlignmentMode = .center
            label.position = CGPoint(x: 9, y: height - 5 - lineHeight * (CGFloat(i) + 0.5))
            plate.addChild(label)
        }
        return plate
    }

    private static func textWidth(_ text: String, size: CGFloat) -> CGFloat {
        let label = SKLabelNode(fontNamed: Skin.font(bold: true))
        label.fontSize = size
        label.text = text
        return label.frame.width
    }

    // MARK: Раскладка

    /// Страница — экран за вычетом полей и вырезов; на iPad в портрете — полоса по центру
    static func pageRect(_ size: CGSize, insets: UIEdgeInsets) -> CGRect {
        let w = size.width - max(24, insets.left) - max(24, insets.right)
        let h = min(size.height - 64, w * 0.62)
        return CGRect(x: -w / 2 + (max(24, insets.left) - max(24, insets.right)) / 2, y: -h / 2 + 4, width: w, height: h)
    }

    /// Косые панели в долях страницы (0…1, y вверх). 1 — во всю страницу; 2 — две половины с косым разрезом;
    /// 3 — широкая сверху и две снизу; 4 — четыре с косым крестом
    static func layout(count: Int) -> [[CGPoint]] {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        switch count {
        case 1:
            return [[p(0, 0), p(1, 0), p(1, 1), p(0, 1)]]
        case 2:
            return [[p(0, 0), p(0.46, 0), p(0.56, 1), p(0, 1)],
                    [p(0.48, 0), p(1, 0), p(1, 1), p(0.58, 1)]]
        case 3:
            return [[p(0, 0.56), p(1, 0.48), p(1, 1), p(0, 1)],
                    [p(0, 0), p(0.52, 0), p(0.6, 0.53), p(0, 0.54)],
                    [p(0.54, 0), p(1, 0), p(1, 0.46), p(0.62, 0.53)]]
        default:
            // Косой крест: вертикаль от (0.56, 1) к (0.44, 0), горизонталь от (0, 0.55) к (1, 0.45)
            let cx = (0.5 as CGFloat), cy = (0.5 as CGFloat)
            return [[p(0, 0.55), p(cx, cy), p(0.56, 1), p(0, 1)],
                    [p(cx, cy), p(1, 0.45), p(1, 1), p(0.56, 1)],
                    [p(0, 0), p(0.44, 0), p(cx, cy), p(0, 0.55)],
                    [p(0.44, 0), p(1, 0), p(1, 0.45), p(cx, cy)]]
        }
    }

    /// Многоугольник, ужатый к центру на `d` точек (поля между панелями)
    static func inset(_ poly: [CGPoint], by d: CGFloat) -> [CGPoint] {
        let c = CGPoint(x: poly.map(\.x).reduce(0, +) / CGFloat(poly.count), y: poly.map(\.y).reduce(0, +) / CGFloat(poly.count))
        return poly.map { v in
            let dx = c.x - v.x, dy = c.y - v.y
            let len = max(1, hypot(dx, dy))
            return CGPoint(x: v.x + dx / len * d * 1.4, y: v.y + dy / len * d * 1.4)
        }
    }
}
