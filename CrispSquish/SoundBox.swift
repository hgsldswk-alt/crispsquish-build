import AVFoundation
import UIKit

struct SoundGate {
    var enabled = false
    var active = false
    var muted = false
    private(set) var interrupted = false
    private(set) var lost = false
    private var needsInput = false
    private var retryAt: TimeInterval = 0
    private var revision: UInt = 0

    var allowed: Bool { enabled && active && !muted && !interrupted && !lost && !needsInput }
    func mayStart(at time: TimeInterval) -> Bool { allowed && time >= retryAt }
    mutating func failed(at time: TimeInterval) { retryAt = time + 1 }
    mutating func beginInterruption() { revision &+= 1; interrupted = true }
    mutating func endInterruption(resume: Bool) {
        revision &+= 1
        interrupted = false
        needsInput = needsInput || !resume
    }
    mutating func loseServices() { revision &+= 1; lost = true }
    mutating func resetServices() {
        revision &+= 1
        lost = false
        needsInput = true
        retryAt = 0
    }
    @discardableResult
    mutating func userInput(at time: TimeInterval, simulated: Bool = false) -> UInt? {
        guard !simulated, enabled, active, !muted, !lost else { return nil }
        if interrupted { return time >= retryAt ? revision : nil }
        needsInput = false
        return nil
    }
    mutating func didActivate(for request: UInt) {
        guard revision == request, enabled, active, !muted, !lost, interrupted else { return }
        interrupted = false
        needsInput = false
    }
}

struct SoundMix {
    enum Effect { case crunch, tick, squish, pop }
    static let gains: [Float] = [0.41, 0.41, 0.16, 0.25, 0.16]
    private var crunchLane = 0
    private var nextTick = -Double.infinity
    private var nextPress = -Double.infinity

    mutating func lane(_ effect: Effect, at now: TimeInterval) -> Int? {
        switch effect {
        case .crunch:
            defer { crunchLane = 1 - crunchLane }
            return crunchLane
        case .tick:
            guard now >= nextTick else { return nil }
            nextTick = now + 0.045
            return 2
        case .squish:
            guard now >= nextPress else { return nil }
            nextPress = now + 0.045
            return 3
        case .pop: return 4
        }
    }
}

final class SoundBox: NSObject {
    private var engine: AVAudioEngine?
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private var players: [AVAudioPlayerNode] = []
    private var crunches: [AVAudioPCMBuffer] = []
    private var ticks: [AVAudioPCMBuffer] = []
    private var thud: AVAudioPCMBuffer?
    private var bubble: AVAudioPCMBuffer?
    private var gate = SoundGate()
    private var mix = SoundMix()
    private var lastPop = -Double.infinity
    private var lastCrunch = -Double.infinity
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private let impact = UIImpactFeedbackGenerator(style: .rigid)
    var muted: Bool {
        get { gate.muted }
        set {
            guard newValue != gate.muted else { return }
            gate.muted = newValue
            if newValue { silence() } else { userInput() }
        }
    }
    var haptics = true

    func start() {
        if !gate.enabled {
            gate.enabled = true
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(interruption(_:)), name: AVAudioSession.interruptionNotification, object: nil)
            center.addObserver(self, selector: #selector(servicesLost(_:)), name: AVAudioSession.mediaServicesWereLostNotification, object: nil)
            center.addObserver(self, selector: #selector(servicesReset(_:)), name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
            impact.prepare()
        }
        _ = ensureRunning()
    }

    func setActive(_ active: Bool) {
        gate.active = active
        if active { _ = ensureRunning() } else { silence() }
    }

    func userInput(simulated: Bool = false) {
        let time = now
        if let request = gate.userInput(at: time, simulated: simulated) {
            _ = ensureRunning(after: request)
        }
    }

    @objc private func interruption(_ note: Notification) {
        guard let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
        if type == AVAudioSession.InterruptionType.began.rawValue {
            gate.beginInterruption()
            silence()
        } else if type == AVAudioSession.InterruptionType.ended.rawValue {
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            gate.endInterruption(resume: AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume))
        }
    }

    @objc private func servicesLost(_ note: Notification) { gate.loseServices() }

    @objc private func servicesReset(_ note: Notification) {
        gate.resetServices()
        players.removeAll()
        engine = nil
        crunches.removeAll(); ticks.removeAll(); thud = nil; bubble = nil
        mix = SoundMix()
    }

    private func silence() {
        guard !gate.lost else { return }
        players.forEach { $0.stop() }
        if engine?.isRunning == true { engine?.pause() }
        mix = SoundMix()
    }

    private func makeEngine() -> AVAudioEngine {
        let graph = AVAudioEngine()
        crunches = Self.recorded("crunch", count: 8)
        ticks = Self.recorded("tick", count: 6)
        thud = sweep(from: 190, to: 68, length: 0.17, gain: 0.45)
        bubble = sweep(from: 360, to: 1150, length: 0.06, gain: 0.3)
        for gain in SoundMix.gains {
            let player = AVAudioPlayerNode()
            graph.attach(player)
            graph.connect(player, to: graph.mainMixerNode, format: format)
            player.volume = gain
            players.append(player)
        }
        return graph
    }

    private func ensureRunning(after request: UInt? = nil) -> Bool {
        if request == nil {
            guard gate.mayStart(at: now) else { return false }
            if engine?.isRunning == true { return true }
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: [.mixWithOthers])
            try session.setActive(true)
            if let request { gate.didActivate(for: request) }
            guard gate.allowed else { return false }
            if engine?.isRunning == true { return true }
            if engine == nil { engine = makeEngine() }
            guard let engine, gate.allowed else { return false }
            players.forEach { $0.stop() }
            try engine.start()
            return engine.isRunning && gate.allowed
        } catch {
            gate.failed(at: now)
            return false
        }
    }

    private func play(_ effect: SoundMix.Effect) {
        guard ensureRunning(), let lane = mix.lane(effect, at: now) else { return }
        let buffer: AVAudioPCMBuffer?
        switch effect {
        case .crunch: buffer = crunches.randomElement()
        case .tick: buffer = ticks.randomElement()
        case .squish: buffer = thud
        case .pop: buffer = bubble
        }
        guard let buffer, players.indices.contains(lane), gate.allowed, engine?.isRunning == true else { return }
        let player = players[lane]
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
        if !player.isPlaying && engine?.isRunning == true { player.play() }
    }

    func crunch() {
        let time = now
        guard time - lastCrunch > 0.035 else { return }
        lastCrunch = time
        play(.crunch)
        if haptics { impact.impactOccurred(intensity: .random(in: 0.6...1)) }
    }

    func tick() { play(.tick) }

    func pop() {
        let time = now
        guard time - lastPop > 0.05 else { return }
        lastPop = time
        play(.pop)
        if haptics { impact.impactOccurred(intensity: 0.35) }
    }

    func squish() {
        play(.squish)
        if haptics { impact.impactOccurred(intensity: 0.45) }
    }

    static func recorded(_ name: String, count: Int) -> [AVAudioPCMBuffer] {
        (0..<count).compactMap { index in
            guard let url = Bundle.main.url(forResource: "\(name)\(index)", withExtension: "wav"),
                  let file = try? AVAudioFile(forReading: url),
                  file.processingFormat.sampleRate == 44_100, file.processingFormat.channelCount == 1,
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
                  (try? file.read(into: buffer)) != nil
            else { return nil }
            return buffer
        }
    }

    private func buffer(seconds: Double) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(seconds * format.sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        buffer.floatChannelData?[0].initialize(repeating: 0, count: Int(frames))
        return buffer
    }

    private func sweep(from: Double, to: Double, length: Double, gain: Float) -> AVAudioPCMBuffer? {
        guard let out = buffer(seconds: length), let data = out.floatChannelData?[0] else { return nil }
        var phase = 0.0
        let total = Int(out.frameLength)
        for i in 0..<total {
            let t = Double(i) / Double(total)
            phase += 2 * Double.pi * (from * pow(to / from, t)) / format.sampleRate
            data[i] = Float(sin(phase) * exp(-4 * t)) * gain
        }
        return out
    }
}
