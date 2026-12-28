import SpriteKit

#if DEBUG
/// Отладочные прогоны: стенды, замеры, демо-ввод (`-demo…`)
extension GameScene {
    /// `-demoNavTest` — проверка обхода и рывка: П-образная стена перед героем, открытая от него;
    /// враги и большой босс идут с той стороны прямо в «карман», через 2 с герой делает рывок в стену
    func startNavTest() {
        godMode = true
        waves.skipSpawning()
        player.weapon.fireProjectile = { _, _, _ in }
        let o = player.position
        // `-demoNavTest gap` — щель уже тела босса, обход — вокруг; `closed` — кругом только щели
        let args = ProcessInfo.processInfo.arguments
        let closed = args.contains("closed"), gap = closed || args.contains("gap")
        let pocket = [CGRect(x: 90, y: -170, width: 30, height: 340), CGRect(x: 90, y: 140, width: 240, height: 30),
                      CGRect(x: 90, y: -170, width: 240, height: 30)]
        let long: CGFloat = closed ? 1500 : 260
        let slit = [CGRect(x: 260, y: 45, width: 60, height: long), CGRect(x: 260, y: -45 - long, width: 60, height: long)]
        for rect in gap ? slit : pocket {
            let wall = SKSpriteNode(color: SKColor(white: 0.35, alpha: 1), size: rect.size)
            wall.position = CGPoint(x: o.x + rect.midX, y: o.y + rect.midY)
            wall.zPosition = GameConfig.Z.obstacles
            let body = SKPhysicsBody(rectangleOf: rect.size)
            body.isDynamic = false
            body.categoryBitMask = GameConfig.Physics.obstacle
            wall.physicsBody = body
            worldNode.addChild(wall)
        }
        props.debugBumpVersion()
        for i in 0..<6 {
            let enemy = EnemyEntity(type: EnemyType.allCases[0], wave: 1, target: player)
            enemy.position = CGPoint(x: o.x + 520, y: o.y - 100 + CGFloat(i) * 40)
            register(enemy)
        }
        spawnBoss(BossType.rotation[0])
        bosses.last?.position = CGPoint(x: o.x + 640, y: o.y)
        worldNode.run(.sequence([.wait(forDuration: 2), .run { [weak self] in self?.dash() }]))
    }

    /// `-demoZoo walker,runner,swarm` — проверка анимаций врагов: волны не идут, герой не
    /// стреляет (бессмертен), вокруг кольцо врагов этих видов; первые четыре — под статусами.
    /// `-demoZoo all` — все виды пакета; с `-demoStatuses burn,poison` (`none` — без статусов) — рядами, см. `lineUp`
    func startZooIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-demoZoo"), index + 1 < args.count else { return }
        let names = args[index + 1] == "all" ? EnemyType.allCases.map(\.rawValue) : args[index + 1].split(separator: ",").map(String.init)
        // `elite_<тип>` — элитный враг (аура под ногами)
        let types = names.compactMap { EnemyType(rawValue: $0.hasPrefix("elite_") ? String($0.dropFirst(6)) : $0) }
        let elites = Set(names.filter { $0.hasPrefix("elite_") }.compactMap { EnemyType(rawValue: String($0.dropFirst(6))) })
        // `boss_<тип>` — босс рядом с героем (обычный спавн ставит его за край экрана)
        let bossTypes = names.compactMap { $0.hasPrefix("boss_") ? BossType(rawValue: String($0.dropFirst(5))) : nil }
        guard !types.isEmpty || !bossTypes.isEmpty else { return }
        godMode = true
        waves.skipSpawning()
        // `-demoAura` — ауры обоих баффов героя; `-demoLoot` — четыре вещи на земле вокруг героя
        if args.contains("-demoAura") { player.adrenalineRemaining = 999; player.shoutRemaining = 999 }
        if args.contains("-demoLoot") {
            for i in 0..<4 {
                let angle = CGFloat(i) * .pi / 2 + .pi / 4
                addDrop(DropEntity(kind: .item(ItemGenerator.random()),
                                   position: CGPoint(x: player.position.x + cos(angle) * 140, y: player.position.y + sin(angle) * 140)))
            }
        }
        // `-demoZooShoot` — герой стреляет (проверка снарядов и попаданий), иначе враги живут
        if !args.contains("-demoZooShoot") { player.weapon.fireProjectile = { _, _, _ in } }
        // `-demoAutoSkills` — навыки лоадаута применяются по очереди каждые 2 с (проверка эффектов)
        if args.contains("-demoAutoSkills") {
            var next = 0
            worldNode.run(.repeatForever(.sequence([.wait(forDuration: 2), .run { [weak self] in
                guard let self, !self.hud.abilityButtons.isEmpty else { return }
                let slot = self.hud.abilityButtons[next % self.hud.abilityButtons.count].slot
                next += 1
                self.activate(slot)
            }])))
        }
        // `-demoBossDeath` — боссы из списка по очереди: появился рядом, через 1,5 с погиб, следующий
        if args.contains("-demoBossDeath"), !bossTypes.isEmpty {
            var steps: [SKAction] = []
            for bossType in bossTypes {
                steps.append(.run { [weak self] in
                    guard let self else { return }
                    self.spawnBoss(bossType)
                    self.bosses.last?.position = CGPoint(x: self.player.position.x + 150, y: self.player.position.y + 20)
                    self.bosses.last?.chase.speed = 0
                })
                // Выход (встаёт из останков) + полторы секунды постоять
                steps.append(.wait(forDuration: EnemyEmerge.boss(bossType).duration + 1.5))
                steps.append(.run { [weak self] in
                    guard let boss = self?.bosses.last else { return }
                    boss.takeDamage(boss.hp)
                })
                steps.append(.wait(forDuration: BossDeathScript.script(for: bossType).duration
                                   + BossDeathScript.script(for: bossType).hold + 1.2))
            }
            worldNode.run(.repeatForever(.sequence(steps)))
            return
        }
        for (i, bossType) in bossTypes.enumerated() {
            spawnBoss(bossType)
            bosses.last?.position = CGPoint(x: player.position.x + CGFloat(i * 2 - bossTypes.count + 1) * 260,
                                            y: player.position.y + 280)
        }
        if Self.demoStatuses != nil { return lineUp(names) }
        let count = types.count * 2
        for i in 0..<count {
            let angle = CGFloat(i) / CGFloat(count) * .pi * 2
            let enemy = EnemyEntity(type: types[i % types.count], wave: 1, target: player,
                                      isElite: elites.contains(types[i % types.count]))
            enemy.position = CGPoint(x: player.position.x + cos(angle) * 380, y: player.position.y + sin(angle) * 300)
            register(enemy)
            // Первые четыре — под статусами: огонь, лёд, яд, заморозка (анимированные наборы
            // статусов и статичная заморозка); статусы держатся 6 с, потом обычный вид
            let demoStatuses: [StatusKind] = [.burn, .slow, .poison, .frozen]
            if i < demoStatuses.count { enemy.statuses.apply(demoStatuses[i], duration: 6) }
        }
    }

    /// `-demoStatuses burn,poison`: с `-demoZoo` — на всех в рядах, в обычном забеге — на каждом, кто вышел
    static let demoStatuses: [StatusKind]? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-demoStatuses"), i + 1 < args.count else { return nil }
        return args[i + 1].split(separator: ",").compactMap { StatusKind(rawValue: String($0)) }
    }()

    /// Статусы на весь забег и без урона от них — орда живёт
    func applyDemoStatuses(to enemy: EnemyEntity) {
        guard let statuses = Self.demoStatuses, !statuses.isEmpty else { return }
        enemy.statuses.dotMultiplier = 0
        for kind in statuses { enemy.receiveStatus(kind, duration: 3600) }
    }

    /// Виды рядами по одному, стоят и не нападают, статусы держатся всё время, урона от них нет; героя и кнопок не видно.
    /// Левая половина смотрит вправо, правая — влево. Имя можно повторить: `wolf,wolf,wolf` — толпа для замера
    private func lineUp(_ names: [String]) {
        for node in [player, hud, joystick] as [SKNode] { node.isHidden = true }
        player.weapon.targetProvider = { [] }
        player.weapon.fallbackTargetProvider = { [] }
        let area = cameraVisibleRect().insetBy(dx: 60, dy: 40)
        let known = names.compactMap { name in
            EnemyType(rawValue: name.replacingOccurrences(of: "elite_", with: "")).map { (type: $0, isElite: name.hasPrefix("elite_")) }
        }
        let columns = max(1, Int((CGFloat(known.count) * area.width / area.height).squareRoot().rounded(.up)))
        let rows = (known.count + columns - 1) / columns
        for (i, one) in known.enumerated() {
            let enemy = EnemyEntity(type: one.type, wave: 1, target: player, isElite: one.isElite)
            enemy.position = CGPoint(x: area.minX + area.width * (CGFloat(i % columns) + 0.5) / CGFloat(columns),
                                     y: area.maxY - area.height * (CGFloat(i / columns) + 0.5) / CGFloat(rows))
            enemy.isPosing = true
            enemy.component(ofType: ChaseComponent.self)?.speed = 0
            register(enemy)
        }
    }

    var benchSources: String {
        player.benchTakenBySource.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ",")
    }
    var benchTaken: Int { player.benchTakenBySource.values.reduce(0, +) }

    static let benchSeconds: TimeInterval? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-demoBench"), i + 1 < args.count else { return nil }
        return TimeInterval(args[i + 1])
    }()

    /// Строка замера — в консоль и в `Documents/bench.log` (вывод `print` из симулятора не всегда виден)
    static func benchLog(_ line: String) {
        print(line)
        guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = dir.appendingPathComponent("bench.log")
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
    static var demoScreen: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-demoScreen"), index + 1 < args.count else { return nil }
        return args[index + 1]
    }

    /// Демо-прогон (`-demoRun`): цикл 5 с — бег вправо, стойка, бег влево, стойка;
    /// `-demoStraight` — бег вправо без остановки (покадровая проверка бега со стрельбой); `-demoStraight up` — вверх (`down`, `left`)
    func demoInput() -> CGVector? {
        if let pilot = Bench.pilot { return pilot.steer(self) }
        guard ProcessInfo.processInfo.arguments.contains("-demoRun"), joystick.trackedTouch == nil else { return nil }
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-demoStraight") {
            switch i + 1 < args.count ? args[i + 1] : "" {
            case "up": return CGVector(dx: 0, dy: 1)
            case "down": return CGVector(dx: 0, dy: -1)
            case "left": return CGVector(dx: -1, dy: 0)
            default: return CGVector(dx: 1, dy: 0)
            }
        }
        // `-demoCircle` — бег по большому кругу (~0,6 рад/с): грубое подобие живого игрока, который уводит орду
        // за собой (замер ведьмы на поздних волнах, 2.1)
        if ProcessInfo.processInfo.arguments.contains("-demoCircle") {
            let angle = CGFloat(elapsed) * 0.6
            return CGVector(dx: cos(angle), dy: sin(angle))
        }
        // `-demoHunt` — герой бежит к боссу и рубит его, пока достаёт (замер боссов, которые держатся поодаль)
        if ProcessInfo.processInfo.arguments.contains("-demoHunt") {
            guard let boss = bosses.first else { return .zero }
            let dx = boss.position.x - player.position.x, dy = boss.position.y - player.position.y
            let gap = hypot(dx, dy)
            return gap < player.weapon.type.stats.range ? .zero : CGVector(dx: dx / gap, dy: dy / gap)
        }
        // `-demoStand` — герой стоит (проверка декора и эффектов рядом с ним)
        if ProcessInfo.processInfo.arguments.contains("-demoBossDeath")
            || ProcessInfo.processInfo.arguments.contains("-demoStand") { return .zero }
        let t = elapsed.truncatingRemainder(dividingBy: 5)
        switch t {
        case ..<1.6: return CGVector(dx: 1, dy: 0)
        case 2.5..<4.1: return CGVector(dx: -1, dy: 0)
        default: return .zero
        }
    }
}
#endif
