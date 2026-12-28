import SpriteKit

/// Заблаговременная подготовка кадров. Кадры эффектов, врагов, их смертей и статусов читались
/// и декодировались главным потоком при первом показе — посреди боя: кадры по 33–48 мс вместо 16
/// (замер `-demoHitchLog`). Первая версия читала их заранее, но тоже главным потоком: одна порция
/// (эффект на 8–16 кадров) занимала 30+ мс — декодирование идёт уже в `SKTexture(image:)`.
/// Теперь чтение, декодирование и создание текстур — в фоновой очереди; главный поток только
/// кладёт готовые текстуры в кэш AssetStore, загрузка в видеопамять — `SKTexture.preload`.
final class Prewarm {
    /// Сколько волн вперёд готовим врагов и босса
    static let lookahead = 2

    private let queue = DispatchQueue(label: "prewarm", qos: .utility)
    /// Наборы, уже поставленные в очередь (папки внутри assets/)
    private var scheduledDirs = Set<String>()
    private var bodiesScheduled = false

    /// Поставить в очередь всё нужное на волнах до `wave + lookahead`; `hero` — наборы героя, они первыми
    func schedule(wave: Int, hero: [String] = []) {
        scheduleBodies()
        var dirs = hero
        if scheduledDirs.isEmpty {
            dirs += Self.effectNames().map { "effects/" + $0 }
        }
        for type in EnemyType.allCases where type.unlockWave <= wave + Self.lookahead {
            for suffix in ["", "_death", "_fire", "_ice", "_poison"] {
                dirs.append("characters/" + EnemyAnimatorComponent.enemyFolder(type.art + suffix))
            }
        }
        // Покадровые препятствия и декор биомов ближайших волн (папок без meta.json просто нет)
        for w in wave...(wave + Self.lookahead) {
            let biome = Biome.forWave(w)
            for item in biome.obstacles + biome.props { dirs.append("obstacles_anim/" + item.name) }
        }
        // Босс ближайшей волны-босса
        let bossWave = GameRules.current.waves.bossWave(atOrBefore: wave + Self.lookahead)
        if bossWave >= wave, bossWave > 0 {
            let boss = "characters/" + EnemyAnimatorComponent.bossFolder(BossType.forWave(bossWave).art)
            dirs += [boss, boss + "_death", boss + "_skill"]
        }
        // Мини-босс ближайшей волны мини-босса и те, кого он зовёт (крысы короля и щитоносцы капитана могут
        // выйти раньше своей волны или не входить в пул волны вовсе)
        for w in wave...(wave + Self.lookahead) where GameRules.current.waves.isMiniBossWave(w) {
            let mini = BossType.miniForWave(w)
            let dir = "characters/" + EnemyAnimatorComponent.bossFolder(mini.art)
            dirs += [dir, dir + "_death", dir + "_skill"]
            for kind in mini.def.summonPool {
                dirs += ["characters/" + EnemyAnimatorComponent.enemyFolder(kind.art), "characters/" + EnemyAnimatorComponent.enemyFolder(kind.art + "_death")]
            }
        }
        // Файлы новых наборов, которых ещё нет в кэше
        var files: [(key: String, dir: String, name: String)] = []
        for dir in dirs where scheduledDirs.insert(dir).inserted {
            for name in Self.frameNames(in: dir) where !AssetStore.isCached(dir + "/" + name) {
                files.append((dir + "/" + name, dir, name))
            }
        }
        guard !files.isEmpty else { return }

        queue.async {
            var ready: [(String, SKTexture)] = []
            func deliver() {
                let batch = ready
                ready.removeAll()
                DispatchQueue.main.async {
                    for (key, texture) in batch { AssetStore.store(key, texture) }
                    SKTexture.preload(batch.map(\.1)) {}
                }
            }
            for file in files {
                guard let url = AssetStore.textureURL(subdirectory: file.dir, file.name),
                      let image = UIImage(contentsOfFile: url.path) else { continue }
                // Декодируем здесь, в фоне, а не при первой отрисовке
                ready.append((file.key, SKTexture(image: image.preparingForDisplay() ?? image)))
                if ready.count >= 16 { deliver() }
            }
            if !ready.isEmpty { deliver() }
        }
    }

    /// Рамки тел (`EnemyBody`) под эффекты статусов: все виды сразу, раз за забег — призванный и зверь подземелья приходят
    /// раньше своей волны. Своя очередь: не ждать, пока прочитаются кадры. Пакету без таких эффектов не нужны
    private func scheduleBodies() {
        guard !bodiesScheduled, StatusOverlay.isAvailable else { return }
        bodiesScheduled = true
        let names = EnemyType.allCases.map(\.art).filter { !EnemyBody.isKnown($0) }
        guard !names.isEmpty else { return }
        DispatchQueue(label: "prewarm.bodies", qos: .utility).async {
            for name in names {
                guard let box = EnemyBody.measure(name) else { continue }
                DispatchQueue.main.async { EnemyBody.store(name, box) }
            }
        }
    }

    /// Имена кадров набора по его meta.json: «anim_01»…
    static func frameNames(in dir: String) -> [String] {
        struct Meta: Decodable { let animations: [String: Int] }
        guard let data = AssetStore.data(subdirectory: dir, "meta", ext: "json"),
              let meta = try? JSONDecoder().decode(Meta.self, from: data) else { return [] }
        return meta.animations.flatMap { anim, count in
            count > 0 ? (1...count).map { anim + "_" + String(format: "%02d", $0) } : []
        }
    }

    /// Папки assets/effects/* в бандле
    private static func effectNames() -> [String] {
        AssetStore.folderNames("effects")
    }
}
