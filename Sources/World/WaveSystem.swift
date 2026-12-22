import SpriteKit

/// Волны 2.0.1 (`WaveSystem`: currentWave, totalEnemiesInWave, enemiesSpawned,
/// isBreakTime, breakTimer, spawnInterval). Числа — из пакета (`rules.json` → `waves`, `GameRules.Waves`):
/// - врагов в волне N и пауза между выходами — формулы по волне (у зомби-игры 10 + 5·N и max(0.5, 2 − 0.1·N) с);
/// - пул типов: все, чей порог unlockWave ≤ N, рулетка по spawnWeight;
/// - каждая `bossEvery`-я волна боссовая: сначала обычные враги, после зачистки —
///   «BOSS IS COMING...», затем босс; волна закрыта, когда живых нет;
/// - между волнами короткий перерыв.
final class WaveSystem {

    enum Phase: Equatable {
        case spawning
        case bossIntro
        case bossFight
        /// Победа над боссом — сцена ждёт выбора игрока (Armory / Continue)
        case awaitingContinue
        case breakTime
    }

    /// Правила волн пакета
    static var rules: GameRules.Waves { GameRules.current.waves }

    /// Жёсткий потолок живых врагов (производительность мобилки)
    let maxAlive = WaveSystem.rules.maxAlive
    /// Длительность интро босса и перерыва между волнами, с
    static var bossIntroDuration: TimeInterval { rules.bossIntroSeconds }
    static var breakDuration: TimeInterval { rules.breakSeconds }

    private(set) var wave: Int
    private(set) var total: Int
    private(set) var spawned = 0
    private(set) var killed = 0
    private(set) var phase: Phase = .spawning
    private var timer: TimeInterval = 0
    private var spawnTimer: TimeInterval = 0

    /// Каждая `bossEvery`-я волна — боссовая; в задании дня боссов нет (`bossWaves = false`), кроме босса дня
    var isBossWave: Bool { forcedBoss != nil || (bossWaves && Self.rules.isBossWave(wave)) }
    var bossWaves = true
    /// Босс дня (`DailyChallenge.Goal.boss`): эта волна — его, после небольшой разминки
    private(set) var forcedBoss: BossType?

    /// Мини-босс между боссами (у зомби-игры 5, 15, 25…; 18.12.2026): выходит, когда выпущена доля `releaseAt`
    /// волны, и волна не закрывается, пока он жив (сцена считает его среди живых). В задании дня его нет, как и боссов
    var isMiniBossWave: Bool { bossWaves && forcedBoss == nil && Self.rules.isMiniBossWave(wave) }
    private(set) var miniBossReleased = false
    /// Доля волны, после которой выходит мини-босс
    static var miniBossAt: Double { rules.miniBoss.releaseAt }

    /// Задание «убей босса»: текущая волна — `warmup` обычных врагов, затем этот босс
    func forceBoss(_ type: BossType, warmup: Int) {
        forcedBoss = type
        total = warmup
    }

    /// Начало новой волны (номер)
    var onWaveStarted: ((Int) -> Void)?
    /// Обычные враги боссовой волны зачищены — показать «BOSS IS COMING...»
    var onBossIntro: (() -> Void)?
    /// Пора выпускать босса
    var onSpawnBoss: ((BossType) -> Void)?
    /// Пора выпускать мини-босса (`isMiniBossWave`)
    var onSpawnMiniBoss: ((BossType) -> Void)?
    /// Волна закрыта (номер, была ли боссовой)
    var onWaveCompleted: ((Int, Bool) -> Void)?

    /// `seed` — зерно забега (`RunState.seed`): из него — кто выйдет, по номеру волны и выхода. Два забега с одним зерном видят
    /// одних и тех же врагов в одном порядке. Где именно они появятся — случайно: место зависит от экрана и препятствий
    init(startWave: Int, seed: UInt64 = RunSeed.random()) {
        wave = max(1, startWave)
        total = WaveSystem.enemyCount(for: wave)
        self.seed = seed
    }

    private var seed: UInt64
    /// Который по счёту враг сверх волны (`extraEnemy`)
    private var extras = 0

    private func dice(_ stream: String, _ number: Int) -> SeededGenerator { RunSeed.generator(seed, stream, wave * 100_000 + number) }

    static func enemyCount(for wave: Int) -> Int { rules.enemies.int(wave) }

    /// Пауза между выходами врагов на волне, с (её же считает задание дня — `DailyChallenge.killTarget`)
    static func spawnInterval(wave: Int) -> TimeInterval { rules.spawnInterval.value(wave) }

    private var spawnInterval: TimeInterval { Self.spawnInterval(wave: wave) }

    /// Вызывает сцена при убийстве любого врага волны (включая миньонов)
    func registerKill() {
        killed += 1
    }

    /// Счётчик для HUD: «Hostiles: убито/всего»
    var hostilesKilled: Int { min(killed, total) }

    /// Правила ежедневного испытания (`DailyChallenge.Rule`): пачки ×2, элита ×3, враги быстрее
    var batchMultiplier = 1
    var eliteMultiplier: Double = 1
    var speedMultiplier: CGFloat = 1

    /// Отладка: считать волну заспавненной (сразу к боссу)
    func skipSpawning() { spawned = total }

    /// Отладка (DEV-панель): новые враги волны не выходят, волна не закрывается — спокойно проверять
    /// вызванных вручную
    var debugHold = false

    /// Отладка (полигон): следующая волна — с тем же номером (волны не растут)
    var repeatWave = false
    /// Отладка (полигон): новая волна стоит (`debugHold`), пока её не включат
    var holdNextWave = false

    /// Отладка: номер волны без её перезапуска (`-demoScreen evolution`)
    func debugSetWave(_ number: Int) { wave = number }

    /// Отладка (полигон): волна `number` с начала, на месте — без новой сцены
    func debugStart(wave number: Int) {
        wave = max(1, number)
        resetWave()
    }

    /// Игрок выбрал «продолжить» после босса
    func continueAfterBoss() {
        guard phase == .awaitingContinue else { return }
        startNextWave()
    }

    /// Новые враги для мира; сцена регистрирует их сама
    func update(deltaTime dt: TimeInterval, aliveEnemies: Int, bossAlive: Bool,
                visibleRect: CGRect, target: PlayerEntity) -> [EnemyEntity] {
        switch phase {
        case .spawning:
            if debugHold { return [] }
            var result: [EnemyEntity] = []
            spawnTimer += dt
            while spawnTimer >= spawnInterval, spawned < total, aliveEnemies + result.count < maxAlive {
                spawnTimer -= spawnInterval
                // Поздние волны выпускают врагов пачками (`Difficulty.spawnBatch`)
                for _ in 0..<Difficulty.spawnBatch(wave: wave) * batchMultiplier
                where spawned < total && aliveEnemies + result.count < maxAlive {
                    if let enemy = spawnEnemy(visibleRect: visibleRect, target: target) {
                        result.append(enemy)
                    }
                    spawned += 1
                }
            }
            if spawned >= total {
                spawnTimer = 0
            }
            if isMiniBossWave, !miniBossReleased, Double(spawned) >= Double(total) * Self.miniBossAt {
                miniBossReleased = true
                onSpawnMiniBoss?(BossType.miniForWave(wave))
                return result
            }
            if spawned >= total, aliveEnemies == 0, result.isEmpty {
                if isBossWave {
                    phase = .bossIntro
                    timer = WaveSystem.bossIntroDuration
                    onBossIntro?()
                } else {
                    complete()
                }
            }
            return result

        case .bossIntro:
            timer -= dt
            if timer <= 0 {
                phase = .bossFight
                onSpawnBoss?(forcedBoss ?? BossType.forWave(wave))
            }
            return []

        case .bossFight:
            if !bossAlive, aliveEnemies == 0 {
                complete()
            }
            return []

        case .awaitingContinue:
            return []

        case .breakTime:
            timer -= dt
            if timer <= 0 {
                startNextWave()
            }
            return []
        }
    }

    private func complete() {
        let wasBoss = isBossWave
        if wasBoss {
            phase = .awaitingContinue
        } else {
            phase = .breakTime
            timer = WaveSystem.breakDuration
        }
        onWaveCompleted?(wave, wasBoss)
    }

    private func startNextWave() {
        // Полигон: та же волна снова — но враги другие
        if repeatWave { seed = RunSeed.random() } else { wave += 1 }
        if holdNextWave { debugHold = true }
        resetWave()
    }

    private func resetWave() {
        total = WaveSystem.enemyCount(for: wave)
        spawned = 0
        killed = 0
        spawnTimer = 0
        timer = 0
        miniBossReleased = false
        extras = 0
        phase = .spawning
        onWaveStarted?(wave)
    }

    // MARK: Спавн

    /// Враги сверх волны (события: засада, охрана сундука): тип волны, правила испытания дня.
    /// `elite: true` — точно элита; `levels` — на сколько волн сильнее нынешней (мини-карта); `where` — только такие виды
    /// (никого — nil)
    func extraEnemy(target: PlayerEntity, elite: Bool = false, levels: Int = 0, where fits: (EnemyType) -> Bool = { _ in true }) -> EnemyEntity? {
        var rng = dice("extra", extras)
        extras += 1
        let wave = wave + levels
        guard let type = pickType(wave: wave, field: target.field.weights, where: fits, using: &rng) else { return nil }
        let isElite = elite || rng.unit() < Difficulty.eliteChance(wave: wave) * target.field.elite
        let enemy = EnemyEntity(type: type, wave: wave, target: target, isElite: isElite)
        if speedMultiplier != 1, let chase = enemy.component(ofType: ChaseComponent.self) {
            chase.speed *= speedMultiplier
        }
        return enemy
    }

    private func spawnEnemy(visibleRect: CGRect, target: PlayerEntity) -> EnemyEntity? {
        var rng = dice("spawn", spawned)
        guard let type = pickType(wave: wave, field: target.field.weights, using: &rng) else { return nil }
        let eliteChance = eliteMultiplier > 1 ? max(0.1, Difficulty.eliteChance(wave: wave) * eliteMultiplier)
                                             : Difficulty.eliteChance(wave: wave)
        let elite = rng.unit() < eliteChance * target.field.elite
        let enemy = EnemyEntity(type: type, wave: wave, target: target, isElite: elite)
        if speedMultiplier != 1, let chase = enemy.component(ofType: ChaseComponent.self) {
            chase.speed *= speedMultiplier
        }
        // Часть волны вылезает из земли в кадре, не ближе `EnemyEmerge.minDistance` к герою
        if rng.unit() < EnemyEmerge.share(wave: wave), let point = emergePoint(in: visibleRect, near: target.position) {
            enemy.position = point
            enemy.wantsEmerge = true
        } else {
            enemy.position = spawnPoint(around: visibleRect)
        }
        return enemy
    }

    private func emergePoint(in rect: CGRect, near hero: CGPoint) -> CGPoint? {
        let area = rect.insetBy(dx: 50, dy: 50)
        guard area.width > 0, area.height > 0 else { return nil }
        for _ in 0..<12 {
            let p = CGPoint(x: .random(in: area.minX...area.maxX), y: .random(in: area.minY...area.maxY))
            if hypot(p.x - hero.x, p.y - hero.y) >= EnemyEmerge.minDistance, isBlocked?(p) != true { return p }
        }
        return nil
    }

    /// Множители веса врагов от карты (`Biome.enemies`): на болоте чаще жабы
    var enemyWeights: [String: Double] = [:]

    /// Взвешенная рулетка по типам, открытым к текущей волне; `field` — веса погоды и времени суток поверх карты
    private func pickType(wave: Int, field: [String: Double] = [:], where fits: (EnemyType) -> Bool = { _ in true },
                          using rng: inout SeededGenerator) -> EnemyType? {
        let unlocked = EnemyType.allCases.filter { $0.unlockWave <= wave && fits($0) }
        let weights = unlocked.map { $0.spawnWeight(wave: wave) * (enemyWeights[$0.rawValue] ?? 1) * (field[$0.rawValue] ?? 1) }
        return Weighted.pick(weights, using: &rng).map { unlocked[$0] }
    }

    /// Точка внутри препятствия — такие места для появления пропускаем
    var isBlocked: ((CGPoint) -> Bool)?

    /// Точка на случайной стороне за границей видимой области, не внутри препятствия
    private func spawnPoint(around rect: CGRect) -> CGPoint {
        var point = edgePoint(around: rect)
        for _ in 0..<10 where isBlocked?(point) == true {
            point = edgePoint(around: rect)
        }
        return point
    }

    private func edgePoint(around rect: CGRect) -> CGPoint {
        let margin: CGFloat = 120
        let expanded = rect.insetBy(dx: -margin, dy: -margin)
        switch Int.random(in: 0..<4) {
        case 0: return CGPoint(x: .random(in: expanded.minX...expanded.maxX), y: expanded.maxY)
        case 1: return CGPoint(x: .random(in: expanded.minX...expanded.maxX), y: expanded.minY)
        case 2: return CGPoint(x: expanded.minX, y: .random(in: expanded.minY...expanded.maxY))
        default: return CGPoint(x: expanded.maxX, y: .random(in: expanded.minY...expanded.maxY))
        }
    }
}
