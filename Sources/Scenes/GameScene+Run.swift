import SpriteKit

/// Боевое состояние усилений забега: собранные сочетания, их реакции, взрывы убитых
struct RunCombat {
    var synergies: [SynergyDef] = []
    /// Сколько ждать до следующей реакции сочетания (id → секунды)
    var cooldowns: [String: TimeInterval] = [:]
    var scanTimer: TimeInterval = 0
    /// Взрывы убитых ждут следующего кадра: иначе цепочка смертей росла бы внутри одного удара
    var blasts: [CGPoint] = []
    /// Не больше стольких взрывов за кадр и в очереди — толпа, лопнувшая разом, не роняет частоту кадров
    static let blastsPerFrame = 4
    static let maxBlasts = 24
    static let scanEvery: TimeInterval = 0.1
}

// MARK: - Усиления, сочетания, эволюции

extension GameScene {
    /// Состав усилений, сочетаний или проклятий изменился: статы, откаты навыков; `healing` — прибавка здоровья сразу
    func runChanged(healing: Bool) {
        let hpBefore = player.maxHP
        recomputeStats()
        if healing, player.maxHP > hpBefore { player.heal(player.maxHP - hpBefore) }
        for slot in abilitySlots {
            slot.cooldown = Self.abilityCooldown(slot.type, skillId: slot.skillId, reduction: player.stats.cooldownReduction)
        }
    }

    /// Боевая часть усилений — вместе со статами (`recomputeStats`)
    func refreshRunCombat() {
        let level = playerClass.map { ClassMastery.level(kills: hero.classKills[$0.rawValue] ?? 0) } ?? 0
        let mastery = (playerClass?.def.perks ?? []).filter { level >= $0.level }.map(\.effect)
        player.extras = CombatExtras(base: mastery, run: run.effects + player.field.hero, caps: GameRules.current.perkCaps)
        runCombat.synergies = SynergyDef.active(run.perks)
    }

    func gainPerk(_ perk: RunPerk, source: String) {
        run.perks.append(perk)
        if tracksTelemetry { Telemetry.perkTaken(perk.rawValue, rarity: perk.rarity.rawValue, source: source, wave: waves.wave) }
        runChanged(healing: true)
        #if DEBUG
        if Bench.bot != nil { Self.benchLog("BENCHPICK t=\(Int(Bench.time)) wave=\(waves.wave) perk=\(perk.rawValue) source=\(source)") }
        #endif
    }

    /// Оружие лоадаута становится своей эволюцией до конца забега (`RunState` переживает «Продолжить»)
    func evolve(_ offer: WeaponEvolution.Offer) {
        guard let index = weaponLoadout.firstIndex(of: offer.from) else { return }
        run.evolved[offer.from.rawValue] = offer.to.rawValue
        weaponLoadout[index] = offer.to
        if index == weaponIndex { player.weapon.equip(offer.to) }
        hud.installWeaponSlots(weaponLoadout)
        hud.setCurrentWeaponSlot(weaponIndex)
        hud.showBanner(L("EVOLUTION: %@", offer.to.title), color: DialogOverlay.gold, duration: 2.5)
        SFXManager.shared.play(.levelup)
        if tracksTelemetry { Telemetry.weaponEvolved(from: offer.from.rawValue, to: offer.to.rawValue, wave: waves.wave) }
        if tracksTelemetry, isOwnRun { GameCenter.shared?.evolved(to: offer.to.rawValue); checkAchievements() }
        #if DEBUG
        if Bench.bot != nil { Self.benchLog("BENCHPICK t=\(Int(Bench.time)) wave=\(waves.wave) evolution=\(offer.to.rawValue)") }
        #endif
    }

    /// Карточки следующего выбора — заранее: они в записи забега, и выход из игры их не перемешивает
    func preparePerks(source: String) {
        #if DEBUG
        if Bench.bot != nil { return }
        #endif
        // У усилений за пропущенные волны свой ряд на каждый выбор: продолженный забег не покажет карточки первого окна ещё раз
        let stream = source == Self.catchUpSource ? "perks.catchUp.\(run.catchUp?.taken ?? 0)" : "perks"
        var rng = run.dice(stream, wave: waves.wave)
        let offer = RunPerk.roll(taken: run.perks, loadout: weaponLoadout, tools: run.tools, using: &rng)
        run.pending = PendingOffer(perks: offer.map(\.rawValue), source: source)
        // Отложенное показано — дальше как все; в этом же окне можно отложить снова
        run.tools.held = nil
    }

    /// Окно «1 из 3»; третьей карточкой — готовая эволюция оружия. Выбирать не из чего — сразу `next`
    func showPerkChoice(source: String = "wave", then next: @escaping () -> Void) {
        let evolution = daily == nil ? WeaponEvolution.ready(weaponLoadout, taken: run.perks, wave: waves.wave) : nil
        #if DEBUG
        if var bot = Bench.bot {
            let offer = RunPerk.offer(taken: run.perks, loadout: weaponLoadout, using: &bot.rng)
            let pick = bot.pick(offer, evolution: evolution, taken: run.perks)
            Bench.bot = bot
            switch pick {
            case .perk(let perk): gainPerk(perk, source: source)
            case .evolution(let evolution): evolve(evolution)
            case nil: break
            }
            next()
            return
        }
        #endif
        if run.pending?.source != source { preparePerks(source: source) }
        let offer = (run.pending?.perks ?? []).compactMap(RunPerk.init(rawValue:))
        guard !offer.isEmpty || evolution != nil else { run.pending = nil; next(); return }
        let choice = PerkChoiceOverlay(sceneSize: size, perks: offer, taken: run.perks, loadout: weaponLoadout, evolution: evolution, tools: perkToolItems,
                                       held: run.tools.held, coins: purse,
                                       step: source == Self.catchUpSource ? run.catchUp.map { ($0.taken + 1, $0.total) } : nil)
        let finish: () -> Void = { [weak self, weak choice] in
            self?.run.pending = nil
            choice?.removeFromParent()
            next()
            self?.saveRun()
        }
        choice.onSelect = { [weak self] perk in
            if self?.run.tools.held == perk.rawValue { self?.run.tools.held = nil }
            self?.gainPerk(perk, source: source)
            finish()
        }
        choice.onEvolve = { [weak self] evolution in
            self?.evolve(evolution)
            finish()
        }
        choice.onTool = { [weak self] tool, perk in
            guard let self, self.usePerkTool(tool, on: perk) else { return }
            self.saveRun()
            self.showPerkChoice(source: source, then: next)
        }
        presentOverlay(choice)
    }

    // MARK: Усиления за пропущенные волны (`rules.json` → `perkChoice.catchUp`)

    static let catchUpSource = "catch_up"

    /// Сколько выборов положено этому забегу; nil — нисколько. Только для нового обычного забега (не день и не неделя): в продолжении и в новой
    /// сцене того же забега усиления уже есть, а «Волна заново» после гибели их теряет — это новый забег
    func catchUpForNewRun() -> CatchUp? {
        guard isOwnRun, let count = catchUpRule?.count(startWave: startWave), count > 0 else { return nil }
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if Sandbox.isActive || ["-demoZoo", "-demoNavTest", "-demoStand", "-demoScreen", "-demoBoss"].contains(where: args.contains) { return nil }
        #endif
        return CatchUp(total: count)
    }

    /// Окна выбора подряд; волна стоит. Сделанный выбор и карточки следующего пишутся вместе: закрыть игру — ни повтора, ни потери
    func showCatchUp() {
        showPerkChoice(source: Self.catchUpSource) { [weak self] in
            guard let self, var progress = self.run.catchUp else { return }
            progress.taken += 1
            self.run.catchUp = progress.taken < progress.total ? progress : nil
            guard self.run.catchUp == nil else { self.showCatchUp(); return }
            self.dismissOverlay()
            // Под окнами этого было не увидеть
            self.announceMap()
            self.announceField()
        }
    }

    /// Название карты в начале забега (если пакет его задал)
    func announceMap() {
        guard state == .playing, let title = biome.title else { return }
        hud.showBanner(L(title), color: DialogOverlay.gold, duration: 2)
    }

    // MARK: Перевыбор усилений (`rules.json` → `perkTools`)

    /// Кнопки окна выбора: сколько осталось и сколько стоит следующий раз
    private var perkToolItems: [PerkChoiceOverlay.Tool] {
        guard let rules = GameRules.current.perkTools else { return [] }
        return PerkTool.allCases.compactMap { tool in
            guard rules.rule(tool) != nil else { return nil }
            let left = rules.left(tool, state: run.tools), cost = rules.cost(tool, wave: waves.wave, state: run.tools)
            return .init(tool: tool, left: left, cost: cost, enabled: left > 0 && purse >= cost)
        }
    }

    /// Воспользоваться инструментом: списать монеты и поправить карточки. `perk` — какую убрать или отложить
    func usePerkTool(_ tool: PerkTool, on perk: RunPerk?) -> Bool {
        guard let rules = GameRules.current.perkTools, rules.left(tool, state: run.tools) > 0, var pending = run.pending else { return false }
        let cost = rules.cost(tool, wave: waves.wave, state: run.tools)
        guard purse >= cost else { return false }
        let shown = pending.perks.compactMap(RunPerk.init(rawValue:))
        var rng = run.dice("perks.\(tool.rawValue)", wave: waves.wave)
        var tools = run.tools
        switch tool {
        case .reroll:
            // Отложенное остаётся на месте, остальные карточки — другие
            pending.perks = RunPerk.roll(taken: run.perks, loadout: weaponLoadout, tools: tools, avoiding: shown, using: &rng).map(\.rawValue)
        case .ban:
            guard let perk, let index = pending.perks.firstIndex(of: perk.rawValue) else { return false }
            tools.banned.append(perk.rawValue)
            if tools.held == perk.rawValue { tools.held = nil }
            pending.perks.remove(at: index)
            // На её место — новая; нет другой — карточек меньше
            var free = tools
            free.held = nil
            let next = RunPerk.roll(taken: run.perks, loadout: weaponLoadout, tools: free, avoiding: shown, count: shown.count, using: &rng)
            if let fresh = next.first(where: { !pending.perks.contains($0.rawValue) }) { pending.perks.insert(fresh.rawValue, at: index) }
        case .hold:
            guard let perk, tools.held != perk.rawValue, pending.perks.contains(perk.rawValue) else { return false }
            tools.held = perk.rawValue
        }
        tools.uses[tool.rawValue, default: 0] += 1
        run.tools = tools
        run.pending = pending
        if tracksTelemetry { Telemetry.perkTool(tool.rawValue, perk: perk?.rawValue, wave: waves.wave) }
        pay(coins: cost, item: tool.rawValue, category: "perk_tool")
        return true
    }

    /// После босса: по `perkChoice` пакета (поля нет — выбор всегда, как раньше)
    func showPerkChoice(afterBoss wave: Int, then next: @escaping () -> Void) {
        guard GameRules.current.perkChoice?.isDue(after: wave, boss: true) ?? true else { next(); return }
        showPerkChoice(source: "boss", then: next)
    }

    /// Обычная волна (или с мини-боссом) пройдена: выбор усиления или событие — если им пора. В задании дня нет ни того,
    /// ни другого. Таймер на worldNode стоит вместе с миром; перерыв между волнами ждёт под окном
    func offerAfterWave(_ wave: Int) {
        guard daily == nil else { return }
        let rules = GameRules.current
        let perks = rules.perkChoice?.isDue(after: wave, boss: false) == true
        var event = RunEvents.isDue(after: wave, file: GameContent.current.events, waves: rules.waves, choice: rules.perkChoice)
        #if DEBUG
        // В полигоне случайных событий нет — кнопка EVENT в DEV-панели
        if Sandbox.isActive { event = false }
        #endif
        guard perks || event else { return }
        if perks { preparePerks(source: "wave") }
        worldNode.run(.sequence([.wait(forDuration: min(1, WaveSystem.breakDuration / 2)), .run { [weak self] in
            guard let self, self.state == .playing else { return }
            if perks { self.showPerkChoice { [weak self] in self?.dismissOverlay() } } else { self.showRunEvent() }
        }]))
    }

    func showShieldBlock() {
        floatText(L("BLOCKED!"), at: player.position, color: SKColor(red: 0.55, green: 0.85, blue: 1, alpha: 1))
        Haptics.light()
    }

    /// Строки вкладки «Герой и баффы»: погода и время суток, проклятия, сочетания, эволюции
    var runNotes: [RunNote] {
        encounterNotes + fieldNotes + run.curses.map { RunNote(texture: UIIcon.texture($0.icon), title: $0.title, details: $0.details,
                                 badge: L("%d waves", $0.wavesLeft), harmful: true) }
            + SynergyDef.active(run.perks).map { RunNote(texture: UIIcon.texture($0.icon), title: L($0.title), details: L($0.details),
                                                         badge: L("SYNERGY")) }
            + run.evolved.compactMap { from, to in
                guard let from = WeaponType(rawValue: from), let to = WeaponType(rawValue: to), weaponLoadout.contains(to) else { return nil }
                return RunNote(texture: AssetStore.texture(.weapons, to.iconName), title: to.title,
                               details: L("Replaces: %@", from.title), badge: L("EVOLUTION"))
            }.sorted { $0.title < $1.title }
    }

    // MARK: Кадр боя

    func updateRunCombat(_ dt: TimeInterval) {
        announceSynergies()
        if !runCombat.blasts.isEmpty {
            let now = runCombat.blasts.prefix(RunCombat.blastsPerFrame)
            runCombat.blasts.removeFirst(now.count)
            let extras = player.extras
            for point in now {
                areaHit(at: point, radius: extras.blastRadius, share: extras.blastShare, effect: "explosion", color: .orange)
            }
        }
        for id in runCombat.cooldowns.keys { runCombat.cooldowns[id]! -= dt }
        runCombat.scanTimer -= dt
        guard runCombat.scanTimer <= 0 else { return }
        runCombat.scanTimer = RunCombat.scanEvery
        for synergy in runCombat.synergies where runCombat.cooldowns[synergy.id] ?? 0 <= 0 {
            guard let reaction = synergy.reaction, react(reaction) else { continue }
            runCombat.cooldowns[synergy.id] = reaction.cooldown ?? 1
        }
    }

    /// Собранное сочетание — крупный баннер, когда окно выбора уже закрыто
    private func announceSynergies() {
        guard let new = runCombat.synergies.first(where: { !run.announced.contains($0.id) }) else { return }
        run.announced.insert(new.id)
        hud.showBanner(L("SYNERGY: %@", L(new.title)), color: DialogOverlay.gold, duration: 3)
        hud.showToast(texture: UIIcon.texture(new.icon), text: L(new.details))
        SFXManager.shared.play(.levelup)
        Haptics.success()
        if tracksTelemetry { Telemetry.synergy(new.id, wave: waves.wave) }
        if tracksTelemetry, isOwnRun { GameCenter.shared?.synergyReady(new.id); checkAchievements() }
        #if DEBUG
        if Bench.bot != nil { Self.benchLog("BENCHPICK t=\(Int(Bench.time)) wave=\(waves.wave) synergy=\(new.id)") }
        #endif
    }

    func rollKillBlast(at point: CGPoint) {
        guard player.extras.blastChance > 0, runCombat.blasts.count < RunCombat.maxBlasts,
              Double.random(in: 0..<1) < player.extras.blastChance else { return }
        runCombat.blasts.append(point)
    }

    /// Рывок с усилением `dashStrike`: урон всем, кто ближе радиуса к пути
    func dashStrike(from: CGPoint, to: CGPoint) {
        let extras = player.extras
        guard extras.dashShare > 0 else { return }
        let damage = max(1, Int((player.weapon.strikeDamage * extras.dashShare).rounded()))
        let dx = to.x - from.x, dy = to.y - from.y, lengthSq = max(1, dx * dx + dy * dy)
        var struck = false
        for target in allTargets where !target.isDeadTarget {
            let p = target.targetPosition
            let t = max(0, min(1, ((p.x - from.x) * dx + (p.y - from.y) * dy) / lengthSq))
            guard hypot(p.x - from.x - dx * t, p.y - from.y - dy * t) <= extras.dashRadius + target.bodyRadius else { continue }
            target.receiveDamage(damage, isCrit: false)
            struck = true
        }
        if struck { shake(amplitude: 4, duration: 0.15) }
    }

    /// Реакция на первом подходящем враге; false — некому
    private func react(_ r: SynergyDef.Reaction) -> Bool {
        for enemy in enemies where !enemy.isDeadTarget && r.when.allSatisfy(enemy.hasStatus) {
            let center = enemy.targetPosition
            switch r.kind {
            case .explosion, .shatter:
                enemy.statuses.clear(r.when)
                let ice = r.kind == .shatter
                areaHit(at: center, radius: r.radius, share: r.damageShare ?? 0, effect: ice ? "ice_burst" : "explosion",
                        color: ice ? SKColor(red: 0.55, green: 0.85, blue: 1, alpha: 1) : .orange)
                return true
            case .spread:
                var spread = false
                forEachTarget(within: r.radius, of: center) { target in
                    guard target !== enemy, !target.isBossTarget else { return }
                    for kind in r.when where !target.hasStatus(kind) {
                        target.receiveStatus(kind, duration: enemy.statuses.active[kind]?.remaining ?? 1)
                        spread = true
                    }
                }
                if spread {
                    burst("poison_cloud", at: center, radius: r.radius, color: SKColor(red: 0.55, green: 0.9, blue: 0.35, alpha: 1))
                    return true
                }
            }
        }
        return false
    }

    /// Удар по площади долей обычного удара оружия героя (`WeaponComponent.strikeDamage`), не меньше 1
    private func areaHit(at point: CGPoint, radius: CGFloat, share: CGFloat, effect: String, color: SKColor) {
        let damage = max(1, Int((player.weapon.strikeDamage * share).rounded()))
        burst(effect, at: point, radius: radius, color: color)
        SFXManager.shared.play(.explosion, volume: 0.45)
        forEachTarget(within: radius, of: point) { $0.receiveDamage(damage, isCrit: false) }
    }
}

// MARK: - События между волнами

extension GameScene {
    /// `id` — именно это событие; `evenIfOff` — без броска шанса (DEV-панель, `-demoScreen event`)
    func showRunEvent(id: String? = nil, evenIfOff: Bool = false) {
        guard let file = GameContent.current.events else { return }
        #if DEBUG
        if var bot = Bench.bot {
            defer { Bench.bot = bot }
            guard Double.random(in: 0..<1, using: &bot.rng) < file.chance,
                  let event = RunEvents.pick(file.events, wave: waves.wave, last: run.lastEvent, using: &bot.rng) else { return }
            run.lastEvent = event.id
            let answer = bot.answer(event) { canPay($0.cost) }
            Self.benchLog("BENCHEVENT t=\(Int(Bench.time)) wave=\(waves.wave) event=\(event.id) choice=\(answer.map { $0 + 1 } ?? 0)")
            if let answer {
                let choice = event.choices[answer]
                pay(choice.cost, event: event)
                if let outcome = RunEvents.outcomeIndex(choice, using: &bot.rng) {
                    _ = resolve(CurseSource(event: event.id, choice: answer, outcome: outcome), event: event, using: &bot.rng)
                    ambush(choice.outcomes?[outcome].ambush)
                }
            }
            return
        }
        #endif
        var rng = run.dice("event", wave: waves.wave)
        let happens = rng.unit() < file.chance
        guard evenIfOff || happens,
              let event = file.events.first(where: { $0.id == id })
                ?? RunEvents.pick(file.events, wave: waves.wave, last: run.lastEvent, using: &rng) else { return }
        run.lastEvent = event.id
        openEvent(event)
    }

    /// Окно события или гостя: выбор, цена, итог. `onDeal` — вариант выбран и по карману, ещё ничего не выдано и не записано;
    /// `then` — окно закрыто: была ли сделка
    func openEvent(_ event: RunEventDef, onDeal: @escaping () -> Void = {}, then done: @escaping (_ dealt: Bool) -> Void = { _ in }) {
        if tracksTelemetry { Telemetry.eventShown(event.id, wave: waves.wave) }
        let window = EventOverlay(sceneSize: size, event: event, maxHP: player.maxHP) { [weak self] in self?.canPay($0) ?? false }
        window.onDecline = { [weak self] in
            guard let self else { return }
            if self.tracksTelemetry { Telemetry.eventAnswered(event.id, choice: 0, wave: self.waves.wave) }
            self.dismissOverlay()
            done(false)
        }
        window.onChoose = { [weak self, weak window] index in
            guard let self, let window else { return }
            let choice = event.choices[index]
            guard self.canPay(choice.cost) else { return }
            onDeal()
            if self.tracksTelemetry { Telemetry.eventAnswered(event.id, choice: index + 1, wave: self.waves.wave) }
            self.pay(choice.cost, event: event)
            var rng = self.run.dice("outcome.\(event.id).\(index)", wave: self.waves.wave)
            guard let outcome = RunEvents.outcomeIndex(choice, using: &rng) else { self.dismissOverlay(); done(true); return }
            let source = CurseSource(event: event.id, choice: index, outcome: outcome)
            window.showResult(self.resolve(source, event: event, using: &rng)) { [weak self] in
                self?.dismissOverlay()
                self?.ambush(choice.outcomes?[outcome].ambush)
                done(true)
            }
            // Итог виден — он уже в записи: закрыть игру от проклятия не поможет
            self.saveRun()
        }
        presentOverlay(window)
    }

    private func canPay(_ cost: RunEventDef.Cost?) -> Bool {
        RunEvents.canPay(cost, coins: purse, hp: player.hp, maxHP: player.maxHP)
    }

    private func pay(_ cost: RunEventDef.Cost?, event: RunEventDef) {
        pay(coins: cost?.coins ?? 0, item: event.id, category: "event")
        let hp = RunEvents.hpCost(cost, maxHP: player.maxHP)
        if hp > 0 { player.payHealth(hp) }
    }

    /// Выдать итог (кроме засады — она после закрытия окна) и описать его строками окна
    private func resolve(_ source: CurseSource, event: RunEventDef, using rng: inout some RandomNumberGenerator) -> [EventOverlay.Line] {
        var lines: [EventOverlay.Line] = []
        guard let outcome = event.choices[source.choice].outcomes?[source.outcome] else { return lines }
        if let details = outcome.details { lines.append(.init(text: L(details))) }
        lines += grant(outcome.reward, source: "event", using: &rng) {
            // Проклятие раньше лечения: доля — от нового максимума здоровья
            guard let curse = RunState.ActiveCurse(source: source, events: [event]) else { return nil }
            run.curses.append(curse)
            runChanged(healing: false)
            return .init(text: L("Curse for %d waves: %@", curse.wavesLeft, outcome.curse?.details == nil ? curse.title : curse.details),
                         icon: UIIcon.texture("skull"), color: DialogOverlay.red)
        }
        if outcome.ambush != nil { lines.append(.init(text: L("AMBUSH!"), icon: UIIcon.texture("swords"), color: DialogOverlay.red)) }
        if lines.isEmpty { lines.append(.init(text: L("Nothing happened"))) }
        return lines
    }

    /// Из чего выбирать усиления: всё, кроме убранного игроком из забега
    private var openPerks: [RunPerk] { RunPerk.allCases.filter { !run.tools.banned.contains($0.rawValue) } }

    /// Что даст награда, ещё до выдачи: «легендарная вещь, +150 монет». Монеты — с нынешним множителем, как начислит `grant`;
    /// лечение долей — в процентах: здоровья в очках может прибавиться от усиления из той же награды. nil — обещать нечего
    func promise(_ reward: RunEventDef.Reward?) -> String? {
        guard let reward else { return nil }
        var parts: [String] = []
        if let rarity = reward.item { parts.append(isOwnRun ? rarity.promise : L("coins for an item")) }
        if let id = reward.perk {
            let (from, isExact) = RunEvents.perks(id, taken: run.perks, loadout: weaponLoadout, from: openPerks)
            if isExact, PerkRarity(rawValue: id) == nil {
                parts += from.prefix(1).map(\.title)
            } else if !from.isEmpty {
                parts.append((isExact ? PerkRarity(rawValue: id) ?? .common : .common).promise)
            }
        }
        if let ability = reward.ability { parts.append(Self.abilityTitle(ability)) }
        if let buff = reward.buff.flatMap(PlayerBuff.init(rawValue:)) { parts.append(buff.shortTitle) }
        if let coins = reward.coins, coins > 0 { parts.append(L("+%d coins", credit(for: coins))) }
        if let heal = reward.heal, heal > 0 {
            parts.append(heal <= 1 ? L("+%d%% health", Int((heal * 100).rounded())) : L("+%d health", Int(heal)))
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private static func abilityTitle(_ ability: RunEventDef.Reward.Ability) -> String {
        "\(SkillDef.named(ability.id).map { L($0.name) } ?? ability.id) ×\(ability.count)"
    }

    /// Выдать награду и описать её строками — для окна или тостов. `source` — откуда усиление (аналитика); `price` — что
    /// случается сразу после усиления, до лечения (проклятие события)
    func grant(_ reward: RunEventDef.Reward?, source: String, using rng: inout some RandomNumberGenerator,
               price: () -> EventOverlay.Line? = { nil }) -> [EventOverlay.Line] {
        var lines: [EventOverlay.Line] = []
        if let id = reward?.perk, let perk = RunEvents.perk(id, taken: run.perks, loadout: weaponLoadout, from: openPerks, using: &rng) {
            gainPerk(perk, source: source)
            lines.append(.init(text: "\(perk.title): \(perk.details)", icon: UIIcon.texture(perk.icon), color: perk.rarity.accent ?? DialogOverlay.green))
        }
        if let line = price() { lines.append(line) }
        if let heal = reward?.heal, heal > 0 {
            let amount = heal <= 1 ? Int((Double(player.maxHP) * heal).rounded()) : Int(heal)
            player.heal(amount)
            lines.append(.init(text: L("+%d health", amount), icon: UIIcon.texture("stat_hp"), color: DialogOverlay.green))
        }
        if let coins = reward?.coins, coins > 0 {
            let credited = addCoins(coins)
            lines.append(.init(text: L("+%d coins", credited), icon: UIIcon.texture("coins"), color: DialogOverlay.gold))
        }
        if let rarity = reward?.item {
            let item = ItemGenerator.random(allowed: [rarity])
            var text = L("Item: %@", item.displayName)
            if !isOwnRun {
                // Забег недели: событие у всех попыток одно — вещь добывали бы снова и снова. Вместо неё — её цена
                text += " (" + L("+%d coins", addCoins(item.value)) + ")"
            } else if !InventoryStore.add(item) {
                // Рюкзак полон — вещь ложится рядом
                addDrop(DropEntity(kind: .item(item), position: CGPoint(x: player.position.x + 60, y: player.position.y)))
            }
            lines.append(.init(text: text, icon: UIIcon.texture("chest"), color: DialogOverlay.gold))
        }
        if let buff = reward?.buff.flatMap(PlayerBuff.init(rawValue:)) {
            player.grant(buff, duration: PlayerBuff.chestDuration)
            lines.append(.init(text: "\(buff.shortTitle): \(buff.details)", icon: AssetStore.texture(.buffs, buff.iconName), color: DialogOverlay.green))
        }
        if let ability = reward?.ability {
            gainSkill(ability.id, count: ability.count)
            lines.append(.init(text: Self.abilityTitle(ability), color: DialogOverlay.green))
        }
        return lines
    }

    private func ambush(_ ambush: RunEventDef.Ambush?) {
        guard let ambush, let type = EnemyType(rawValue: ambush.enemy) else { return }
        hud.showBanner(L("AMBUSH!"), color: SKColor(red: 1, green: 0.35, blue: 0.3, alpha: 1), duration: 2)
        for i in 0..<ambush.count {
            let enemy = EnemyEntity(type: type, wave: waves.wave, target: player)
            enemy.position = eventSpot(radiusX: 300, radiusY: 220, angle: CGFloat(i) / CGFloat(ambush.count) * 2 * .pi)
            enemy.wantsEmerge = true
            register(enemy)
        }
    }
}

// MARK: - Замер и проверки

#if DEBUG
extension GameScene {
    /// Сборка героя для строк замера
    var benchBuild: String {
        "weapon=\(weaponLoadout.map(\.rawValue).joined(separator: ",")) perks=\(run.perks.map(\.rawValue).joined(separator: ",")) "
            + "synergies=\(runCombat.synergies.map(\.id).joined(separator: ",")) curses=\(run.curses.count)"
    }

    /// Строка волны: `sec` — сколько длилась, `dealt` и `taken` — урон героя и врагов за неё
    func logBenchWave(_ wave: Int) {
        let taken = Bench.taken + benchTaken, start = Bench.waveStart
        Self.benchLog("BENCHWAVE t=\(Int(Bench.time)) wave=\(wave) sec=\(String(format: "%.1f", Bench.time - start.time)) "
            + "hp=\(player.hp)/\(player.maxHP) dealt=\(Bench.dealt - start.dealt) taken=\(taken - start.taken) "
            + "kills=\(run.kills + kills) src=\(benchSources) \(benchBuild)")
        Bench.waveStart = (Bench.time, Bench.dealt, taken)
    }

    /// Выбор класса открывает новую сцену: счётчики этой — в общие
    func closeBenchScene() {
        Bench.taken += benchTaken
    }

    func demoRunEvent() {
        let args = ProcessInfo.processInfo.arguments
        let id = args.firstIndex(of: "-demoEventID").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        // Гость волны (`encounters.json`) — то же окно
        if let guest = GameContent.current.windows.first(where: { $0.id == id }) { openEvent(guest) } else { showRunEvent(id: id, evenIfOff: true) }
    }

    /// Взять всё нужное для ближайшей эволюции и показать её карточку
    func demoEvolution() {
        guard let needs = devEvolutionNeeds() else { return }
        for id in needs { if let perk = RunPerk(rawValue: id) { gainPerk(perk, source: "dev") } }
        waves.debugSetWave(max(waves.wave, weaponLoadout.compactMap { $0.def.evolveNeeds?.wave }.min() ?? 1))
        showPerkChoice { [weak self] in self?.dismissOverlay() }
    }

    private func devEvolutionNeeds() -> [String]? {
        weaponLoadout.first { $0.def.evolvesInto != nil }?.def.evolveNeeds?.perks ?? []
    }

    /// DEV-панель: собрать следующее ещё не собранное сочетание
    func devSynergy() {
        guard let next = GameContent.current.synergies.first(where: { s in !runCombat.synergies.contains { $0.id == s.id } }) else { return }
        var missing = next.needs
        for perk in run.perks { if let i = missing.firstIndex(of: perk.rawValue) { missing.remove(at: i) } }
        for id in missing { if let perk = RunPerk(rawValue: id) { gainPerk(perk, source: "dev") } }
    }

    /// DEV-панель: первое оружие лоадаута, у которого есть эволюция, — сразу в неё
    func devEvolve() {
        guard let from = weaponLoadout.first(where: { $0.def.evolvesInto != nil }),
              let to = from.def.evolvesInto.flatMap(WeaponType.init(rawValue:)) else {
            floatText("NO EVOLUTION", at: player.position, color: DialogOverlay.red)
            return
        }
        evolve(.init(from: from, to: to))
    }
}
#endif
