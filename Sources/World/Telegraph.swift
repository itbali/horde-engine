import SpriteKit

/// Метка-предупреждение на земле: где и когда ударит босс (или авиаудар).
/// Рисованная метка `effects/telegraph_<стиль>` (scripts/sprites/telegraphs.py) встаёт сразу во весь
/// радиус удара — её край совпадает с радиусом (`rim` — доля половины кадра, где лежит край). Время до
/// удара показывает её светящаяся копия: растёт из центра и доходит до края ровно в момент удара;
/// последнюю четверть метка мигает. Нет кадров — прежний растущий круг.
/// Слабый телефон / Reduce Motion: без светящейся копии, метка просто проявляется.
enum Telegraph {

    /// Доля половины кадра, на которой лежит край метки (как при выгрузке)
    static let rim: CGFloat = 0.94

    /// `tint` — перекрасить рисованную метку (лужа ведьмы — в зелёный)
    static func make(style: String?, radius: CGFloat, duration: TimeInterval, color: SKColor, tint: SKColor? = nil) -> SKNode {
        let node = mark(style: style, radius: radius, duration: duration, color: color, tint: tint)
        // Свой авиаудар герою не вредит — остальное знаком «!» отличается от безобидных пятен и без цвета
        if style != "airstrike" { ColorMark.add(.danger, to: node, at: .zero, size: min(60, max(24, radius * 0.6))) }
        return node
    }

    private static func mark(style: String?, radius: CGFloat, duration: TimeInterval, color: SKColor, tint: SKColor?) -> SKNode {
        guard let style, let frames = VFX.frames("telegraph_" + style), let texture = frames.textures("play").first else {
            return fallback(radius: radius, duration: duration, color: color)
        }
        let node = SKNode()
        let side = 2 * radius / rim
        let decal = SKSpriteNode(texture: texture, size: CGSize(width: side, height: side))
        decal.alpha = 0
        if let tint {
            decal.color = tint
            decal.colorBlendFactor = 0.75
        }
        node.addChild(decal)
        let appear = min(0.15, duration * 0.3)
        let blink = duration * 0.25
        decal.run(.sequence([
            .fadeAlpha(to: 0.9, duration: appear),
            .wait(forDuration: max(0, duration - appear - blink)),
            .repeat(.sequence([.fadeAlpha(to: 0.55, duration: 0.06), .fadeAlpha(to: 1, duration: 0.06)]),
                    count: max(1, Int(blink / 0.12))),
        ]))

        if !MetaStore.reduceEffects {
            let timer = SKSpriteNode(texture: texture, size: decal.size)
            if let tint {
                timer.color = tint
                timer.colorBlendFactor = 0.75
            }
            timer.blendMode = .add
            timer.alpha = 0.55
            timer.setScale(0.08)
            node.addChild(timer)
            let grow = SKAction.scale(to: 1, duration: duration)
            grow.timingMode = .easeIn
            timer.run(grow)
        }
        node.run(.sequence([.wait(forDuration: duration), .removeFromParent()]))
        return node
    }

    /// Стрелка рывка (`telegraph_<стиль>`, остриё вверх): начинается у ног (точка узла) и тянется на
    /// `length` вверх по узлу — поворачивает её владелец. Светящаяся копия вытягивается от ног к острию.
    static func arrow(style: String, length: CGFloat, duration: TimeInterval, color: SKColor) -> SKNode {
        guard let frames = VFX.frames("telegraph_" + style), let texture = frames.textures("play").first else {
            return fallback(radius: length * 0.3, duration: duration, color: color)
        }
        let node = SKNode()
        let size = CGSize(width: length * frames.size.width / max(frames.size.height, 1), height: length)
        let decal = SKSpriteNode(texture: texture, size: size)
        decal.anchorPoint = CGPoint(x: 0.5, y: 0)
        decal.alpha = 0
        node.addChild(decal)
        let blink = duration * 0.25
        decal.run(.sequence([
            .fadeAlpha(to: 0.9, duration: 0.15),
            .wait(forDuration: max(0, duration - 0.15 - blink)),
            .repeat(.sequence([.fadeAlpha(to: 0.55, duration: 0.06), .fadeAlpha(to: 1, duration: 0.06)]),
                    count: max(1, Int(blink / 0.12))),
        ]))
        if !MetaStore.reduceEffects {
            let timer = SKSpriteNode(texture: texture, size: size)
            timer.anchorPoint = CGPoint(x: 0.5, y: 0)
            timer.blendMode = .add
            timer.alpha = 0.55
            timer.yScale = 0.05
            node.addChild(timer)
            let grow = SKAction.scaleY(to: 1, duration: duration)
            grow.timingMode = .easeIn
            timer.run(grow)
        }
        node.run(.sequence([.wait(forDuration: duration), .removeFromParent()]))
        return node
    }

    /// Прежний вид: круг растёт за время заряда
    private static func fallback(radius: CGFloat, duration: TimeInterval, color: SKColor) -> SKNode {
        let circle = SKShapeNode(circleOfRadius: radius)
        circle.strokeColor = color.withAlphaComponent(0.9)
        circle.fillColor = color.withAlphaComponent(0.15)
        circle.lineWidth = 3
        circle.setScale(0.2)
        circle.run(.sequence([.scale(to: 1, duration: duration), .removeFromParent()]))
        return circle
    }
}
