import SpriteKit

// MARK: - DEV-панель (отладочная сборка)

#if DEBUG
extension GameScene {
    /// Открыть DEV-панель: из паузы (CLOSE — обратно в паузу) или кнопкой DEV в HUD (CLOSE — в игру)
    func presentDevPanel(fromPause: Bool, tab: DevPanelOverlay.Tab? = nil) {
        guard state == .playing || state == .overlay else { return }
        let panel = DevPanelOverlay(sceneSize: size, tab: tab ?? DevPanelOverlay.lastTab) { [weak self] tab in
            self?.devSections(tab) ?? []
        }
        panel.onResume = { [weak self] in self?.dismissOverlay() }
        panel.onClose = { [weak self] in
            if fromPause { self?.presentPause(returning: true) } else { self?.dismissOverlay() }
        }
        panel.onHUDButtonChanged = { [weak self] in self?.refreshDevHUDButton() }
        presentOverlay(panel)
    }

    /// Кнопка DEV под миникартой — если включена в панели (с телефона без аргументов) или `-demoTester`
    func refreshDevHUDButton() {
        // В полигоне кнопка есть всегда: без неё не вызвать никого на пустую карту
        guard (DevPanelOverlay.hudButton || Sandbox.isActive) && !Self.shotsMode else {
            devHUDButton?.removeFromParent()
            devHUDButton = nil
            return
        }
        guard devHUDButton == nil else { return }
        let button = GameButton(title: "DEV", size: CGSize(width: 75, height: 28), tint: DialogOverlay.gold, fontSize: 12)
        button.position = CGPoint(x: hud.minimap.position.x, y: hud.minimap.position.y - 37 - 22)
        button.zPosition = 5
        button.onTap = { [weak self] in self?.presentDevPanel(fromPause: false) }
        hud.addChild(button)
        devHUDButton = button
    }

    /// Содержимое вкладки DEV-панели (internal — тест раскладки)
    func devSections(_ tab: DevPanelOverlay.Tab) -> [DevPanelOverlay.Section] {
        typealias Action = DevPanelOverlay.Action
        typealias Section = DevPanelOverlay.Section
        let red = DialogOverlay.red
        let gold = DialogOverlay.gold
        let green = DialogOverlay.green
        func act(_ title: String, tint: SKColor? = nil, stay: Bool = false, _ run: @escaping (GameScene) -> Void) -> Action {
            Action(title, tint: tint, after: stay ? .stay : .resume) { [weak self] in
                guard let self, !self.isExiting else { return }
                run(self)
            }
        }
        // Подписи кнопок — не длиннее 13 знаков: иначе на узком экране шрифт ужимается мельче 9 pt
        func name(_ raw: String) -> String { Self.devLabel(raw) }

        switch tab {
        case .sandbox:
            return Self.sandboxSections(scene: self)

        case .skills:
            let loadout = ProgressionStore.data.skillLoadout
            // Навыки для всех и своего класса (чужие классовые герою не даются, как в оружейной)
            let usable = SkillDef.all.filter { $0.requiredClass == nil || $0.requiredClass == playerClass?.rawValue }
            return [
                Section("IN SLOTS \(loadout.count)/4 — TAP: ADD OR REMOVE (FULL — REPLACES THE LAST), 10 CHARGES",
                        usable.map { skill in
                    act(name(skill.id), tint: loadout.contains(skill.id) ? green : nil, stay: true) { $0.devToggleSkill(skill.id) }
                }),
                Section("OPTIONS", [
                    act("SKILLS READY", tint: gold) { $0.devSkillsReady() },
                    act("CLEAR SLOTS", tint: red, stay: true) { scene in
                        ProgressionStore.data.skillLoadout.removeAll()
                        scene.installAbilities()
                    },
                ]),
            ]

        case .bosses:
            let big = BossType.allCases.filter { !$0.isMini }.map { type in
                act(name(type.rawValue)) { $0.devSpawnBoss(type) }
            }
            let mini = BossType.allCases.filter(\.isMini).map { type in
                act(name(type.rawValue), tint: gold) { $0.devSpawnBoss(type) }
            }
            return [
                Section("SPAWN BOSS (NEXT TO HERO)", big),
                Section("SPAWN MINI-BOSS", mini),
                Section("ALIVE BOSSES", [
                    act("SKILL NOW", tint: gold) { $0.devBossSkillNow() },
                    act("HP TO 30%") { scene in
                        for boss in scene.bosses where !boss.isDead {
                            let target = Int(CGFloat(boss.maxHP) * 0.3)
                            if boss.hp > target { scene.devHit(boss, amount: boss.hp - target) }
                        }
                    },
                    act("KILL BOSSES", tint: red) { scene in
                        for boss in scene.bosses where !boss.type.isMini { scene.devHit(boss, amount: boss.hp) }
                    },
                    act("KILL MINIS", tint: red) { scene in
                        for boss in scene.bosses where boss.type.isMini { scene.devHit(boss, amount: boss.hp) }
                    },
                    act("KILL ALL", tint: red) { $0.devKillAll() },
                ]),
            ]

        case .enemies:
            let types = EnemyType.allCases.map { type in
                act(name(type.rawValue)) { $0.devSpawnEnemies(type) }
            }
            return [
                Section(devElite ? "SPAWN ×3 (ELITE)" : "SPAWN ×3", types),
                Section("OPTIONS", [
                    act(devElite ? "ELITE: ON" : "ELITE: OFF", tint: devElite ? gold : nil, stay: true) { $0.devElite.toggle() },
                    act("RANDOM ×8") { scene in
                        let pool = EnemyType.allCases.filter { $0.unlockWave <= max(scene.waves.wave, 30) }
                        for i in 0..<8 { scene.devSpawnEnemy(pool.randomElement() ?? EnemyType.allCases[0], index: i, of: 8) }
                    },
                    act(waves.debugHold ? "HOLD: ON" : "HOLD: OFF", tint: waves.debugHold ? gold : nil, stay: true) {
                        $0.waves.debugHold.toggle()
                    },
                    act("KILL ENEMIES", tint: red) { scene in
                        for enemy in scene.enemies { enemy.takeDamage(1_000_000) }
                    },
                    act("KILL ALL", tint: red) { $0.devKillAll() },
                ]),
                Section("STATUS ON ALL ENEMIES (6 S)", [StatusKind.burn, .poison, .slow, .frozen, .stun].map { kind in
                    act(kind.rawValue.uppercased()) { scene in
                        for enemy in scene.enemies { enemy.receiveStatus(kind, duration: 6) }
                    }
                }),
            ]

        case .wave:
            let wave = waves.wave
            let nextMini = GameRules.current.waves.nextMiniBossWave(after: wave)
            let nextBoss = GameRules.current.waves.nextBossWave(after: wave)
            var jumps: [Action] = [
                act("WAVE −10") { $0.devRestart(wave: max(1, wave - 10)) },
                act("WAVE −1") { $0.devRestart(wave: max(1, wave - 1)) },
                act("WAVE +1") { $0.devRestart(wave: wave + 1) },
                act("WAVE +10") { $0.devRestart(wave: wave + 10) },
                act("MINI: \(nextMini)", tint: gold) { $0.devRestart(wave: nextMini) },
                act("BOSS: \(nextBoss)", tint: gold) { $0.devRestart(wave: nextBoss) },
            ]
            jumps += [1, 30, 100].map { target in act("WAVE \(target)") { $0.devRestart(wave: target) } }
            return [
                Section("GO TO WAVE (NOW \(wave)\(daily != nil ? ", LEAVES MISSION" : ""))", jumps),
                Section("THIS WAVE", [
                    act("FINISH WAVE", tint: green) { scene in
                        scene.waves.debugHold = false
                        scene.waves.skipSpawning()
                        scene.devKillAll()
                    },
                    act(waves.debugHold ? "HOLD: ON" : "HOLD: OFF", tint: waves.debugHold ? gold : nil, stay: true) {
                        $0.waves.debugHold.toggle()
                    },
                ]),
                Section("CHOICE WINDOWS", [
                    act("BOOST CHOICE") { scene in scene.showPerkChoice { [weak scene] in scene?.dismissOverlay() } },
                    act("SYNERGY") { $0.devSynergy() },
                    act("EVOLVE WEAPON") { $0.devEvolve() },
                    act("BOSS VICTORY") { $0.devVictory() },
                    act("GAME OVER") { $0.devGameOver() },
                    act("SHARE CARD", stay: true) { $0.devShare() },
                ] + ClassSpecs.tiers.map { tier in act("SPEC \(tier)") { $0.devSpecChoice(tier: tier) } }),
            ]

        case .events:
            return [
                Section("NOW", [
                    act("GOLDEN ENEMY") { $0.spawnGoldenEnemy() },
                    act("AMBUSH") { $0.spawnAmbush() },
                    act("GUARDED CHEST") { $0.spawnGuardedChest() },
                    act("EVENT", stay: GameContent.current.events == nil) { $0.showRunEvent(evenIfOff: true) },
                ]),
            ] + devEncounterSection + devFieldSection

        case .loot:
            let rarities: [(String, ItemRarity)] = [("COMMON", .common), ("MAGIC", .magic), ("RARE", .rare),
                                                    ("LEGENDARY", .legendary), ("SET", .set)]
            var byRarity = rarities.map { title, rarity in
                act(title) { $0.devDropItems([ItemGenerator.random(allowed: [rarity])]) }
            }
            byRarity.append(act("BOSS LOOT", tint: gold) { scene in
                scene.devDropItems(ItemGenerator.bossDrops(playerClassRaw: scene.playerClass?.rawValue))
            })
            let bySlot = ItemType.allCases.map { type in
                act(type == .weaponMod ? "MOD" : type.rawValue.uppercased()) { scene in
                    guard let t = ItemTemplate.all.filter({ $0.type == type }).randomElement() else { return }
                    scene.devDropItems([ItemGenerator.make(from: t, modifier: .random(in: ItemGenerator.modifierRange))])
                }
            }
            return [
                Section("ITEM ON THE GROUND", byRarity),
                Section("ITEM BY SLOT (ANY RARITY)", bySlot + [act("ITEMS ×5") { scene in
                    scene.devDropItems((0..<5).map { _ in ItemGenerator.random() })
                }]),
                Section("COMPANION (THIS RUN)", Companions.all.isEmpty ? [] : [
                    act("NONE", tint: companion == nil ? green : nil) { $0.setCompanion(nil) },
                    act("LEVEL +1", stay: true) { scene in
                        scene.companion.map { $0.grow(to: min(Companions.maxLevel, $0.level + 1)) }
                    },
                ] + Companions.all.map { def in
                    act(name(def.id), tint: companion?.def.id == def.id ? green : nil) { $0.setCompanion(def, level: $0.companion?.level ?? 1) }
                }),
                Section("PICKUPS", [
                    act("BUFF CHEST") { $0.devDrop(.buffChest) },
                    act("MEDKIT") { $0.devDrop(.medkit) },
                    act("AMMO BOX") { $0.devDrop(.ammoBox) },
                    act("COINS ×10") { scene in for i in 0..<10 { scene.devDrop(.coin(10), index: i, of: 10) } },
                    act("+10000 SAVE", tint: gold) { scene in
                        ProgressionStore.data.coins += 10000
                        scene.floatText("+10000", at: scene.player.position, color: DialogOverlay.gold)
                    },
                ]),
            ]

        case .hero:
            let buffs: [(String, PlayerBuff)] = [("ADRENALINE", .adrenaline), ("DEFENCE", .defence), ("REGEN", .regeneration),
                                                 ("UNSTOPPABLE", .unstoppable), ("VAMPIRISM", .vampirism),
                                                 ("INF AMMO", .infiniteAmmo)]
            let current = weaponLoadout.indices.contains(weaponIndex) ? weaponLoadout[weaponIndex] : nil
            return [
                Section("HERO", [
                    act(godMode ? "GOD: ON" : "GOD: OFF", tint: godMode ? green : nil, stay: true) { scene in
                        scene.godMode.toggle()
                        Self.devGod = scene.godMode
                        if !scene.godMode { scene.player.invulnerableRemaining = 0 }
                    },
                    act("HEAL") { $0.player.heal($0.player.maxHP) },
                    act("HP 25%") { $0.player.debugSetHP($0.player.maxHP / 4) },
                    act("DIE", tint: red) { scene in
                        scene.godMode = false
                        Self.devGod = false
                        scene.player.invulnerableRemaining = 0
                        scene.player.takeDoTDamage(scene.player.hp)
                    },
                    act("RELOAD") { $0.player.weapon.instantReload() },
                    act("SKILLS READY") { $0.devSkillsReady() },
                ]),
                Section("RUN BOOSTS (\(run.perks.count)) · BUFFS 20 S", [
                    act("RANDOM BOOST") { scene in
                        var rng = SystemRandomNumberGenerator()
                        guard let perk = RunPerk.offer(taken: scene.run.perks, using: &rng).first else { return }
                        scene.gainPerk(perk, source: "dev")
                        scene.floatText(perk.title, at: scene.player.position, color: DialogOverlay.gold)
                    },
                    act("CLEAR BOOSTS", stay: true) { scene in
                        scene.run.perks.removeAll()
                        scene.run.curses.removeAll()
                        scene.run.announced.removeAll()
                        scene.runChanged(healing: false)
                    },
                ] + buffs.map { title, buff in
                    act(title) { $0.player.grant(buff, duration: PlayerBuff.chestDuration) }
                }),
                Section("WEAPON IN HAND (THIS RUN)", WeaponType.allCases.map { type in
                    act(name(type.rawValue), tint: type == current ? green : nil) { $0.devEquip(type) }
                }),
            ]

        case .build:
            let classTint: (PlayerClass?) -> SKColor? = { [weak self] c in self?.playerClass == c ? green : nil }
            var classes = PlayerClass.allCases.map { c in
                act(c.rawValue.uppercased(), tint: classTint(c)) { $0.devSetClass(c) }
            }
            classes.append(act("NO CLASS", tint: classTint(nil)) { $0.devSetClass(nil) })
            var sections = [Section("CLASS (RESTARTS THE WAVE)", classes)]
            guard let playerClass else { return sections }
            let path = ClassSpecs.path(playerClass)
            let firstTier = ClassSpecs.tiers[0]
            let tier30 = ClassSpecs.options(playerClass, tier: firstTier)
            func specAction(_ spec: ClassSpec) -> Action {
                act(spec.id.uppercased(), tint: path.contains(spec) ? green : nil, stay: true) { $0.devSetSpec(spec) }
            }
            let now = path.isEmpty ? "NONE" : path.map { $0.id.uppercased() }.joined(separator: " + ")
            sections.append(Section("WAVE \(firstTier) SPEC — FREE, NO WAVE NEEDED (NOW: \(now))", tier30.map(specAction) + [
                act("CLEAR SPECS", tint: red, stay: true) { scene in
                    let prefix = playerClass.rawValue + "_"
                    ProgressionStore.data.specChoices = ProgressionStore.data.specChoices.filter { !$0.key.hasPrefix(prefix) }
                    scene.devRefreshBuild()
                },
            ] + ClassSpecs.tiers.map { tier in act("CHOICE \(tier)") { $0.devSpecChoice(tier: tier) } }))
            sections.append(Section("NEXT TIER SPEC (ALSO PICKS ITS WAVE \(firstTier) BRANCH)",
                                    tier30.flatMap { ClassSpecs.children(of: $0) }.map(specAction)))
            sections.append(Section("CLASS SKILL LEVEL (TAP: +1, AFTER 5 — 0)",
                                    ClassSkillUpgrade.skills(for: playerClass).map { skill in
                let level = ClassSkillUpgrade.level(skill.id)
                let title = (skill.id.split(separator: "_").last.map(String.init) ?? skill.id).uppercased()
                return act("\(title) \(level)", tint: level > 0 ? gold : nil, stay: true) { scene in
                    ProgressionStore.data.skillLevels[skill.id] = (level + 1) % (ClassSkillUpgrade.maxLevel + 1)
                    scene.devRefreshBuild()
                }
            }))
            return sections

        case .mission:
            let today = DailyChallenge.today
            let rule = Self.devMissionRule ?? today.rule
            let weapon = Self.devMissionWeapon ?? today.weapon
            let start = daily?.startWave ?? waves.wave
            let goals: [(String, DailyChallenge.Goal)] = [
                ("SURVIVE 3", .survive(waves: 3)),
                ("KILL (TIMED)", .kill(count: DailyChallenge.killTarget(wave: start, rule: rule, seconds: DailyChallenge.killSeconds),
                                       seconds: DailyChallenge.killSeconds)),
                ("ELITES 5", .elites(count: 5)),
                ("BOSS", .boss(Self.devMissionBoss)),
            ]
            var launches = goals.map { title, goal in
                act(title, tint: green) { scene in
                    scene.devStartMission(DailyChallenge(day: today.day, weapon: weapon, rule: rule, startWave: start, goal: goal))
                }
            }
            launches.append(act("TODAY'S", tint: green) { $0.devStartMission(today) })
            if let weekly = WeeklyRun.current {
                launches.append(act("WEEKLY RUN", tint: green) { $0.devStart(GameScene(size: $0.size, weekly: weekly)) })
            }
            let bosses = BossType.allCases.filter { !$0.isMini }
            let weapons = DailyChallenge.weapons
            return [
                Section("START MISSION AT WAVE \(start) (NO REWARD, NO STREAK)", launches),
                Section("MISSION SETUP (TAP TO CHANGE): RULE · WEAPON · BOSS", [
                    act(name(rule.rawValue), stay: true) { _ in
                        let all = DailyChallenge.Rule.allCases
                        Self.devMissionRule = all[((all.firstIndex(of: rule) ?? 0) + 1) % all.count]
                    },
                    act(name(weapon.rawValue), stay: true) { _ in
                        Self.devMissionWeapon = weapons[((weapons.firstIndex(of: weapon) ?? 0) + 1) % weapons.count]
                    },
                    act(name(Self.devMissionBoss.rawValue), stay: true) { _ in
                        Self.devMissionBoss = bosses[((bosses.firstIndex(of: Self.devMissionBoss) ?? 0) + 1) % bosses.count]
                    },
                ]),
                Section(daily == nil ? "IN MISSION (NOT IN ONE NOW)" : "IN MISSION", [
                    act("COMPLETE", tint: green) { scene in
                        guard let daily = scene.daily else { return }
                        scene.advanceDaily(by: daily.goal.target)
                    },
                    act("TIME OUT", tint: red) { scene in
                        guard scene.daily != nil else { return }
                        if scene.daily?.goal.timeLimit != nil { scene.dailyTimeLeft = 0 }
                        scene.dailyTimedOut()
                    },
                ]),
                Section("RUN GOAL · WEEKLY TASKS", [
                    act("GOAL DONE", tint: green) { scene in
                        guard let goal = scene.run.goal else { return }
                        scene.advanceGoal(by: goal.target)
                    },
                    act("NEW GOAL", stay: true) { scene in
                        var rng = SystemRandomNumberGenerator()
                        scene.run.goal = RunGoal.make(startWave: scene.waves.wave, using: &rng)
                        scene.run.goalProgress = 0
                        scene.run.goalDone = false
                        scene.refreshGoalHUD()
                    },
                    act("WEEKLY READY", tint: gold) { scene in
                        let week = WeeklyTasks.weekKey(Date())
                        var data = ProgressionStore.data
                        data.weekly = WeeklyTasks.normalized(data.weekly, week: week)
                        for task in WeeklyTasks.tasks(week: week) {
                            data.weekly.progress[task.id] = max(data.weekly.progress[task.id] ?? 0, task.goal)
                        }
                        ProgressionStore.data = data
                        scene.hud.showBanner("WEEKLY TASKS READY — CLAIM IN TASKS", color: DialogOverlay.gold, duration: 2)
                    },
                ]),
            ]

        case .world:
            // Предметы биомов пакета: сначала «живые» (кадры, anim, дымок), потом остальные — до 17 кнопок
            var seen = Set<String>(), living: [String] = [], still: [String] = []
            for item in Biome.all.flatMap({ $0.obstacles + $0.props }) where !item.lootCrate && seen.insert(item.name).inserted {
                // Есть ли покадровая «жизнь» — по meta.json, не загружая кадров
                if item.anim != nil || item.vapor != nil
                    || AssetStore.data(subdirectory: "obstacles_anim/\(item.name)", "meta", ext: "json") != nil {
                    living.append(item.name)
                } else {
                    still.append(item.name)
                }
            }
            let obstacles = (living + still).prefix(17).map { obstacle in
                act(name(obstacle)) { scene in
                    scene.props.debugPlaceObstacle(obstacle, near: scene.player.position, worldNode: scene.worldNode)
                }
            }
            return [
                Section("OBSTACLE NEXT TO HERO", obstacles),
                Section("OTHER", [
                    act("CRATES") { scene in
                        scene.props.debugPlaceCrates(around: scene.player.position, worldNode: scene.worldNode)
                    },
                    act("TURRET") { scene in
                        let turret = TurretEffect(durationMult: scene.player.stats.minionDurationMult)
                        turret.position = CGPoint(x: scene.player.position.x + 50, y: scene.player.position.y + 30)
                        scene.worldNode.addChild(turret)
                        scene.worldEffects.append(turret)
                    },
                    act("MINE") { scene in
                        let mine = MineEffect()
                        mine.position = CGPoint(x: scene.player.position.x + 80, y: scene.player.position.y - 20)
                        scene.worldNode.addChild(mine)
                        scene.worldEffects.append(mine)
                    },
                ]),
            ]
        }
    }

    /// Проверка кнопок без пальца: `-demoDev "bosses:BRUTE@1,bosses:SKILL NOW@3"` — нажать кнопку вкладки по
    /// подписи (без числа в конце — «MINE 0» находится по «MINE») через столько секунд после старта сцены;
    /// после каждого нажатия в лог строка `DEVACT` с состоянием забега (`log@5` — только строка).
    /// `-demoDev2` — то же во второй сцене
    func runDevScriptIfRequested() {
        Self.devSceneCount += 1
        let args = ProcessInfo.processInfo.arguments
        let key = Self.devSceneCount == 1 ? "-demoDev" : "-demoDev\(Self.devSceneCount)"
        guard let i = args.firstIndex(of: key), i + 1 < args.count else { return }
        for step in args[i + 1].split(separator: ",") {
            let parts = step.split(separator: "@")
            let delay = parts.count > 1 ? Double(parts[1]) ?? 1 : 1
            let target = parts[0].split(separator: ":", maxSplits: 1).map(String.init)
            if target == ["log"] {
                run(.sequence([.wait(forDuration: delay), .run { [weak self] in self?.devLogState("log") }]))
                continue
            }
            guard target.count == 2, let tab = DevPanelOverlay.Tab(rawValue: target[0]) else { continue }
            run(.sequence([.wait(forDuration: delay), .run { [weak self] in
                guard let self, !self.isExiting else { return }
                let actions = self.devSections(tab).flatMap(\.actions)
                func bare(_ t: String) -> String { t.replacingOccurrences(of: #" \d+$"#, with: "", options: .regularExpression) }
                guard let action = actions.first(where: { $0.title == target[1] || bare($0.title) == target[1] }) else {
                    print("DEVACT \(tab.rawValue):\(target[1]) MISSING")
                    return
                }
                if action.after == .resume { self.dismissOverlay() }
                action.run()
                self.run(.sequence([.wait(forDuration: 0.3), .run { [weak self] in self?.devLogState("\(tab.rawValue):\(target[1])") }]))
            }]))
        }
    }

    fileprivate func devLogState(_ step: String) {
        let bosses = self.bosses.map {
            "\($0.type.rawValue)(\($0.hp)/\($0.maxHP)\($0.isEmerging ? ",up" : "") st=\($0.mechanicState) " +
                String(format: "sp=%.1f su=%.1f", $0.specialTimer, $0.summonTimer) + "\($0.isPhased ? " phased" : ""))"
        }
        let elites = enemies.filter(\.isElite).count
        let types = Dictionary(grouping: enemies, by: { $0.type.rawValue }).map { "\($0.key)×\($0.value.count)" }.sorted()
        let statuses = enemies.prefix(1).map { z in z.statuses.active.keys.map(\.rawValue).sorted() }
        print("DEVACT \(step) wave=\(waves.wave) phase=\(waves.phase) hold=\(waves.debugHold) enemies=\(enemies.count) elite=\(elites) " +
              "sandbox=\(Sandbox.isActive) map=\(biome.name) repeat=\(waves.repeatWave) holdNext=\(waves.holdNextWave) " +
              "types=\(types) status=\(statuses) bosses=\(bosses) hp=\(player.hp)/\(player.maxHP) god=\(godMode) " +
              "drops=\(drops.count) perks=\(run.perks.map(\.rawValue)) state=\(state) overlay=\(overlay.map { String(describing: type(of: $0)) } ?? "-") " +
              "daily=\(daily.map { "\($0.goal)" } ?? "-") devMission=\(devSandbox) progress=\(dailyProgress) " +
              "class=\(playerClass?.rawValue ?? "-") specs=\(ClassSpecs.path(playerClass).map(\.id)) " +
              "levels=\(ProgressionStore.data.skillLevels) weapon=\(player.weapon.type.rawValue) " +
              "loadout=\(ProgressionStore.data.skillLoadout) slots=\(abilitySlots.map { "\($0.skillId):\($0.isReady)" }) " +
              "buffs=\(PlayerBuff.allCases.filter { player.has($0) }.map(\.rawValue)) goal=\(run.goal.map { "\($0.kind)" } ?? "-")/\(run.goalDone) " +
              "coins=\(ProgressionStore.data.coins) maxWave=\(ProgressionStore.data.maxWaveReached)")
    }

    // MARK: Действия

    /// Босс рядом с героем (в кадре); при выходе из земли — встаёт на этом месте
    private func devSpawnBoss(_ type: BossType) {
        spawnBoss(type)
        bosses.last?.position = eventSpot(radiusX: 230, radiusY: 150, angle: .pi / 6)
    }

    /// Урон боссу мимо фазы призрака; встающего из земли — как только встанет (иначе удар пропал бы)
    private func devHit(_ boss: BossEntity, amount: Int) {
        guard !boss.isDead, amount > 0 else { return }
        if boss.isEmerging {
            boss.run(.sequence([.wait(forDuration: 0.25), .run { [weak self, weak boss] in
                guard let self, let boss else { return }
                self.devHit(boss, amount: min(amount, boss.hp))
            }]))
            return
        }
        boss.takeDamage(amount)
    }

    private func devKillAll() {
        for enemy in enemies { enemy.takeDamage(1_000_000) }
        for boss in bosses { devHit(boss, amount: boss.hp) }
    }

    /// Навык сейчас у всех живых боссов (`BossEntity.debugSkillNow`) — видны кадры замаха и применения
    private func devBossSkillNow() {
        for boss in bosses where !boss.isDead {
            boss.debugSkillNow()
            floatText("SKILL", at: CGPoint(x: boss.position.x, y: boss.position.y + boss.type.stats.height * 0.6),
                      color: DialogOverlay.gold)
        }
    }

    /// Зомби вида кольцом вокруг героя (крыс — стайкой), с переключателем элиты
    private func devSpawnEnemies(_ type: EnemyType) {
        let count = type.isSummonOnly ? 6 : 3
        for i in 0..<count { devSpawnEnemy(type, index: i, of: count) }
    }

    private func devSpawnEnemy(_ type: EnemyType, index: Int, of count: Int) {
        let enemy = EnemyEntity(type: type, wave: waves.wave, target: player, isElite: devElite)
        enemy.position = eventSpot(radiusX: 330, radiusY: 220, angle: CGFloat(index) / CGFloat(count) * 2 * .pi + .pi / 7)
        register(enemy)
    }

    private func devDrop(_ kind: DropEntity.Kind, index: Int = 0, of count: Int = 1) {
        let angle = CGFloat(index) / CGFloat(max(1, count)) * 2 * .pi
        let radius: CGFloat = count > 1 ? 70 : 0
        addDrop(DropEntity(kind: kind, position: CGPoint(x: player.position.x + 80 + cos(angle) * radius,
                                                         y: player.position.y + sin(angle) * radius)))
    }

    /// Вещи на землю полукругом справа от героя, дальше магнита — видно их на земле и метки лута; подойти,
    /// подобрать, проверить рюкзак и сравнение
    private func devDropItems(_ items: [GameItem]) {
        for (i, item) in items.enumerated() {
            let angle = (CGFloat(i) - CGFloat(items.count - 1) / 2) * 0.4
            addDrop(DropEntity(kind: .item(item), position: CGPoint(x: player.position.x + cos(angle) * 210,
                                                                    y: player.position.y + sin(angle) * 210)))
        }
    }

    /// Ствол в руке до конца забега (лоадаут в сохранении не меняется)
    private func devEquip(_ type: WeaponType) {
        if weaponLoadout.indices.contains(weaponIndex) { weaponLoadout[weaponIndex] = type } else { weaponLoadout = [type]; weaponIndex = 0 }
        player.weapon.equip(type)
        hud.installWeaponSlots(weaponLoadout)
        hud.setCurrentWeaponSlot(weaponIndex)
        hud.showToast(iconCategory: .weapons, iconName: type.iconName, text: type.title)
    }

    /// Та же сцена заново с волны `wave`: усиления и цель забега остаются
    private func devRestart(wave: Int) {
        guard !isExiting, let view else { return }
        isExiting = true
        flushMeta()
        keepSandboxHold()
        let scene = GameScene(size: view.bounds.size, startWave: wave, run: isOwnRun ? run : RunState())
        scene.scaleMode = .resizeFill
        view.presentScene(scene, transition: .fade(withDuration: 0.3))
    }

    /// Класс в сохранение (с его навыками в лоадауте, по 10 штук) и волна заново: герой другой.
    /// nil — без класса: выбор класса снова откроется после босса
    private func devSetClass(_ playerClass: PlayerClass?) {
        var data = ProgressionStore.data
        data.selectedClass = playerClass?.rawValue
        data.classSelected = playerClass != nil
        // Чужие классовые навыки из лоадаута убираем — у этого класса (или героя без класса) их нет
        let foreign = Set(SkillDef.all.filter { $0.requiredClass != nil && $0.requiredClass != playerClass?.rawValue }.map(\.id))
        data.skillLoadout.removeAll { foreign.contains($0) }
        if let playerClass {
            let own = ClassSkillUpgrade.skills(for: playerClass).map(\.id)
            for id in own where !data.skillLoadout.contains(id) {
                if data.skillLoadout.count >= 4 { data.skillLoadout.removeLast() }
                data.skillLoadout.insert(id, at: 0)
            }
            for id in own { data.activeSkillCounts[id] = max(data.activeSkillCounts[id] ?? 0, 10) }
        }
        ProgressionStore.data = data
        devRestart(wave: waves.wave)
    }

    /// Специализация без волны и монет; у 100-й заодно её ветка 30-й
    private func devSetSpec(_ spec: ClassSpec) {
        if let parent = spec.parent.flatMap(ClassSpecs.named) {
            ProgressionStore.data.specChoices[ClassSpecs.storageKey(for: parent)] = parent.id
        }
        ProgressionStore.data.specChoices[ClassSpecs.storageKey(for: spec)] = spec.id
        devRefreshBuild()
    }

    /// После смены специализации или уровня навыка: статы, здоровье, откаты навыков (сокращение отката)
    private func devRefreshBuild() {
        let hpBefore = player.maxHP
        recomputeStats()
        if player.maxHP > hpBefore { player.heal(player.maxHP - hpBefore) }
        installAbilities()
    }

    /// Окно развилки как после босса, но для любой: выбор — без волны и монет
    private func devSpecChoice(tier: Int) {
        guard let playerClass else {
            floatText("NO CLASS", at: player.position, color: DialogOverlay.red)
            return
        }
        let options = ClassSpecs.options(playerClass, tier: tier)
        guard !options.isEmpty else {
            floatText("PICK THE PREVIOUS SPEC FIRST", at: player.position, color: DialogOverlay.red)
            return
        }
        let choice = SpecChoiceOverlay(sceneSize: size, options: options, tier: tier)
        choice.onSelect = { [weak self] spec in
            self?.devSetSpec(spec)
            self?.dismissOverlay()
        }
        presentOverlay(choice)
    }

    /// Откаты навыков и рывка — сразу, зарядов не меньше пяти
    private func devSkillsReady() {
        for slot in abilitySlots {
            slot.update(deltaTime: .greatestFiniteMagnitude)
            if ProgressionStore.skillCount(slot.skillId) < 5 {
                ProgressionStore.data.activeSkillCounts[slot.skillId] = 5
            }
        }
        dashCooldownRemaining = 0
        refreshSkillCounts()
    }

    /// Навык в слоты или из слотов (не больше четырёх: при полных — вместо последнего), зарядов не меньше 10.
    /// Как в оружейной — в сохранение (в полигоне — до выхода из него)
    private func devToggleSkill(_ id: String) {
        var data = ProgressionStore.data
        if let index = data.skillLoadout.firstIndex(of: id) {
            data.skillLoadout.remove(at: index)
        } else {
            if data.skillLoadout.count >= 4 { data.skillLoadout.removeLast() }
            data.skillLoadout.append(id)
            data.activeSkillCounts[id] = max(data.activeSkillCounts[id] ?? 0, 10)
        }
        ProgressionStore.data = data
        installAbilities()
    }

    // MARK: Полигон

    /// Сцена в полигоне: волна стоит, если враги выключены; что после волны; кнопка DEV и метка в HUD.
    /// Задание дня из панели внутри полигона идёт по своим правилам
    func applySandboxOnStart() {
        guard Sandbox.isActive else { return }
        if daily == nil {
            waves.debugHold = !Sandbox.enemies
            applySandboxAfterWave()
        }
        showSandboxLabel()
    }

    /// Новая сцена полигона — с теми же «враги выкл/вкл», что сейчас (пауза волны могла смениться во вкладке
    /// WAVE или после волны в режиме STOP)
    func keepSandboxHold() {
        guard Sandbox.isActive, daily == nil else { return }
        Sandbox.enemies = !waves.debugHold
    }

    private func applySandboxAfterWave() {
        waves.repeatWave = Sandbox.afterWave != .next
        waves.holdNextWave = Sandbox.afterWave == .stop
    }

    /// «SANDBOX / NOT SAVED» под кнопкой DEV: монеты и окна результата в полигоне выглядят настоящими
    private func showSandboxLabel() {
        guard sandboxLabel == nil, let hud else { return }
        let label = SKLabelNode(fontNamed: Skin.boldFont)
        label.text = "SANDBOX\nNOT SAVED"
        label.numberOfLines = 2
        label.fontSize = 10
        label.fontColor = DialogOverlay.gold
        label.horizontalAlignmentMode = .center
        label.verticalAlignmentMode = .top
        label.position = CGPoint(x: hud.minimap.position.x, y: hud.minimap.position.y - 37 - 22 - 18)
        label.zPosition = 5
        hud.addChild(label)
        sandboxLabel = label
    }

    /// Полигон прямо в этом забеге: несохранённое — в сохранение, снимок, дальше ничего не пишется
    private func devEnterSandbox() {
        guard !Sandbox.isActive else { return }
        flushMeta()
        Sandbox.enter()
        if daily == nil { applySandboxAfterWave() }
        refreshDevHUDButton()
        showSandboxLabel()
    }

    /// Волна с начала на месте: враги прежней уходят без добычи и счёта, боссы остаются (KILL BOSSES)
    private func devLoadWave(_ number: Int) {
        devClearEnemies()
        waves.debugStart(wave: number)
    }

    private func devClearEnemies() {
        for enemy in enemies { enemy.despawn() }
        enemies.removeAll()
    }

    /// Вкладка SANDBOX. В забеге (`scene`) нажатие сразу меняет его на месте (первое включает полигон);
    /// в меню (`scene == nil`) — настройки, затем START (`start`)
    static func sandboxSections(scene: GameScene?, start: (() -> Void)? = nil) -> [DevPanelOverlay.Section] {
        typealias Action = DevPanelOverlay.Action
        typealias Section = DevPanelOverlay.Section
        let red = DialogOverlay.red
        let gold = DialogOverlay.gold
        let green = DialogOverlay.green
        // В задании дня волны и карта — его; сначала выйти из него в полигон на этой волне
        if let scene, scene.daily != nil {
            return [Section("IN A DAILY MISSION — THE SANDBOX STARTS AS A NORMAL WAVE \(scene.waves.wave)", [
                Action("SANDBOX HERE", tint: green) { [weak scene] in
                    guard let scene, !scene.isExiting else { return }
                    scene.flushMeta()
                    Sandbox.enter()
                    Sandbox.enemies = false
                    scene.devRestart(wave: scene.waves.wave)
                },
            ])]
        }
        // Настройки показывают саму сцену: её волну и стоит ли волна
        if let scene {
            Sandbox.wave = scene.waves.wave
            Sandbox.enemies = !scene.waves.debugHold
        }
        /// Нажатие: в забеге — включить полигон (если ещё нет), затем изменить сцену; в меню — только настройка
        func act(_ title: String, tint: SKColor? = nil, _ change: @escaping (GameScene?) -> Void) -> Action {
            Action(title, tint: tint, after: .stay) { [weak scene] in
                if let scene {
                    guard !scene.isExiting else { return }
                    scene.devEnterSandbox()
                }
                change(scene)
            }
        }
        func step(_ delta: Int) -> Action {
            act(delta > 0 ? "WAVE +\(delta)" : "WAVE −\(-delta)") { scene in
                Sandbox.wave = max(1, Sandbox.wave + delta)
                scene?.devLoadWave(Sandbox.wave)
            }
        }

        let status: Section
        if scene != nil {
            status = Sandbox.isActive
                ? Section("SANDBOX ON — NOTHING IS SAVED; EXIT RETURNS THE SAVE AS IT WAS", [
                    Action("EXIT SANDBOX", tint: red) { [weak scene] in scene?.endRun(to: .menu) },
                ])
                : Section("SANDBOX OFF — THIS RUN IS SAVED. ANY BUTTON BELOW TURNS IT ON", [
                    act("START SANDBOX", tint: green) { _ in },
                ])
        } else {
            status = Section("SANDBOX — A ROUND THAT CHANGES NOTHING IN THE SAVE", [
                Action("START", tint: green) { start?() },
            ])
        }

        let wave = Sandbox.wave
        let kind = GameRules.current.waves.isBossWave(wave) ? " · BOSS" : GameRules.current.waves.isMiniBossWave(wave) ? " · MINI-BOSS" : ""
        let controls = Section("WAVE \(wave)\(kind) · ENEMIES · AFTER THE WAVE", [
            step(-10), step(-1), step(1), step(10),
            act(Sandbox.enemies ? "ENEMIES: ON" : "ENEMIES: OFF", tint: Sandbox.enemies ? red : green) { scene in
                Sandbox.enemies.toggle()
                guard let scene else { return }
                scene.waves.debugHold = !Sandbox.enemies
                if !Sandbox.enemies { scene.devClearEnemies() }
            },
            act(Sandbox.afterWave.title, tint: Sandbox.afterWave == .stop ? nil : gold) { scene in
                let all = Sandbox.AfterWave.allCases
                Sandbox.afterWave = all[((all.firstIndex(of: Sandbox.afterWave) ?? 0) + 1) % all.count]
                scene?.applySandboxAfterWave()
            },
        ])

        let shown = scene?.biome.name ?? Sandbox.mapName ?? Biome.forWave(wave).name
        var maps = [act("BY WAVE", tint: Sandbox.mapName == nil ? green : nil) { scene in
            Sandbox.mapName = nil
            guard let scene else { return }
            scene.switchBiome(to: Biome.forWave(scene.waves.wave))
        }]
        maps += Sandbox.maps.map { map in
            act(Sandbox.title(map), tint: Sandbox.mapName == map ? green : nil) { scene in
                Sandbox.mapName = map
                guard let scene, let biome = Sandbox.map else { return }
                scene.switchBiome(to: biome)
            }
        }
        let mapSection = Section("MAP — NOW \(Sandbox.title(shown))\(Sandbox.mapName == nil ? " (BY WAVE)" : "")", maps)
        return [status, controls, mapSection]
    }

    /// Задание дня из панели: своя цель, правило, ствол; награда не начисляется (`devSandbox`)
    private func devStartMission(_ challenge: DailyChallenge) {
        devStart(GameScene(size: size, startWave: challenge.startWave, daily: challenge))
    }

    /// Особый забег прямо из боя: ни результата, ни наград
    private func devStart(_ scene: GameScene) {
        guard !isExiting, let view else { return }
        isExiting = true
        flushMeta()
        scene.size = view.bounds.size
        scene.devSandbox = true
        scene.scaleMode = .resizeFill
        view.presentScene(scene, transition: .fade(withDuration: 0.3))
    }
}
#endif
