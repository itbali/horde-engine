import SpriteKit

/// Где в кадре видно самого врага. У кадров есть поля (место под взмах, прыжок, крыло), а виды сложены по-разному:
/// слизень вдвое шире своего роста, ворон — уже. По этой рамке кладут то, что должно лечь на тело (`StatusOverlay`).
/// Меряется один раз на вид по прозрачности кадров ходьбы; заранее и в фоне — `Prewarm`
enum EnemyBody {
    private static var cache: [String: CGRect] = [:]

    /// Рамка тела в долях кадра, (0, 0) — левый нижний угол; `name` — `sprite` вида (как у `EnemyAnimatorComponent`).
    /// Кадра нет или он пустой — весь кадр
    static func box(_ name: String) -> CGRect {
        if let cached = cache[name] { return cached }
        #if DEBUG
        // `-demoHitchLog`: рамку не успели подготовить в фоне — кадр ждёт
        let start = CACurrentMediaTime()
        defer { if GameScene.logHitches { print("BODY \(name) \(Int((CACurrentMediaTime() - start) * 1000))ms") } }
        #endif
        let box = measure(name) ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        cache[name] = box
        return box
    }

    static func isKnown(_ name: String) -> Bool { cache[name] != nil }

    /// Положить рамку, измеренную в фоне
    static func store(_ name: String, _ box: CGRect) {
        if cache[name] == nil { cache[name] = box }
    }

    /// Чтение с диска и разбор кадров; можно звать из любой очереди.
    /// Ширина, середина и верх — средние по шагу (один раскинутый взмах крыльев не раздувает рамку),
    /// низ — самый нижний: это линия ног, а у прыгуна в половине кадров ноги в воздухе
    static func measure(_ name: String) -> CGRect? {
        let dir = "characters/" + EnemyAnimatorComponent.enemyFolder(name)
        let walk = Prewarm.frameNames(in: dir).filter { $0.hasPrefix("walk_") }
        var boxes = walk.compactMap { visible(subdirectory: dir, $0) }
        if boxes.isEmpty, let still = visible(subdirectory: "enemies", name) { boxes = [still] }
        guard !boxes.isEmpty else { return nil }
        func mean(_ value: (CGRect) -> CGFloat) -> CGFloat { boxes.reduce(0) { $0 + value($1) } / CGFloat(boxes.count) }
        let left = mean(\.minX), right = mean(\.maxX), top = mean(\.maxY)
        let bottom = boxes.map(\.minY).min() ?? 0
        return CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
    }

    private static func visible(subdirectory: String, _ name: String) -> CGRect? {
        AssetStore.textureURL(subdirectory: subdirectory, name)
            .flatMap { UIImage(contentsOfFile: $0.path)?.cgImage }.flatMap(visible)
    }

    /// Рамка непрозрачного на картинке (доли, начало снизу слева); мельче 1/96 кадра и бледнее 15% — не в счёт
    static func visible(in image: CGImage) -> CGRect? {
        let scale = min(1, 96 / CGFloat(max(image.width, image.height, 1)))
        let width = max(1, Int(CGFloat(image.width) * scale)), height = max(1, Int(CGFloat(image.height) * scale))
        var alpha = [UInt8](repeating: 0, count: width * height)
        let drawn = alpha.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        var (left, right, top, bottom) = (width, -1, height, -1)
        for y in 0..<height {
            for x in 0..<width where alpha[y * width + x] > 38 {
                left = min(left, x); right = max(right, x)
                top = min(top, y); bottom = max(bottom, y)
            }
        }
        guard right >= left, bottom >= top else { return nil }
        // Строки в памяти идут сверху вниз
        return CGRect(x: CGFloat(left) / CGFloat(width), y: CGFloat(height - 1 - bottom) / CGFloat(height),
                      width: CGFloat(right - left + 1) / CGFloat(width), height: CGFloat(bottom - top + 1) / CGFloat(height))
    }
}
