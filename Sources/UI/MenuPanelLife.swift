import SpriteKit

/// Живой фон главного меню из пакета (`main_menu/panel_life.json`): огоньки мигают каждый в своём ритме,
/// экраны-терминалы мерцают строкой развёртки, в окне сверкают молнии. Без файла — ничего.
/// Точки — в пикселях картинки фона (от верхнего левого угла); у iPhone и iPad фоны разные (`phone`, `pad`).
/// Слой кладётся поверх фона по `backgroundRect` (фон растянут с обрезкой краёв).
enum MenuPanelLife {

    /// Сторона (iPhone или iPad):
    /// - `lights` — огоньки: точка, цвет, ритм `blink` — `alarm` (редкое тревожное мигание), `alarm_double` (то же
    ///   двойной вспышкой), `breathe` (ровное дыхание), `breathe_wink` (дыхание и короткие перемигивания), `flicker`
    ///   (живое пламя: фонарь, свеча); `size` — поперечник ореола (22);
    /// - `screens` — экраны-терминалы: прямоугольник (`x`, `y` от верха, `width`, `height`), зелёное мерцание, строка
    ///   развёртки и курсор;
    /// - `windowFlash` — молнии за окном: маска `main_menu/<texture>` во весь фон (светится только небо), оттенок `color`
    private struct PackLife: Decodable {
        struct Light: Decodable {
            let x: CGFloat
            let y: CGFloat
            let color: ContentColor
            var blink: String? = nil
            var size: CGFloat? = nil
        }
        struct Screen: Decodable {
            let x: CGFloat
            let y: CGFloat
            let width: CGFloat
            let height: CGFloat
        }
        struct WindowFlash: Decodable {
            let texture: String
            let color: ContentColor
        }
        struct Side: Decodable {
            let imageSize: [CGFloat]
            let lights: [Light]
            var screens: [Screen]? = nil
            var windowFlash: WindowFlash? = nil
        }
        var phone: Side? = nil
        var pad: Side? = nil
    }

    static func add(to parent: SKNode, backgroundRect rect: CGRect, iPad: Bool, z: CGFloat = -6) {
        guard !MetaStore.reduceEffects,
              let data = AssetStore.data(subdirectory: "main_menu", "panel_life", ext: "json"),
              let life = try? JSONDecoder().decode(PackLife.self, from: data), let side = iPad ? life.pad : life.phone
        else { return }
        addPackLife(side, to: parent, rect: rect, z: z)
    }

    private static func addPackLife(_ side: PackLife.Side, to parent: SKNode, rect: CGRect, z: CGFloat) {
        guard side.imageSize.count == 2, side.imageSize[0] > 0 else { return }
        let k = rect.width / side.imageSize[0]
        let layer = SKNode()
        layer.zPosition = z
        parent.addChild(layer)
        for (i, light) in side.lights.enumerated() {
            let glow = SKSpriteNode(texture: MenuAmbience.dotTexture)
            glow.color = light.color.color
            glow.colorBlendFactor = 1
            glow.blendMode = .add
            let d = (light.size ?? 22) * k
            glow.size = CGSize(width: d, height: d)
            glow.position = CGPoint(x: rect.minX + light.x * k, y: rect.maxY - light.y * k)
            glow.alpha = 0
            layer.addChild(glow)
            let seed = Double((i * 37) % 11) / 11
            let blink: SKAction
            switch light.blink {
            case "alarm":
                blink = .sequence([
                    .wait(forDuration: 0.6 + seed * 1.4),
                    .fadeAlpha(to: 0.9, duration: 0.05), .wait(forDuration: 0.35), .fadeAlpha(to: 0, duration: 0.15),
                ])
            case "alarm_double":
                blink = .sequence([
                    .wait(forDuration: 0.6 + seed * 1.4),
                    .fadeAlpha(to: 0.9, duration: 0.05), .wait(forDuration: 0.35), .fadeAlpha(to: 0, duration: 0.15),
                    .wait(forDuration: 0.25),
                    .fadeAlpha(to: 0.9, duration: 0.05), .wait(forDuration: 0.35), .fadeAlpha(to: 0, duration: 0.15),
                ])
            case "breathe_wink":
                blink = .sequence([
                    .fadeAlpha(to: 0.55, duration: 0.8 + seed), .fadeAlpha(to: 0.15, duration: 0.8 + seed),
                    .wait(forDuration: seed * 2),
                    .fadeAlpha(to: 0.8, duration: 0.04), .fadeAlpha(to: 0, duration: 0.08),
                    .fadeAlpha(to: 0.8, duration: 0.04), .fadeAlpha(to: 0.15, duration: 0.1),
                ])
            case "flicker":
                // Пламя: неровно, без пауз — каждый шаг своя яркость и длительность
                blink = .sequence((0..<6).map { step in
                    .fadeAlpha(to: 0.45 + 0.35 * CGFloat((i * 7 + step * 5) % 9) / 9, duration: 0.08 + 0.05 * Double((i + step) % 4))
                })
            default:
                blink = .sequence([.fadeAlpha(to: 0.6, duration: 0.9 + seed), .fadeAlpha(to: 0.2, duration: 0.9 + seed)])
            }
            glow.run(.sequence([.wait(forDuration: seed * 1.5), .repeatForever(blink)]))
        }

        for s in side.screens ?? [] {
            addTerminal(CGRect(x: rect.minX + s.x * k, y: rect.maxY - (s.y + s.height) * k, width: s.width * k, height: s.height * k),
                        k: k, to: layer)
        }

        if let window = side.windowFlash {
            // Далёкие молнии — двойная вспышка раз в несколько секунд. Светится только небо за окном:
            // маска по картинке фона (scripts/sprites/menu_window_mask.py)
            let flashTexture = AssetStore.texture(.mainMenu, window.texture)
            flashTexture.filteringMode = .nearest
            let flash = SKSpriteNode(texture: flashTexture, size: rect.size)
            flash.position = CGPoint(x: rect.midX, y: rect.midY)
            flash.color = window.color.color
            flash.colorBlendFactor = 1
            flash.blendMode = .add
            flash.alpha = 0
            layer.addChild(flash)
            flash.run(.repeatForever(.sequence([
                .wait(forDuration: 4, withRange: 4),
                .fadeAlpha(to: 0.8, duration: 0.04), .fadeAlpha(to: 0.15, duration: 0.1),
                .fadeAlpha(to: 0.55, duration: 0.04), .fadeAlpha(to: 0, duration: 0.5),
            ])))
        }
    }

    /// Экран-терминал: зелёное мерцание и бегущая сверху вниз строка развёртки, мигающий курсор
    private static func addTerminal(_ screen: CGRect, k: CGFloat, to layer: SKNode) {
        let flicker = SKSpriteNode(color: SKColor(red: 0.3, green: 1, blue: 0.4, alpha: 1), size: screen.size)
        flicker.position = CGPoint(x: screen.midX, y: screen.midY)
        flicker.blendMode = .add
        flicker.alpha = 0.04
        layer.addChild(flicker)
        flicker.run(.repeatForever(.sequence([
            .fadeAlpha(to: 0.1, duration: 0.07), .fadeAlpha(to: 0.03, duration: 0.11),
            .wait(forDuration: 0.4), .fadeAlpha(to: 0.07, duration: 0.05), .fadeAlpha(to: 0.04, duration: 0.2),
            .wait(forDuration: 1.1),
        ])))
        let scan = SKSpriteNode(color: SKColor(red: 0.5, green: 1, blue: 0.6, alpha: 1),
                                size: CGSize(width: screen.width, height: max(1, 3 * k)))
        scan.blendMode = .add
        scan.alpha = 0.22
        layer.addChild(scan)
        scan.run(.repeatForever(.sequence([
            .move(to: CGPoint(x: screen.midX, y: screen.maxY), duration: 0),
            .move(to: CGPoint(x: screen.midX, y: screen.minY), duration: 1.8),
            .wait(forDuration: 0.6),
        ])))
        let cursor = SKSpriteNode(color: SKColor(red: 0.5, green: 1, blue: 0.55, alpha: 1),
                                  size: CGSize(width: 5 * k, height: 7 * k))
        cursor.position = CGPoint(x: screen.minX + screen.width * 0.12, y: screen.minY + screen.height * 0.18)
        layer.addChild(cursor)
        cursor.run(.repeatForever(.sequence([.wait(forDuration: 0.5), .hide(), .wait(forDuration: 0.5), .unhide()])))
    }
}
