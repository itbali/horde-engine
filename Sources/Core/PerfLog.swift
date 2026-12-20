import QuartzCore
import Foundation

/// Журнал долгих кадров на телефоне (Instruments по сети/кабелю к iOS 27 не подключился).
/// Пишется, пока в настройках включён SHOW FPS: кадры дольше 25 мс — сколько заняли части
/// update, actions+физика (между update и didSimulatePhysics), отрисовка прошлого кадра
/// (между didFinishUpdate и следующим update), что было в сцене, какие файлы читались с диска.
/// Файл: Documents/perf.log в контейнере приложения (забрать: devicectl device copy from).
enum PerfLog {
    static var enabled = false

    private static var lines: [String] = []
    private static var lastFlush: CFTimeInterval = 0
    private static var phaseStart: CFTimeInterval = 0
    private static var phases: [(String, Double)] = []

    // Метки кадра
    static var updateStart: CFTimeInterval = 0
    static var updateEnd: CFTimeInterval = 0
    static var simulateStart: CFTimeInterval = 0
    static var lastFinish: CFTimeInterval = 0
    /// Начало прошлого update — настоящее время между кадрами (а не currentTime SpriteKit)
    private static var prevUpdateStart: CFTimeInterval = 0
    private static var wall: Double = 0

    static func startRun() {
        enabled = MetaStore.showFPS
        guard enabled else { return }
        lines.append("--- run \(Date())")
        flush()
    }

    static func beginFrame() {
        guard enabled else { return }
        updateStart = CACurrentMediaTime()
        wall = prevUpdateStart > 0 ? (updateStart - prevUpdateStart) * 1000 : 0
        prevUpdateStart = updateStart
        phaseStart = updateStart
        phases.removeAll(keepingCapacity: true)
    }

    static func lap(_ name: String) {
        guard enabled else { return }
        let now = CACurrentMediaTime()
        phases.append((name, (now - phaseStart) * 1000))
        phaseStart = now
    }

    /// Конец кадра (didFinishUpdate): записать, если кадр долгий
    static func endFrame(rawDt: TimeInterval, elapsed: TimeInterval, info: @autoclosure () -> String) {
        guard enabled else { return }
        let now = CACurrentMediaTime()
        defer {
            lastFinish = now
            AssetStore.loadsSinceReset = 0
            AssetStore.loadedNames.removeAll(keepingCapacity: true)
        }
        guard rawDt > 0.025 || wall > 25 else {
            if now - lastFlush > 3 { flush() }
            return
        }
        let ms = { (x: Double) in String(format: "%.1f", x) }
        let render = lastFinish > 0 ? (updateStart - lastFinish) * 1000 : 0
        let upd = (updateEnd - updateStart) * 1000
        let sim = simulateStart > updateEnd ? (simulateStart - updateEnd) * 1000 : 0
        let after = (now - max(simulateStart, updateEnd)) * 1000
        var line = "t=\(String(format: "%.2f", elapsed)) dt=\(ms(rawDt * 1000)) wall=\(ms(wall)) render+wait=\(ms(render)) update=\(ms(upd))"
        line += " [" + phases.map { "\($0.0) \(ms($0.1))" }.joined(separator: ", ") + "]"
        line += " actions+physics=\(ms(sim)) camera=\(ms(after)) \(info())"
        if AssetStore.loadsSinceReset > 0 {
            line += " loads=\(AssetStore.loadsSinceReset) \(AssetStore.loadedNames.prefix(3).joined(separator: ","))"
        }
        lines.append(line)
        if lines.count > 40 || now - lastFlush > 3 { flush() }
    }

    static func flush() {
        lastFlush = CACurrentMediaTime()
        guard !lines.isEmpty,
              let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = dir.appendingPathComponent("perf.log")
        let text = lines.joined(separator: "\n") + "\n"
        lines.removeAll()
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        } else {
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
