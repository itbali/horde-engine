import CoreText
import SpriteKit

extension Skin {
    /// Вид цифр урона: `skin.json` → `damageNumbers` (любое поле можно опустить)
    struct DamageNumbers: Equatable {
        /// Обычный урон: цвет, обводка, размер шрифта. Размер — в точках мира: камера отдаляет его вдвое
        /// (`GameConfig.cameraZoom`), 18 здесь — около 9 на экране
        var color = SKColor(red: 1, green: 0.62, blue: 0.11, alpha: 1)
        var outline = SKColor(red: 0.16, green: 0.05, blue: 0.02, alpha: 1)
        var size: CGFloat = 18
        /// Крит: число внутри звезды
        var critColor = SKColor(red: 1, green: 1, blue: 1, alpha: 1)
        var critOutline = SKColor(red: 0.36, green: 0.02, blue: 0.02, alpha: 1)
        var critSize: CGFloat = 20
        /// Картинка звезды `ui_icons/<critIcon>.webp`, без ключа — `crit_star`; нет файла — звезду рисует движок цветом `critStar`
        var critIcon: String?
        var critStar = SKColor(red: 0.95, green: 0.2, blue: 0.13, alpha: 1)

        static let sizes: ClosedRange<CGFloat> = 10...40
        static let defaultIcon = "crit_star"
    }
}

/// Готовые картинки цифр урона: 0–9 с обводкой в двух видах и звезда крита — одной текстурой. Число собирается из
/// кусков атласа, поэтому попадание не рисует текст заново, а весь экран цифр уходит на видеокарту вместе
final class DamageNumberArt {
    /// Десять цифр одного вида; ячейки одинаковые, шаг общий
    struct Face {
        let digits: [SKTexture]
        let cell: CGSize
        let step: CGFloat

        func width(_ count: Int) -> CGFloat { step * CGFloat(count - 1) + cell.width }
    }

    let plain: Face
    let crit: Face
    let star: SKTexture
    /// Поперечник звезды для коротких чисел и предел: дальше ужимается само число
    let starSize: ClosedRange<CGFloat>

    /// Какую долю звезды по ширине занимает число
    static let starRoom: CGFloat = 0.72

    private let style: Skin.DamageNumbers, textScale: CGFloat
    private static var cached: DamageNumberArt?

    /// Атлас вида; рисуется заново, только если сменился вид или «крупный текст» в настройках
    static func shared(_ style: Skin.DamageNumbers, textScale: CGFloat = MetaStore.textScale) -> DamageNumberArt {
        if let cached, cached.style == style, cached.textScale == textScale { return cached }
        let art = DamageNumberArt(style, textScale: textScale)
        cached = art
        return art
    }

    /// Поперечник звезды и во сколько раз ужать число из `count` цифр, чтобы оно легло внутрь
    func fit(_ count: Int) -> (star: CGFloat, number: CGFloat) {
        let width = crit.width(count)
        let star = min(starSize.upperBound, max(starSize.lowerBound, width / Self.starRoom))
        return (star, min(1, star * Self.starRoom / width))
    }

    // MARK: Рисование

    private init(_ style: Skin.DamageNumbers, textScale: CGFloat) {
        (self.style, self.textScale) = (style, textScale)
        let plain = Glyphs(size: style.size * textScale), crit = Glyphs(size: style.critSize * textScale)
        let base = style.critSize * textScale * 2.7
        starSize = base...(base * 1.35)
        let side = starSize.upperBound.rounded(.up)
        // Ряд обычных, ряд критов, звезда; зазор — чтобы соседи не просвечивали при сглаживании
        let gap: CGFloat = 2
        func rects(_ g: Glyphs, y: CGFloat) -> [CGRect] {
            (0..<10).map { CGRect(x: gap + CGFloat($0) * (g.cell.width + gap), y: y, width: g.cell.width, height: g.cell.height) }
        }
        let plainRects = rects(plain, y: gap)
        let critRects = rects(crit, y: gap + plain.cell.height + gap)
        let starRect = CGRect(x: gap, y: critRects[0].maxY + gap, width: side, height: side)
        let size = CGSize(width: max(plainRects[9].maxX, critRects[9].maxX, starRect.maxX) + gap, height: starRect.maxY + gap)
        let icon = AssetStore.image(subdirectory: "ui_icons", style.critIcon ?? Skin.DamageNumbers.defaultIcon)
        if icon == nil, let name = style.critIcon { NSLog("damageNumbers: нет картинки ui_icons/%@.webp — звезду рисует движок", name) }
        let image = UIGraphicsImageRenderer(size: size).image { renderer in
            let ctx = renderer.cgContext
            for i in 0..<10 {
                plain.draw(i, in: plainRects[i], fill: style.color, outline: style.outline, ctx)
                crit.draw(i, in: critRects[i], fill: style.critColor, outline: style.critOutline, ctx)
            }
            if let icon {
                let k = side / max(icon.size.width, icon.size.height)
                let fitted = CGSize(width: icon.size.width * k, height: icon.size.height * k)
                icon.draw(in: CGRect(x: starRect.midX - fitted.width / 2, y: starRect.midY - fitted.height / 2, width: fitted.width, height: fitted.height))
            } else {
                Self.drawStar(in: starRect, fill: style.critStar, outline: style.critOutline, ctx)
            }
        }
        let sheet = SKTexture(image: image)
        func piece(_ r: CGRect) -> SKTexture {
            SKTexture(rect: CGRect(x: r.minX / size.width, y: 1 - r.maxY / size.height, width: r.width / size.width, height: r.height / size.height), in: sheet)
        }
        self.plain = Face(digits: plainRects.map(piece), cell: plain.cell, step: plain.step)
        self.crit = Face(digits: critRects.map(piece), cell: crit.cell, step: crit.step)
        star = piece(starRect)
        sheet.preload {}
    }

    /// Контуры цифр шрифта скина
    private struct Glyphs {
        let paths: [CGPath]
        let border: CGFloat
        let step: CGFloat
        let cell: CGSize
        private let midY: CGFloat

        init(size: CGFloat) {
            let font = CTFontCreateWithName(Skin.boldFont as CFString, size, nil)
            var glyphs = [CGGlyph](repeating: 0, count: 10), advances = [CGSize](repeating: .zero, count: 10)
            CTFontGetGlyphsForCharacters(font, Array("0123456789".utf16), &glyphs, 10)
            CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &advances, 10)
            paths = glyphs.map { CTFontCreatePathForGlyph(font, $0, nil) ?? CGPath(rect: .zero, transform: nil) }
            let boxes = paths.map(\.boundingBoxOfPath)
            let top = boxes.map(\.maxY).max() ?? size, bottom = boxes.map(\.minY).min() ?? 0
            let ink = boxes.map(\.width).max() ?? size
            border = max(1.5, size * 0.13)
            midY = (top + bottom) / 2
            // Обводка соседа не заходит на саму цифру
            step = max(advances.map(\.width).max() ?? 0, ink + border)
            cell = CGSize(width: (ink + 2 * border).rounded(.up) + 1, height: (top - bottom + 2 * border).rounded(.up) + 1)
        }

        func draw(_ digit: Int, in rect: CGRect, fill: SKColor, outline: SKColor, _ ctx: CGContext) {
            ctx.saveGState()
            ctx.translateBy(x: rect.midX, y: rect.midY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.translateBy(x: -paths[digit].boundingBoxOfPath.midX, y: -midY)
            ctx.setLineJoin(.round)
            ctx.setLineWidth(border * 2)
            ctx.setStrokeColor(outline.cgColor)
            ctx.addPath(paths[digit])
            ctx.strokePath()
            ctx.setFillColor(fill.cgColor)
            ctx.addPath(paths[digit])
            ctx.fillPath()
            ctx.restoreGState()
        }
    }

    /// Пухлая пятиконечная звезда с тёмным краем
    private static func drawStar(in rect: CGRect, fill: SKColor, outline: SKColor, _ ctx: CGContext) {
        let line = rect.width * 0.045
        // Звезда ниже своей окружности: сдвиг вниз ставит её по центру квадрата
        let radius = (rect.width / 2 - line) * 1.04
        let center = CGPoint(x: rect.midX, y: rect.midY + radius * 0.07)
        let path = CGMutablePath()
        for i in 0..<10 {
            let r = i % 2 == 0 ? radius : radius * 0.62
            let a = -CGFloat.pi / 2 + CGFloat(i) * .pi / 5
            let point = CGPoint(x: center.x + cos(a) * r, y: center.y + sin(a) * r)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        ctx.saveGState()
        ctx.setLineJoin(.round)
        ctx.setLineWidth(line * 2)
        ctx.setStrokeColor(outline.cgColor)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.setFillColor(fill.cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.restoreGState()
    }
}
