import SpriteKit

/// Бесконечный тайловый фон: держит плитки только вокруг камеры,
/// докладывает новые при движении и убирает ушедшие за экран.
final class BackgroundManager {
    private var texture: SKTexture
    private var tileSize: CGFloat
    private weak var worldNode: SKNode?
    /// Плитки по координате сетки
    private var tiles: [GridCoord: SKSpriteNode] = [:]

    struct GridCoord: Hashable {
        let x: Int
        let y: Int
    }

    init(biome: String, worldNode: SKNode) {
        self.texture = AssetStore.texture(.backgrounds, "bg_\(biome)")
        self.tileSize = Self.prepare(texture)
        self.worldNode = worldNode
    }

    /// Новые фоны (17.12.2026: Gemini → пиксельная сетка, `scripts/sprites/backgrounds.py`) лежат клетка
    /// в пиксель — не больше 512 px на плитку 800 pt, рисуются без сглаживания; старые 1024 px — плитка 400 pt
    private static func prepare(_ texture: SKTexture) -> CGFloat {
        guard texture.size().width <= 512 else { return GameConfig.backgroundTileSize }
        texture.filteringMode = .nearest
        return GameConfig.pixelBackgroundTileSize
    }

    /// Смена биома на лету (новая волна): все плитки получают новую текстуру;
    /// если у неё другой размер плитки — сетка собирается заново при следующем `update`
    func setBiome(_ name: String) {
        texture = AssetStore.texture(.backgrounds, "bg_\(name)")
        let size = Self.prepare(texture)
        guard size == tileSize else {
            tileSize = size
            for tile in tiles.values { tile.removeFromParent() }
            tiles.removeAll()
            return
        }
        for tile in tiles.values { tile.texture = texture }
    }

    /// Обновить набор плиток под текущую видимую область камеры
    func update(visibleRect: CGRect) {
        guard let worldNode else { return }

        let margin = tileSize * GameConfig.backgroundMargin
        let expanded = visibleRect.insetBy(dx: -margin, dy: -margin)

        let minX = Int(floor(expanded.minX / tileSize))
        let maxX = Int(ceil(expanded.maxX / tileSize))
        let minY = Int(floor(expanded.minY / tileSize))
        let maxY = Int(ceil(expanded.maxY / tileSize))

        var needed = Set<GridCoord>()
        for x in minX...maxX {
            for y in minY...maxY {
                needed.insert(GridCoord(x: x, y: y))
            }
        }

        // Убираем плитки вне области
        for (coord, tile) in tiles where !needed.contains(coord) {
            tile.removeFromParent()
            tiles.removeValue(forKey: coord)
        }

        // Докладываем недостающие
        for coord in needed where tiles[coord] == nil {
            let tile = SKSpriteNode(texture: texture)
            tile.size = CGSize(width: tileSize, height: tileSize)
            tile.position = CGPoint(
                x: CGFloat(coord.x) * tileSize + tileSize / 2,
                y: CGFloat(coord.y) * tileSize + tileSize / 2
            )
            tile.zPosition = GameConfig.Z.background
            worldNode.addChild(tile)
            tiles[coord] = tile
        }
    }
}
