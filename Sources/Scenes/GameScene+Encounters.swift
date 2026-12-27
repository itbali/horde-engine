import SpriteKit

/// Встреча, которая сейчас на карте (`encounters.json`)
final class Encounter {
    enum Stage {
        /// За преградой: пока не разбили, о ней не сказано
        case hidden
        /// Ждёт героя
        case waiting
        case running
    }

    let def: EncounterDef
    var stage: Stage
    /// Сколько ещё ждёт или сколько осталось задаче
    var timeLeft: TimeInterval
    /// Точка, повозка, сундук или гость; у гнёзд — нет
    var node: EncounterNode?
    var nests: [EncounterNode] = []
    /// Сколько гнёзд было
    var total = 0
    var cover: EncounterNode?
    /// Кого выпустила встреча: налётчики, враги гнёзд, испытание
    var foes: [EnemyEntity] = []
    var spawnTimer: TimeInterval = 0
    /// Повозка: общий курс, нынешний поворот, сколько проехала
    var course: CGFloat = 0
    var heading: CGFloat = 0
    var travelled: CGFloat = 0
    /// Сколько герой простоял в круге. Закрыл окно гостя — сначала выйти из круга, иначе оно открылось бы снова
    var dwell: TimeInterval = 0
    var armed = true
    /// Когда освежить подпись хода в мини-карту
    var signTimer: TimeInterval = 0

    init(def: EncounterDef, stage: Stage) {
        self.def = def
        self.stage = stage
        timeLeft = def.wait ?? EncounterDef.defaultWait
    }

    /// Идущая задача держит волну открытой. Срок есть у каждой, поэтому навсегда волна не зависнет (у мини-карты срока нет,
    /// но и волна, пока герой в ней, не идёт)
    var holdsWave: Bool { stage == .running && def.kind.isTask }
    /// О чём можно сказать игроку
    var isKnown: Bool { stage != .hidden }
}

/// Задачи посреди волны, гости и тайники: когда появляются, как идут и чем кончаются
extension GameScene {
    /// Радиусы, точек мира: где начинается защита и проводы, сколько героя видно повозке, круг у сундука и гостя
    static let taskRadius: CGFloat = 150
    static let escortRadius: CGFloat = 200
    static let ringRadius: CGFloat = 95
    /// От героя до края преграды, чтобы он взялся её разбирать
    static let digReach: CGFloat = 50
    /// Сколько стоять в круге, с
    static let dwellTime: TimeInterval = 0.7

    /// Где встреч нет: задание дня, полигон, замеры и прогон баланса, показ отдельных экранов
    private var hasEncounters: Bool {
        guard daily == nil else { return false }
        #if DEBUG
        if Sandbox.isActive || Bench.bot != nil || Self.benchSeconds != nil || BalanceSweep.isRunning { return false }
        let args = ProcessInfo.processInfo.arguments
        if ["-demoZoo", "-demoNavTest", "-demoStand", "-demoScreen", "-demoBoss", "-demoEvent"].contains(where: args.contains) { return false }
        #endif
        return true
    }

    /// Встреча волны, если выпала. true — выпала (событие движка тогда не нужно). Не на волнах боссов: там свой бой
    func maybeStartEncounter(_ wave: Int) -> Bool {
        // Прошлая ещё ждёт на той же карте — вторую не ставим; к боссу она уходит
        if let old = encounter {
            guard waves.isBossWave || waves.isMiniBossWave || old.holdsWave == false && !isOnMap(old) else { return true }
            removeEncounter()
        }
        var def: EncounterDef?
        #if DEBUG
        // `-demoEncounter <id>` — эта встреча на первой волне сцены, справа от героя
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-demoEncounter"), i + 1 < args.count, wave == startWave {
            def = GameContent.current.encounters?.kinds.first { $0.id == args[i + 1] }
        }
        // `-demoDungeon <id>` — сразу внутрь мини-карты
        if let i = args.firstIndex(of: "-demoDungeon"), i + 1 < args.count, wave == startWave,
           let portal = GameContent.current.encounters?.kinds.first(where: { $0.dungeon == args[i + 1] }) {
            worldNode.run(.sequence([.wait(forDuration: 1), .run { [weak self] in
                guard let self, self.state == .playing else { return }
                self.devEnter(portal)
            }]))
            return true
        }
        #endif
        if def == nil {
            guard hasEncounters, !waves.isBossWave, !waves.isMiniBossWave, run.encounterWave != wave else { return false }
            def = Encounters.pick(wave: wave, map: biome.name, seed: run.seed, file: GameContent.current.encounters)
        }
        guard let def else { return false }
        // Чуть погодя: сначала номер волны и название карты
        worldNode.run(.sequence([.wait(forDuration: 2.5), .run { [weak self] in
            guard let self, self.state == .playing, self.encounter == nil, self.waves.wave == wave else { return }
            self.startEncounter(def)
        }]))
        return true
    }

    /// Встреча остаётся на своей карте: сменилась карта — предметов в новой нет
    private func isOnMap(_ e: Encounter) -> Bool { (e.node ?? e.cover ?? e.nests.first)?.userData?["map"] as? String == biome.name }

    // MARK: Начало

    func startEncounter(_ def: EncounterDef) {
        guard dungeon == nil else { return }
        removeEncounter()
        let e = Encounter(def: def, stage: def.hidden == nil ? .waiting : .hidden)
        encounter = e
        if let hidden = def.hidden {
            guard let spot = encounterSpot(clear: 70) else { encounter = nil; return }
            let cover = EncounterNode(sprite: hidden.sprite, height: hidden.height ?? EncounterDef.defaultHeight, maxHP: hidden.hp)
            cover.onBroken = { [weak self, weak e, weak cover] in
                guard let self, let e, let cover, e.stage == .hidden else { return }
                e.cover = nil
                e.stage = .waiting
                e.timeLeft = def.wait ?? EncounterDef.defaultWait
                // Герой уже стоит вплотную: дать увидеть сундук, прежде чем пойдёт отсчёт круга
                e.dwell = -1.5
                SFXManager.shared.play(.explosion, volume: 0.3)
                self.placeEncounter(e, at: cover.position)
                self.announceEncounter(e)
            }
            glint(cover)
            put(cover, at: spot)
            e.cover = cover
            if let hint = hidden.hint { hud.showToast(texture: nil, text: L(hint), seconds: 3) }
            return
        }
        if def.kind == .nests {
            guard placeNests(e) else { encounter = nil; return }
        } else {
            guard let spot = encounterSpot(clear: 80) else { encounter = nil; return }
            placeEncounter(e, at: spot)
        }
        announceEncounter(e)
    }

    /// Свободная точка в стороне от героя: видно, но надо дойти. nil — кругом стены: встречи не будет, чем она встала
    /// бы прямо на героя
    private func encounterSpot(angle: CGFloat = .random(in: 0..<(2 * .pi)), clear: CGFloat) -> CGPoint? {
        var angle = angle
        #if DEBUG
        // Для снимков и показа — всегда справа
        if ProcessInfo.processInfo.arguments.contains("-demoEncounter"), encounter?.def.kind != .nests { angle = 0 }
        #endif
        let view = cameraVisibleRect(), hero = player.position
        let rx = max(260, view.width * 0.28), ry = max(220, view.height * 0.36)
        for scale in [CGFloat(1), 1.3, 0.8, 1.6] {
            for step in 0..<16 {
                let a = angle + CGFloat(step) * .pi / 8
                let point = CGPoint(x: hero.x + cos(a) * rx * scale, y: hero.y + sin(a) * ry * scale)
                if !props.isBlocked(point, radius: clear) { return point }
            }
        }
        return nil
    }

    private func put(_ node: EncounterNode, at point: CGPoint) {
        node.position = point
        node.userData = ["map": biome.name]
        worldNode.addChild(node)
    }

    /// Прочность растёт вместе с тем, кто её снимает: точку и повозку бьют враги, гнездо — герой
    private func toughness(_ def: EncounterDef) -> Int {
        guard let hp = def.hp else { return 0 }
        let growth = def.kind == .nests ? Difficulty.hpMod(wave: waves.wave) : Difficulty.damageMod(wave: waves.wave)
        return max(1, Int((CGFloat(hp) * growth).rounded()))
    }

    private func placeEncounter(_ e: Encounter, at point: CGPoint) {
        let def = e.def
        let standsIn = def.kind.needsDwell
        // Повозка сквозная: иначе толкала бы героя и врагов
        let node = EncounterNode(sprite: def.sprite, height: def.height ?? EncounterDef.defaultHeight, maxHP: toughness(def),
                                 solid: def.kind != .escort, ring: standsIn ? Self.ringRadius : Self.taskRadius)
        put(node, at: point)
        e.node = node
        guard def.kind == .escort else { return }
        // Курс — откуда пришёл герой и дальше: первые метры точно видно
        e.course = atan2(point.y - player.position.y, point.x - player.position.x)
        e.heading = e.course
    }

    /// false — ни одному гнезду не нашлось места
    private func placeNests(_ e: Encounter) -> Bool {
        let count = e.def.count ?? 1
        let from = CGFloat.random(in: 0..<(2 * .pi))
        for k in 0..<count {
            guard let spot = encounterSpot(angle: from + CGFloat(k) / CGFloat(count) * 2 * .pi, clear: 60) else { continue }
            let nest = EncounterNode(sprite: e.def.sprite, height: e.def.height ?? EncounterDef.defaultHeight, maxHP: toughness(e.def))
            nest.onDamaged = { [weak self] amount, isCrit, point in self?.damageNumbers.show(amount, isCrit: isCrit, at: point) }
            nest.onBroken = { [weak self, weak e, weak nest] in
                e?.nests.removeAll { $0 === nest }
                SFXManager.shared.play(.explosion, volume: 0.35)
                self?.hitStop(0.05, minor: true)
            }
            put(nest, at: spot)
            e.nests.append(nest)
        }
        guard !e.nests.isEmpty else { return false }
        e.total = e.nests.count
        // Гнёзда не ждут: враги лезут сразу
        begin(e)
        return true
    }

    /// Блик на преграде: присмотрелся — заметил
    private func glint(_ node: SKNode) {
        let spark = SKSpriteNode(texture: MenuAmbience.dotTexture)
        spark.color = DialogOverlay.gold
        spark.colorBlendFactor = 1
        spark.blendMode = .add
        spark.size = CGSize(width: 26, height: 26)
        spark.alpha = 0
        spark.zPosition = 3
        spark.run(.repeatForever(.sequence([.wait(forDuration: 1.6), .fadeAlpha(to: 0.9, duration: 0.2), .fadeOut(withDuration: 0.5)])))
        node.addChild(spark)
    }

    private func announceEncounter(_ e: Encounter) {
        hud.showBanner(L(e.def.title), color: DialogOverlay.gold, duration: 2)
        hud.showToast(texture: UIIcon.texture(e.def.icon), text: L(e.def.details), seconds: 3.5)
    }

    // MARK: Кадр

    func updateEncounter(_ dt: TimeInterval) {
        guard let e = encounter else { return }
        e.timeLeft -= dt
        e.foes.removeAll { $0.isDead || $0.parent == nil }
        switch e.stage {
        case .hidden:
            dig(e, dt)
        case .waiting:
            wait(e, dt)
        case .running:
            advance(e, dt)
        }
    }

    /// Преграду тайника берут выстрелы и взрывы, а вплотную герой разбирает её сам: автоприцел на стену не наводится
    private func dig(_ e: Encounter, _ dt: TimeInterval) {
        guard let cover = e.cover else { return }
        guard cover.distance(to: player.position) <= Self.digReach else {
            if e.timeLeft <= 0 { removeEncounter() }
            return
        }
        e.dwell += dt
        guard e.dwell >= 0.3 else { return }
        e.dwell = 0
        SFXManager.shared.play(.explosion, volume: 0.12)
        cover.receiveDamage(max(1, Int((CGFloat(cover.maxHP) / 7).rounded(.up))), isCrit: false)
    }

    private func wait(_ e: Encounter, _ dt: TimeInterval) {
        guard let node = e.node else { return }
        e.signTimer -= dt
        if e.def.kind == .portal, e.signTimer <= 0 {
            e.signTimer = 0.25
            node.setSign(entranceLines(e.def.dungeon).enumerated().map { .init(text: $1, color: $0 == 0 ? DialogOverlay.gold : Skin.ink(1)) }, width: signWidth)
        }
        settleSign(node)
        let inside = hypot(player.position.x - node.position.x, player.position.y - node.position.y) <= node.ringRadius
        guard inside else {
            e.dwell = 0
            e.armed = true
            node.setRing(progress: 0)
            if e.timeLeft <= 0 { removeEncounter() }
            return
        }
        // Герой уже тут — встреча не уйдёт у него из-под носа
        guard e.def.kind.needsDwell else { begin(e); return }
        guard e.armed else { return }
        e.dwell += dt
        let need = e.def.kind == .portal ? Self.portalDwell : Self.dwellTime
        node.setRing(progress: CGFloat(e.dwell / need))
        guard e.dwell >= need else { return }
        e.dwell = 0
        node.setRing(progress: 0)
        if e.def.kind == .merchant { visit(e) } else { begin(e) }
    }

    /// Гость: окно с вариантами. Сделка одна — потом он уходит; отказ — ждёт дальше
    private func visit(_ e: Encounter) {
        guard let event = e.def.event else { return }
        e.armed = false
        // Отметка — до выдачи: запись забега, сделанная вместе с итогом, второй сделки не даст
        openEvent(event, onDeal: { [weak self] in
            guard let self else { return }
            self.run.encounterWave = self.waves.wave
        }, then: { [weak self, weak e] dealt in
            guard let self, let e, dealt, self.encounter === e else { return }
            self.removeEncounter()
        })
    }

    private func begin(_ e: Encounter) {
        e.stage = .running
        e.timeLeft = e.def.seconds ?? EncounterDef.defaultWait
        e.spawnTimer = 0
        e.node?.removeRing()
        if e.def.kind == .defend || e.def.kind == .escort { Siege.objective = e.node }
        if e.def.kind == .trial { releaseTrial(e) }
        SFXManager.shared.play(.levelup, volume: 0.5)
        run.encounterWave = waves.wave
        if tracksTelemetry { Telemetry.encounter(e.def.id, result: "started", wave: waves.wave) }
        // Запись — до спуска: вышли из игры внизу — забег продолжится наверху, с начала этой волны
        saveRun()
        if let id = e.def.dungeon { enterDungeon(id) }
    }

    private func advance(_ e: Encounter, _ dt: TimeInterval) {
        switch e.def.kind {
        case .defend:
            guard let node = e.node, !node.isBroken else { finishEncounter(e, won: false); return }
            if e.timeLeft <= 0 { finishEncounter(e, won: true); return }
            raid(e, dt)
        case .escort:
            guard let node = e.node, !node.isBroken, e.timeLeft > 0 else { finishEncounter(e, won: false); return }
            roll(e, node, dt)
            if e.travelled >= e.def.distance ?? 0 { finishEncounter(e, won: true); return }
            raid(e, dt)
        case .nests:
            if e.nests.isEmpty { finishEncounter(e, won: true); return }
            if e.timeLeft <= 0 { finishEncounter(e, won: false); return }
            hatch(e, dt)
        case .trial:
            if e.foes.isEmpty { finishEncounter(e, won: true) } else if e.timeLeft <= 0 { finishEncounter(e, won: false) }
        case .portal:
            // Мини-карты не вышло — ход просто закрывается
            if dungeon == nil { removeEncounter() } else { updateDungeon(dt) }
        case .merchant:
            break
        }
    }

    /// Повозка едет, пока герой рядом, и сама объезжает препятствия
    private func roll(_ e: Encounter, _ node: EncounterNode, _ dt: TimeInterval) {
        guard hypot(player.position.x - node.position.x, player.position.y - node.position.y) <= Self.escortRadius else { return }
        let here = node.position
        e.heading = Encounters.turn(course: e.course, heading: e.heading) { angle in
            [40, 80].contains { ahead in
                self.props.isBlocked(CGPoint(x: here.x + cos(angle) * ahead, y: here.y + sin(angle) * ahead), radius: 42)
            }
        }
        let step = (e.def.speed ?? 60) * CGFloat(dt)
        node.position = CGPoint(x: here.x + cos(e.heading) * step, y: here.y + sin(e.heading) * step)
        e.travelled += step
        node.sprite.xScale = cos(e.heading) < -0.1 ? -abs(node.sprite.xScale) : abs(node.sprite.xScale)
    }

    // MARK: Враги встречи

    /// Враг не из счёта волны; призванный — монет мало, вещей нет: иначе с задачи можно было бы кормиться
    private func release(_ enemy: EnemyEntity?, for e: Encounter, at point: CGPoint, minion: Bool = true) {
        guard let enemy else { return }
        enemy.isExtra = true
        enemy.isMinion = minion
        enemy.position = point
        enemy.wantsEmerge = true
        register(enemy)
        e.foes.append(enemy)
    }

    /// Налётчики идут к точке или повозке. Только виды без особых приёмов: плевальщику и крикуну точка не нужна
    private func raid(_ e: Encounter, _ dt: TimeInterval) {
        guard let raiders = e.def.raiders, let node = e.node else { return }
        e.spawnTimer -= dt
        guard e.spawnTimer <= 0, e.foes.count < raiders.cap, enemies.count < waves.maxAlive else { return }
        e.spawnTimer = raiders.every
        let enemy = waves.extraEnemy(target: player) { $0.def.special == nil && $0.def.keepDistance == nil }
        release(enemy, for: e, at: eventSpot(radiusX: 380, radiusY: 260))
        guard let chase = enemy?.component(ofType: ChaseComponent.self) else { return }
        chase.target = node
        chase.usesNav = false
    }

    private func hatch(_ e: Encounter, _ dt: TimeInterval) {
        guard let raiders = e.def.raiders else { return }
        e.spawnTimer -= dt
        guard e.spawnTimer <= 0 else { return }
        e.spawnTimer = raiders.every
        for nest in e.nests where e.foes.count < raiders.cap && enemies.count < waves.maxAlive {
            let angle = CGFloat.random(in: 0..<(2 * .pi))
            let spot = CGPoint(x: nest.position.x + cos(angle) * 55, y: nest.position.y + sin(angle) * 55)
            release(waves.extraEnemy(target: player), for: e, at: props.isBlocked(spot, radius: 30) ? nest.position : spot)
        }
    }

    private func releaseTrial(_ e: Encounter) {
        guard let count = e.def.count else { return }
        for i in 0..<count {
            let spot = eventSpot(radiusX: 300, radiusY: 220, angle: CGFloat(i) / CGFloat(count) * 2 * .pi)
            release(waves.extraEnemy(target: player, elite: i < e.def.elites ?? 0), for: e, at: spot, minion: false)
        }
    }

    // MARK: Конец

    private func finishEncounter(_ e: Encounter, won: Bool) {
        guard encounter === e else { return }
        #if DEBUG
        Bench.encounter = won ? "won" : "lost"
        #endif
        if tracksTelemetry { Telemetry.encounter(e.def.id, result: won ? "won" : "lost", wave: waves.wave) }
        hud.showBanner(won ? L("TASK COMPLETE!") : L("TASK FAILED"), color: won ? DialogOverlay.green : DialogOverlay.red, duration: 2)
        if won {
            var rng = run.dice("reward", wave: waves.wave)
            for line in grant(e.def.reward, source: "encounter", using: &rng) {
                hud.showToast(texture: line.icon, text: line.text, seconds: 2.6)
            }
            SFXManager.shared.play(.levelup)
            Haptics.success()
        } else {
            Haptics.medium()
        }
        removeEncounter()
        saveRun()
    }

    /// Убрать встречу с карты; её враги остаются и идут к герою
    func removeEncounter() {
        guard let e = encounter else { return }
        encounter = nil
        if Siege.objective === e.node { Siege.objective = nil }
        for foe in e.foes {
            guard let chase = foe.component(ofType: ChaseComponent.self), chase.target !== player else { continue }
            chase.target = player
            chase.usesNav = true
        }
        ([e.node, e.cover].compactMap { $0 } + e.nests).forEach { $0.leave() }
    }

    // MARK: Что видно

    /// Стрелки к встрече за краем экрана: «!» — задача, «?» — гость
    var encounterMarkers: [(position: CGPoint, color: SKColor, mark: ColorMark)] {
        if let dungeon { return dungeon.exits.map { ($0.node.position, $0.deeper ? DialogOverlay.red : DialogOverlay.green, .danger) } }
        guard let e = encounter, e.isKnown else { return [] }
        let look: (SKColor, ColorMark) = e.def.kind.isTask ? (SKColor(red: 1, green: 0.55, blue: 0.2, alpha: 1), .danger) : (DialogOverlay.gold, .chest)
        return ([e.node].compactMap { $0 } + e.nests).map { ($0.position, look.0, look.1) }
    }

    /// Строка под счётчиком волны: что за задача, сколько осталось и как дела
    var taskLine: (text: String, icon: String, urgent: Bool)? {
        guard let e = encounter, e.stage == .running else { return nil }
        if let dungeon {
            // Который этаж — на плашке выше; здесь — за что бой. Награда выдана — просто где герой
            let reward = dungeon.isCleared ? nil : dungeon.reward.map { L("Floor reward: %@", $0) }
            return (reward ?? L(e.def.title), e.def.icon, false)
        }
        var parts = [L(e.def.title), DailyChallenge.Goal.clock(max(0, e.timeLeft))]
        var urgent = e.def.kind != .defend && e.timeLeft < 8
        switch e.def.kind {
        case .defend, .escort:
            if e.def.kind == .escort { parts.append("\(Int(min(1, e.travelled / max(1, e.def.distance ?? 1)) * 100))%") }
            urgent = urgent || (e.node?.fraction ?? 1) < 0.35
        case .nests:
            parts.append("\(e.total - e.nests.count)/\(e.total)")
        case .trial:
            parts.append("\((e.def.count ?? 0) - min(e.def.count ?? 0, e.foes.count))/\(e.def.count ?? 0)")
        case .merchant, .portal:
            break
        }
        return (parts.joined(separator: "  "), e.def.icon, urgent)
    }

    /// Строка вкладки «Герой и баффы»: не успел прочитать задание — оно здесь
    var encounterNotes: [RunNote] {
        guard let e = encounter, e.isKnown else { return [] }
        var details = [L(e.def.details)] + (e.stage == .waiting ? entranceLines(e.def.dungeon) : [])
        if let dungeon, !dungeon.isCleared, let reward = dungeon.reward { details = [L("Floor reward: %@", reward)] }
        return [RunNote(texture: UIIcon.texture(e.def.icon), title: L(e.def.title), details: details.joined(separator: " · "),
                        badge: dungeon.map { $0.def.floorTitle($0.floor) } ?? DailyChallenge.Goal.clock(max(0, e.timeLeft)), now: true)]
    }
}

#if DEBUG
extension GameScene {
    /// DEV-панель, вкладка EVENTS: любая встреча сразу
    var devEncounterSection: [DevPanelOverlay.Section] {
        guard let kinds = GameContent.current.encounters?.kinds else { return [] }
        var sections: [DevPanelOverlay.Section] = [.init("ENCOUNTERS", kinds.map { def in
            .init(Self.devLabel(def.id)) { [weak self] in self?.startEncounter(def) }
        })]
        // Сразу внутрь, без хода; изнутри — сразу наверх или на этаж ниже
        if let d = dungeon {
            sections.append(.init("MINI-MAP", [.init("LEAVE") { [weak self] in self?.leaveDungeon() }]
                + (d.def.plan(d.floor + 1) == nil ? [] : [.init("NEXT FLOOR") { [weak self] in self?.descend(to: d.floor + 1) }])))
        } else {
            let portals = kinds.filter { $0.dungeon != nil }
            if !portals.isEmpty {
                sections.append(.init("MINI-MAPS", portals.map { def in
                    .init(Self.devLabel(def.dungeon ?? "")) { [weak self] in self?.devEnter(def) }
                }))
            }
        }
        return sections
    }

    /// Войти в мини-карту сразу, минуя ход и преграду
    func devEnter(_ portal: EncounterDef) {
        startEncounter(portal)
        guard let e = encounter else { return }
        e.cover?.removeFromParent()
        e.cover = nil
        begin(e)
    }
}
#endif
