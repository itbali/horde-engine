import SpriteKit

/// Погода и время суток (`world.json`, `WorldClock`): что действует на волне, как выглядит и где об этом сказано
extension GameScene {
    /// Где условий нет: задание дня (цели считаются по обычной волне), полигон, замеры и прогон баланса — иначе числа разных
    /// прогонов нельзя сравнивать. Под крышей (`indoor`) — тоже
    private var hasField: Bool {
        guard GameContent.current.world != nil, biome.indoor != true, daily == nil else { return false }
        #if DEBUG
        if Self.demoField != nil { return true }
        if Sandbox.isActive || Bench.bot != nil || Self.benchSeconds != nil { return false }
        let args = ProcessInfo.processInfo.arguments
        if ["-demoZoo", "-demoNavTest", "-demoStand", "-demoBoss"].contains(where: args.contains) { return false }
        #endif
        return true
    }

    #if DEBUG
    /// `-demoField rain,night` — эти погода и время суток на все волны
    static let demoField: [String]? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-demoField"), i + 1 < args.count else { return nil }
        return args[i + 1].split(separator: ",").map(String.init)
    }()

    static func field(named ids: [String]) -> [WorldClock.Active] {
        let world = GameContent.current.world
        let all = (world?.dayCycle?.phases ?? []) + (world?.weather?.kinds ?? [])
        return ids.compactMap { id in all.first { $0.id == id }.map { WorldClock.Active(condition: $0, wavesLeft: 1) } }
    }
    #endif

    /// Условия волны: сначала время суток, потом погода
    private func fieldNow() -> [WorldClock.Active] {
        #if DEBUG
        if dungeon == nil, let ids = devField { return Self.field(named: ids) }
        #endif
        // В мини-карте — её собственное условие, погода осталась наверху
        if let dungeon { return dungeon.def.field.map { [WorldClock.Active(condition: $0, wavesLeft: 0)] } ?? [] }
        guard hasField, let world = GameContent.current.world else { return [] }
        #if DEBUG
        if let ids = Self.demoField { return Self.field(named: ids) }
        #endif
        return [WorldClock.phase(wave: waves.wave, cycle: world.dayCycle),
                WorldClock.weather(wave: waves.wave, map: biome.name, seed: run.seed, rules: world.weather)].compactMap { $0 }
    }

    /// Пересчитать условия и показать их в мире; статы — отдельно (`recomputeStats`). true — состав сменился
    @discardableResult
    func refreshField() -> Bool {
        let was = field.map(\.condition.id)
        field = fieldNow()
        guard field.map(\.condition.id) != was else { return false }
        player.field = FieldModifiers(field.map(\.condition))
        ambience.apply(field: field.map(\.condition))
        return true
    }

    /// Новая волна: сменились погода или время суток — статы заново и баннер
    func updateField() {
        let was = field.map(\.condition.id)
        guard refreshField() else { return }
        runChanged(healing: false)
        worldNode.run(.sequence([.wait(forDuration: 1.2), .run { [weak self] in self?.announceField(except: was) }]))
    }

    /// Баннер с названием и строка о том, что меняется. Не успел прочитать — значок под счётчиком волны ведёт во вкладку
    /// «Герой и баффы», там всё написано
    func announceField(except known: [String] = []) {
        let fresh = field.map(\.condition).filter { !known.contains($0.id) }
        guard !fresh.isEmpty, state == .playing else { return }
        hud.showBanner(fresh.map { L($0.title) }.joined(separator: " · "),
                       color: fresh.contains(where: \.isNotable) ? DialogOverlay.gold : Skin.ink(1), duration: 2)
        for c in fresh {
            if let details = c.details { hud.showToast(texture: c.icon.flatMap(UIIcon.texture), text: L(details), seconds: 3.5) }
        }
    }

    /// Значки под счётчиком волны
    var fieldIcons: [HUDNode.FieldIcon] {
        field.compactMap { active in
            guard active.condition.isNotable, let name = active.condition.icon, let texture = UIIcon.texture(name) else { return nil }
            return .init(name: name, texture: texture)
        }
    }

    /// Строки вкладки «Герой и баффы»
    var fieldNotes: [RunNote] {
        field.filter(\.condition.isNotable).map { active in
            RunNote(texture: active.condition.icon.flatMap(UIIcon.texture), title: L(active.condition.title),
                    details: L(active.condition.details ?? ""), badge: active.wavesLeft > 0 ? L("%d waves", active.wavesLeft) : nil, now: true)
        }
    }
}

#if DEBUG
extension GameScene {
    /// DEV-панель, вкладка EVENTS: погода и время суток по одному касанию (касание по включённому — выключить)
    var devFieldSection: [DevPanelOverlay.Section] {
        guard let world = GameContent.current.world else { return [] }
        let on = field.map(\.condition.id)
        func toggle(_ c: FieldCondition, among group: [FieldCondition]) -> DevPanelOverlay.Action {
            .init(c.id.uppercased(), tint: on.contains(c.id) ? DialogOverlay.green : nil, after: .stay) { [weak self] in
                guard let self else { return }
                let others = on.filter { id in !group.contains { $0.id == id } }
                self.devField = on.contains(c.id) ? others : others + [c.id]
                self.updateField()
            }
        }
        let phases = world.dayCycle?.phases ?? [], kinds = world.weather?.kinds ?? []
        return [.init("WEATHER AND TIME OF DAY", phases.map { toggle($0, among: phases) } + kinds.map { toggle($0, among: kinds) } + [
            .init("BY WAVE", tint: DialogOverlay.gold, after: .stay) { [weak self] in
                self?.devField = nil
                self?.updateField()
            },
        ])]
    }
}
#endif
