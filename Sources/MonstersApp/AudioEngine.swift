import AVFoundation
import Foundation
import MonstersCore
import os

private enum VoiceKind: UInt8 {
    case inactive = 0
    case squareSweep
    case triangleSweep
    case noiseBurst
}

private struct SynthVoice {
    var kind: VoiceKind = .inactive
    var age: Float = 0
    var duration: Float = 0
    var freqStart: Float = 0
    var freqEnd: Float = 0
    var phase: Float = 0
    var filterState: Float = 0
    var filterCutoff: Float = 0.2
    var gain: Float = 0
    var pan: Float = 0
    var lfsr: UInt32 = 0x1FFFF
    var delay: Float = 0
}

private final class AudioSynthKernel: @unchecked Sendable {
    private var lock = os_unfair_lock_s()
    private var sampleRate: Float = 48_000.0
    private var voices: [SynthVoice]
    private var isMuted: Bool = false
    private var masterVolume: Float = 0.8

    // Ambient trapped-monster warble
    private var trappedActive: Bool = false
    private var trappedPhase: Float = 0
    private var trappedLfoPhase: Float = 0

    private var ambientLFSR: UInt32 = 0x15F2D

    init(voiceCount: Int = 32) {
        self.voices = Array(repeating: SynthVoice(), count: voiceCount)
    }

    func setSampleRate(_ rate: Float) {
        os_unfair_lock_lock(&lock)
        sampleRate = max(8_000.0, rate)
        os_unfair_lock_unlock(&lock)
    }

    func setMuted(_ muted: Bool) {
        os_unfair_lock_lock(&lock)
        isMuted = muted
        os_unfair_lock_unlock(&lock)
    }

    func setMasterVolume(_ volume: Float) {
        os_unfair_lock_lock(&lock)
        masterVolume = min(1.0, max(0.0, volume))
        os_unfair_lock_unlock(&lock)
    }

    func updateAmbient(trappedActive: Bool) {
        os_unfair_lock_lock(&lock)
        self.trappedActive = trappedActive
        os_unfair_lock_unlock(&lock)
    }

    func trigger(_ event: GameSoundEvent) {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }

        switch event {
        case .footstep:
            spawnVoice(kind: .triangleSweep, duration: 0.032, freqStart: 140, freqEnd: 95, gain: 0.06, pan: 0)

        case .ladderStep:
            spawnVoice(kind: .squareSweep, duration: 0.035, freqStart: 360, freqEnd: 460, gain: 0.06, pan: 0)

        case let .digTick(pan):
            spawnVoice(kind: .noiseBurst, duration: 0.055, freqStart: 320, freqEnd: 120, filterCutoff: 0.30, gain: 0.16, pan: pan)

        case let .holeOpened(pan):
            spawnVoice(kind: .squareSweep, duration: 0.09, freqStart: 420, freqEnd: 680, gain: 0.16, pan: pan)

        case let .fillTick(pan):
            spawnVoice(kind: .triangleSweep, duration: 0.065, freqStart: 240, freqEnd: 140, gain: 0.18, pan: pan)

        case let .monsterTrapped(pan):
            spawnVoice(kind: .squareSweep, duration: 0.16, freqStart: 560, freqEnd: 320, gain: 0.20, pan: pan)

        case let .monsterFall(floors, pan):
            let startF: Float = max(320, 740 - Float(floors - 1) * 110)
            spawnVoice(kind: .triangleSweep, duration: 0.28, freqStart: startF, freqEnd: 150, gain: 0.20, pan: pan)

        case let .monsterKilled(points, pan):
            let boost: Float = points >= 600 ? 1.25 : 1.0
            spawnVoice(kind: .noiseBurst, duration: 0.18, freqStart: 220, freqEnd: 50, filterCutoff: 0.25, gain: 0.24, pan: pan)
            spawnVoice(kind: .squareSweep, duration: 0.08, freqStart: 523.25 * boost, freqEnd: 783.99 * boost, gain: 0.20, pan: pan, delay: 0.04)
            spawnVoice(kind: .squareSweep, duration: 0.12, freqStart: 783.99 * boost, freqEnd: 1046.5 * boost, gain: 0.20, pan: pan, delay: 0.12)

        case let .monsterStunned(pan):
            spawnVoice(kind: .triangleSweep, duration: 0.18, freqStart: 190, freqEnd: 340, gain: 0.20, pan: pan)

        case .lowOxygenBeep:
            spawnVoice(kind: .squareSweep, duration: 0.075, freqStart: 880, freqEnd: 880, gain: 0.14, pan: 0)

        case let .playerDeath(pan):
            let notes: [Float] = [440, 392, 349.23, 293.66, 220]
            for (idx, freq) in notes.enumerated() {
                spawnVoice(kind: .squareSweep, duration: 0.14, freqStart: freq, freqEnd: freq * 0.85, gain: 0.24, pan: pan, delay: Float(idx) * 0.11)
            }
            spawnVoice(kind: .noiseBurst, duration: 0.65, freqStart: 180, freqEnd: 32, filterCutoff: 0.18, gain: 0.34, pan: pan)

        case .levelStart:
            let notes: [Float] = [392.0, 523.25, 659.25, 783.99]
            for (idx, freq) in notes.enumerated() {
                spawnVoice(kind: .squareSweep, duration: idx == 3 ? 0.20 : 0.085, freqStart: freq, freqEnd: freq, gain: 0.18, pan: 0, delay: Float(idx) * 0.09)
            }

        case let .oxygenTick(step):
            let freq = min(1320, 460 + Float(step) * 26)
            spawnVoice(kind: .squareSweep, duration: 0.036, freqStart: freq, freqEnd: freq, gain: 0.14, pan: 0)

        case .extraLife:
            let notes: [Float] = [523.25, 659.25, 783.99, 1046.5, 783.99, 1046.5]
            for (idx, freq) in notes.enumerated() {
                spawnVoice(
                    kind: .squareSweep,
                    duration: idx == notes.count - 1 ? 0.24 : 0.085,
                    freqStart: freq,
                    freqEnd: freq,
                    gain: 0.22,
                    pan: 0,
                    delay: Float(idx) * 0.085
                )
            }
        }
    }

    private func spawnVoice(
        kind: VoiceKind,
        duration: Float,
        freqStart: Float,
        freqEnd: Float,
        filterCutoff: Float = 0.2,
        gain: Float,
        pan: Float,
        delay: Float = 0
    ) {
        var slotIndex = voices.firstIndex(where: { $0.kind == .inactive })
        if slotIndex == nil {
            slotIndex = voices.indices.max(by: { voices[$0].age < voices[$1].age })
        }
        guard let idx = slotIndex else { return }

        ambientLFSR = stepLFSR(ambientLFSR)
        voices[idx] = SynthVoice(
            kind: kind,
            age: 0,
            duration: max(0.01, duration),
            freqStart: freqStart,
            freqEnd: freqEnd,
            phase: 0,
            filterState: 0,
            filterCutoff: filterCutoff,
            gain: gain,
            pan: max(-1.0, min(1.0, pan)),
            lfsr: max(1, ambientLFSR),
            delay: max(0, delay)
        )
    }

    @inline(__always)
    private func stepLFSR(_ state: UInt32) -> UInt32 {
        let bit = ((state ^ (state >> 5)) & 1)
        let next = (state >> 1) | (bit << 16)
        return next == 0 ? 0x1FFFF : next
    }

    func render(frameCount: Int, leftPtr: UnsafeMutablePointer<Float>, rightPtr: UnsafeMutablePointer<Float>) {
        os_unfair_lock_lock(&lock)

        let sr = sampleRate
        let invSR = 1.0 / sr
        let master = isMuted ? 0.0 : masterVolume

        for frame in 0..<frameCount {
            var sumL: Float = 0
            var sumR: Float = 0

            for idx in 0..<voices.count {
                if voices[idx].kind == .inactive { continue }

                if voices[idx].delay > 0 {
                    voices[idx].delay -= invSR
                    continue
                }

                voices[idx].age += invSR
                let t = voices[idx].age / voices[idx].duration
                if t >= 1.0 {
                    voices[idx].kind = .inactive
                    continue
                }

                let env = 1.0 - t
                let sample: Float

                switch voices[idx].kind {
                case .inactive:
                    sample = 0

                case .squareSweep:
                    let freq = voices[idx].freqStart + (voices[idx].freqEnd - voices[idx].freqStart) * t
                    voices[idx].phase += freq * invSR
                    if voices[idx].phase >= 1.0 { voices[idx].phase -= 1.0 }
                    let sq: Float = voices[idx].phase < 0.5 ? 1.0 : -1.0
                    let smooth = min(1.0, t * 20.0) * env
                    sample = sq * smooth * voices[idx].gain

                case .triangleSweep:
                    let freq = voices[idx].freqStart + (voices[idx].freqEnd - voices[idx].freqStart) * t
                    voices[idx].phase += freq * invSR
                    if voices[idx].phase >= 1.0 { voices[idx].phase -= 1.0 }
                    let tri = 1.0 - 4.0 * fabsf(voices[idx].phase - 0.5)
                    sample = tri * env * voices[idx].gain

                case .noiseBurst:
                    voices[idx].lfsr = stepLFSR(voices[idx].lfsr)
                    let noise = Float(Int32(voices[idx].lfsr & 1) * 2 - 1)
                    let cutoff = voices[idx].filterCutoff * (0.3 + 0.7 * env)
                    voices[idx].filterState += cutoff * (noise - voices[idx].filterState)
                    sample = voices[idx].filterState * powf(env, 0.8) * voices[idx].gain
                }

                let p = voices[idx].pan * 0.72
                sumL += sample * sqrtf(0.5 * (1.0 - p))
                sumR += sample * sqrtf(0.5 * (1.0 + p))
            }

            if trappedActive {
                trappedLfoPhase += 7.5 * invSR
                if trappedLfoPhase >= 1.0 { trappedLfoPhase -= 1.0 }
                let freq: Float = 440.0 + 140.0 * sinf(trappedLfoPhase * 2.0 * .pi)
                trappedPhase += freq * invSR
                if trappedPhase >= 1.0 { trappedPhase -= 1.0 }
                let sq: Float = trappedPhase < 0.45 ? 1.0 : -1.0
                let w = sq * 0.045
                sumL += w * 0.707
                sumR += w * 0.707
            }

            leftPtr[frame] = tanhf(sumL * master * 1.35)
            rightPtr[frame] = tanhf(sumR * master * 1.35)
        }

        os_unfair_lock_unlock(&lock)
    }
}

public final class AudioEngine {
    private let avEngine = AVAudioEngine()
    private let kernel = AudioSynthKernel()
    private var sourceNode: AVAudioSourceNode?
    private var isStarted = false

    public var isMuted: Bool = false {
        didSet { kernel.setMuted(isMuted) }
    }

    public var volume: Float = 0.8 {
        didSet { kernel.setMasterVolume(volume) }
    }

    public init() {
        setupAudioGraph()
    }

    deinit {
        avEngine.stop()
    }

    private func setupAudioGraph() {
        let outputFormat = avEngine.outputNode.outputFormat(forBus: 0)
        let sampleRate = outputFormat.sampleRate > 0 ? outputFormat.sampleRate : 48_000.0
        kernel.setSampleRate(Float(sampleRate))

        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 2,
            interleaved: false
        ) else {
            return
        }

        let synthKernel = kernel
        let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard abl.count >= 2,
                  let leftData = abl[0].mData?.assumingMemoryBound(to: Float.self),
                  let rightData = abl[1].mData?.assumingMemoryBound(to: Float.self)
            else {
                return noErr
            }
            synthKernel.render(frameCount: Int(frameCount), leftPtr: leftData, rightPtr: rightData)
            return noErr
        }

        self.sourceNode = node
        avEngine.attach(node)
        avEngine.connect(node, to: avEngine.mainMixerNode, format: format)

        do {
            try avEngine.start()
            isStarted = true
        } catch {
            isStarted = false
        }
    }

    public func ensureStarted() {
        guard !isStarted else { return }
        do {
            try avEngine.start()
            isStarted = true
        } catch {
            // Headless fallback
        }
    }

    public func process(events: [GameSoundEvent], trappedActive: Bool) {
        kernel.updateAmbient(trappedActive: trappedActive)
        for event in events {
            kernel.trigger(event)
        }
    }

    public func silenceAmbient() {
        kernel.updateAmbient(trappedActive: false)
    }
}
