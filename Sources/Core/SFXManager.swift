import AVFoundation
import QuartzCore

/// Звуковые эффекты: AVAudioEngine, все звуки заранее в памяти (PCM-буферы), 12 голосов
/// (AVAudioPlayerNode) по кругу, троттлинг частых звуков, громкость из настроек (MetaStore.sfxVolume).
///
/// Раньше — пул из ~75 AVAudioPlayer (3 на звук): на телефоне каждый play() обращался к звуковому
/// серверу, и игра то и дело замирала на 40–110 мс (журнал PerfLog на iPhone 15 Plus: без звуков
/// эффектов 2 долгих кадра за 20 с, с ними — 82 за 32 с; музыка ни при чём).
final class SFXManager {
    static let shared = SFXManager()

    enum Sound: String, CaseIterable {
        case shotLight = "shot_light"
        case shotHeavy = "shot_heavy"
        case shotEnergy = "shot_energy"
        case shotFlame = "shot_flame"
        case shotLauncher = "shot_launcher"
        case explosion
        case pickupCoin = "pickup_coin"
        case pickupItem = "pickup_item"
        case hurt
        case levelup
        case bossDeath = "boss_death"
        case bossRoar = "boss_roar"
        case reload
        case ability
        // Звук 2.0.1 (GameAssets/Sounds): единый выстрел
        case shot
        // Рыки, смерти боссов, атаки и прочие звуки конкретной игры — файлы пакета (`sfx/<имя>`) по именам из
        // данных (`GameContent.soundNames`), не случаи этого списка
    }

    /// Звук загружен (файла может не быть — тогда играем общий)
    func has(_ sound: Sound) -> Bool { buffers[sound] != nil }

    /// Звук пакета по имени файла: свой для босса пакета (`boss_death_<картинка>`), падение дерева…
    /// Нет файла — запасной (nil — тишина)
    func play(named name: String, fallback: Sound?, volume: Float = 1) {
        if let sound = Sound(rawValue: name) { return play(sound, fallback: fallback, volume: volume) }
        if named[name] == nil {
            named[name] = AssetStore.sfxURL(name).flatMap { Self.load($0, as: format) }
        }
        if let buffer = named[name] ?? nil {
            schedule(buffer, key: name, volume: volume)
        } else if let fallback {
            play(fallback, volume: volume)
        }
    }

    /// Свой звук, если файл есть, иначе запасной (nil — тишина)
    func play(_ sound: Sound, fallback: Sound?, volume: Float = 1) {
        if has(sound) { play(sound, volume: volume) } else if let fallback { play(fallback, volume: volume) }
    }

    /// Выстрел 2.0.1 — один звук на все стволы не чаще раза в 0.1 с (`shotSoundMinInterval`)
    private var lastShot: TimeInterval = 0
    func playShot() {
        let now = CACurrentMediaTime()
        guard now - lastShot >= 0.1 else { return }
        lastShot = now
        play(.shot, volume: 0.35)
    }

    /// Минимальный интервал повторения одного звука (спам minigun'а)
    private let throttleInterval: TimeInterval = 0.05
    /// Одновременно звучащих эффектов
    private let voiceCount = 12

    private let engine = AVAudioEngine()
    /// Общий формат голосов: все звуки приводятся к нему при загрузке
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
    private var voices: [AVAudioPlayerNode] = []
    private var nextVoice = 0
    private var buffers: [Sound: AVAudioPCMBuffer] = [:]
    private var lastPlayed: [String: TimeInterval] = [:]
    /// Звуки пакета по имени файла (`sfx/<имя>`), которых нет в `Sound`: грузятся при первом обращении
    private var named: [String: AVAudioPCMBuffer?] = [:]

    #if DEBUG
    private static let noSFX = ProcessInfo.processInfo.arguments.contains("-demoNoSFX")
    #endif

    private init() {
        // Все звуки — в память сразу: файлы крошечные (~260 КБ суммарно)
        for sound in Sound.allCases {
            if let url = AssetStore.sfxURL(sound.rawValue), let buffer = Self.load(url, as: format) { buffers[sound] = buffer }
        }
        // Звуки пакета по именам из данных — тоже сразу: файл, прочитанный посреди боя, — подвисание кадра.
        // Нет файла (смерть мини-босса без своего звука) — запоминается пустым, играет запасной
        for name in GameContent.current.soundNames where Sound(rawValue: name) == nil {
            named[name] = AssetStore.sfxURL(name).flatMap { Self.load($0, as: format) }
        }
        for _ in 0..<voiceCount {
            let voice = AVAudioPlayerNode()
            engine.attach(voice)
            engine.connect(voice, to: engine.mainMixerNode, format: format)
            voices.append(voice)
        }
        engine.prepare()
        startEngine()
        // Смена маршрута (наушники, звонок) останавливает движок — запускаем снова
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                               queue: .main) { [weak self] _ in self?.startEngine() }
        #if DEBUG
        print("SFX buffers=\(buffers.count)/\(Sound.allCases.count) engine=\(engine.isRunning)")
        #endif
    }

    private func startEngine() {
        guard !engine.isRunning else { return }
        do {
            try engine.start()
            for voice in voices { voice.play() }
        } catch {
            // Без звука игра продолжается
        }
    }

    func play(_ sound: Sound, volume: Float = 1.0) {
        guard let buffer = buffers[sound] else { return }
        schedule(buffer, key: sound.rawValue, volume: volume)
    }

    private func schedule(_ buffer: AVAudioPCMBuffer, key: String, volume: Float) {
        #if DEBUG
        if Self.noSFX { return }
        #endif
        let master = MetaStore.sfxVolume
        guard master > 0 else { return }

        let now = CACurrentMediaTime()
        if let last = lastPlayed[key], now - last < throttleInterval { return }
        lastPlayed[key] = now

        if !engine.isRunning { startEngine() }
        guard engine.isRunning else { return }
        let voice = voices[nextVoice]
        nextVoice = (nextVoice + 1) % voices.count
        voice.volume = master * volume
        // .interrupts: самый старый голос обрывается и сразу играет новый звук
        voice.scheduleBuffer(buffer, at: nil, options: .interrupts)
        if !voice.isPlaying { voice.play() }
    }

    /// Файл → PCM-буфер в формате голосов (частота и число каналов приводятся конвертером)
    private static func load(_ url: URL, as format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let file = try? AVAudioFile(forReading: url),
              let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: source)) != nil else { return nil }
        if source.format == format { return source }
        guard let converter = AVAudioConverter(from: source.format, to: format) else { return nil }
        let ratio = format.sampleRate / source.format.sampleRate
        let capacity = AVAudioFrameCount(Double(source.frameLength) * ratio) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if consumed {
                status.pointee = .endOfStream
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return source
        }
        return error == nil && output.frameLength > 0 ? output : nil
    }
}
