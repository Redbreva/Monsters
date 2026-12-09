import AVFoundation
import Foundation
import os

/// Real-time 48 kHz synthesiser: band-limited polyBLEP square, warm triangle/sine, and LFSR-noise voices with hall reverb.
final class AudioEngine {
    enum Wave: UInt8 { case square, triangle, sine, noise, periodic }

    struct Voice {
        var active = false
        var wave: Wave = .square
        var delay: Double = 0
        var t: Double = 0
        var dur: Double = 0.1
        var f0: Double = 440
        var f1: Double = 440
        var vol: Double = 0.2
        var attack: Double = 0.002
        var curve: Double = 1
        var duty: Double = 0.5
        var phase: Double = 0
        var lfsr: UInt16 = 0x4000
        var noiseOut: Double = 1
        var pan: Double = 0
        var vib: Double = 0
        var vibRate: Double = 0
        var lp: Double = 0
        var lpCoef: Double = 0.6
    }

    var masterMuted = false
    var trappedOn = false
    var musicVolume: Double = 0.5

    private let engine = AVAudioEngine()
    private var source: AVAudioSourceNode!
    private let reverb = AVAudioUnitReverb()
    private let lock = OSAllocatedUnfairLock()
    private var pending: [Voice] = []
    private var voices = [Voice](repeating: Voice(), count: 32)
    private let sampleRate: Double = 48_000

    private var trappedPhase = 0.0
    private var trappedLfo = 0.0
    private var trappedLevel = 0.0

    private var song: Song?
    private var songStep = 0
    private var stepClock = 0.0
    private var songLoop = true
    private var pendingSong: (Song?, Bool)?
    private var musicVoices = [MusicVoice](repeating: MusicVoice(), count: 4)

    private(set) var running = false

    init() {
        let fmt = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        source = AVAudioSourceNode(format: fmt) { [unowned self] _, _, frameCount, abl -> OSStatus in
            self.render(frames: Int(frameCount), abl: abl)
            return noErr
        }
        engine.attach(source)
        engine.attach(reverb)
        reverb.loadFactoryPreset(.mediumHall)
        reverb.wetDryMix = 14
        engine.connect(source, to: reverb, format: fmt)
        engine.connect(reverb, to: engine.mainMixerNode, format: fmt)
        engine.mainMixerNode.outputVolume = 0.9
    }

    func start() {
        guard !running else { return }
        do {
            try engine.start()
            running = true
        } catch {
            NSLog("Monsters: audio unavailable: \(error)")
        }
    }

    func play(_ v: Voice) {
        guard !masterMuted else { return }
        lock.withLock {
            if pending.count < 64 { pending.append(v) }
        }
    }

    func startSong(_ s: Song?, loop: Bool) {
        lock.withLock { pendingSong = (s, loop) }
    }

    // MARK: - Game SFX

    func footstep() {
        play(Voice(active: true, wave: .square, dur: 0.036, f0: 145, f1: 98, vol: 0.06, curve: 1.5, duty: 0.5, lpCoef: 0.25))
    }

    func ladderStep() {
        play(Voice(active: true, wave: .square, dur: 0.036, f0: 360, f1: 460, vol: 0.06, curve: 1.3, duty: 0.25, lpCoef: 0.4))
    }

    func digTick(pan: Double) {
        play(Voice(active: true, wave: .noise, dur: 0.06, f0: 3600, f1: 1200, vol: 0.13, curve: 1.4, pan: pan, lpCoef: 0.35))
    }

    func holeOpened(pan: Double) {
        play(Voice(active: true, wave: .square, dur: 0.095, f0: 420, f1: 680, vol: 0.14, curve: 1.2, duty: 0.25, pan: pan, lpCoef: 0.45))
    }

    func fillTick(pan: Double) {
        play(Voice(active: true, wave: .square, dur: 0.065, f0: 240, f1: 140, vol: 0.13, curve: 1.4, duty: 0.5, pan: pan, lpCoef: 0.3))
    }

    /// A dull clunk: the spade found nothing it could dig or fill.
    func actionRefused(pan: Double) {
        play(Voice(active: true, wave: .square, dur: 0.09, f0: 120, f1: 70, vol: 0.17, curve: 1.3, duty: 0.5, pan: pan, lpCoef: 0.12))
    }

    func monsterTrapped(pan: Double) {
        play(Voice(active: true, wave: .square, dur: 0.16, f0: 560, f1: 320, vol: 0.16, curve: 1.2, duty: 0.25, pan: pan, lpCoef: 0.45))
    }

    func monsterFall(floors: Int, pan: Double) {
        let f0 = max(320.0, 740.0 - Double(floors - 1) * 110.0)
        play(Voice(active: true, wave: .square, dur: 0.28, f0: f0, f1: 150, vol: 0.16, curve: 1.0, duty: 0.5, pan: pan, lpCoef: 0.35))
    }

    func monsterKilled(points: Int, pan: Double) {
        let boost = points >= 600 ? 1.25 : 1.0
        play(Voice(active: true, wave: .noise, dur: 0.22, f0: 3400, f1: 360, vol: 0.24, curve: 1.6, pan: pan, lpCoef: 0.35))
        play(Voice(active: true, wave: .square, delay: 0.04, dur: 0.09, f0: 523.25 * boost, f1: 783.99 * boost,
                   vol: 0.14, duty: 0.25, pan: pan, lpCoef: 0.5))
        play(Voice(active: true, wave: .square, delay: 0.12, dur: 0.12, f0: 783.99 * boost, f1: 1046.5 * boost,
                   vol: 0.14, duty: 0.25, pan: pan, lpCoef: 0.5))
    }

    func monsterStunned(pan: Double) {
        play(Voice(active: true, wave: .square, dur: 0.18, f0: 190, f1: 340, vol: 0.14, duty: 0.5, pan: pan, vib: 0.04, vibRate: 16, lpCoef: 0.35))
    }

    func lowOxygenBeep() {
        play(Voice(active: true, wave: .triangle, dur: 0.08, f0: 520, f1: 520, vol: 0.13, lpCoef: 0.28))
    }

    func playerDeath(pan: Double) {
        play(Voice(active: true, wave: .noise, dur: 0.65, f0: 2400, f1: 180, vol: 0.28, curve: 1.5, pan: pan, lpCoef: 0.30))
        for (i, f) in [220.0, 196.0, 174.61, 146.83, 110.0].enumerated() {
            play(Voice(active: true, wave: .triangle, delay: Double(i) * 0.11, dur: 0.15, f0: f, f1: f * 0.85,
                       vol: 0.18, pan: pan, lpCoef: 0.24))
        }
    }

    func levelStart() {
        for (i, f) in [220.0, 261.63, 329.63, 440.0].enumerated() {
            play(Voice(active: true, wave: .triangle, delay: Double(i) * 0.09, dur: i == 3 ? 0.22 : 0.09,
                       f0: f, f1: f, vol: 0.17, lpCoef: 0.26))
        }
    }

    func oxygenTick(step: Int) {
        let f = min(780.0, 260.0 + Double(step) * 14.0)
        play(Voice(active: true, wave: .triangle, dur: 0.036, f0: f, f1: f, vol: 0.12, lpCoef: 0.28))
    }

    func extraLife() {
        for (i, f) in [261.63, 329.63, 392.0, 523.25, 392.0, 523.25].enumerated() {
            play(Voice(active: true, wave: .triangle, delay: Double(i) * 0.085, dur: i == 5 ? 0.24 : 0.09,
                       f0: f, f1: f, vol: 0.18, lpCoef: 0.28))
        }
    }

    func menuMove() {
        play(Voice(active: true, wave: .square, dur: 0.04, f0: 1050, f1: 1050, vol: 0.08, duty: 0.25, lpCoef: 0.5))
    }

    func menuSelect() {
        play(Voice(active: true, wave: .square, dur: 0.05, f0: 880, f1: 880, vol: 0.10, duty: 0.25, lpCoef: 0.5))
        play(Voice(active: true, wave: .square, delay: 0.05, dur: 0.09, f0: 1320, f1: 1320, vol: 0.10, duty: 0.25, lpCoef: 0.5))
    }

    // MARK: - Audio Render Thread

    private func render(frames: Int, abl: UnsafeMutablePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(abl)
        guard buffers.count >= 2,
              let l = buffers[0].mData?.assumingMemoryBound(to: Float.self),
              let r = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return }

        lock.withLock {
            for v in pending {
                if let i = voices.firstIndex(where: { !$0.active }) { voices[i] = v }
            }
            pending.removeAll(keepingCapacity: true)
            if let ps = pendingSong {
                song = ps.0
                songLoop = ps.1
                songStep = 0
                stepClock = 0
                for i in musicVoices.indices { musicVoices[i].gate = false }
                pendingSong = nil
            }
        }

        let dt = 1.0 / sampleRate
        let muted = masterMuted
        let trapTarget = (!muted && trappedOn) ? 1.0 : 0.0
        let musicVol = muted ? 0 : musicVolume

        for n in 0..<frames {
            var outL = 0.0, outR = 0.0

            for i in voices.indices where voices[i].active {
                var v = voices[i]
                if v.delay > 0 { v.delay -= dt; voices[i] = v; continue }
                let x = v.t / v.dur
                if x >= 1 { v.active = false; voices[i] = v; continue }

                var f = v.f0 * pow(v.f1 / v.f0, x)
                if v.vib > 0 { f *= 1 + v.vib * sin(v.t * v.vibRate * 2 * .pi) }
                var s: Double
                switch v.wave {
                case .square:
                    v.phase += f * dt
                    if v.phase >= 1 { v.phase -= 1 }
                    s = polyBlepSquare(phase: v.phase, inc: f * dt, duty: v.duty)
                case .triangle:
                    v.phase += f * dt
                    if v.phase >= 1 { v.phase -= 1 }
                    let tri = 1.0 - 4.0 * abs(v.phase - 0.5)
                    s = tri * 0.75 + sin(v.phase * 2.0 * .pi) * 0.25
                case .sine:
                    v.phase += f * dt
                    if v.phase >= 1 { v.phase -= 1 }
                    s = sin(v.phase * 2.0 * .pi)
                case .noise, .periodic:
                    v.phase += f * dt
                    while v.phase >= 1 {
                        v.phase -= 1
                        let fb: UInt16 = v.wave == .noise ? ((v.lfsr ^ (v.lfsr >> 1)) & 1) : (v.lfsr & 1)
                        v.lfsr = (v.lfsr >> 1) | (fb << 14)
                        if v.wave == .periodic && v.lfsr == 0 { v.lfsr = 0x4000 }
                        v.noiseOut = (v.lfsr & 1) == 1 ? 1 : -1
                    }
                    s = v.noiseOut
                }
                v.lp += (s - v.lp) * v.lpCoef
                let env = min(1, v.t / v.attack) * pow(1 - x, v.curve)
                let amp = v.lp * env * v.vol
                outL += amp * (1 - max(0, v.pan))
                outR += amp * (1 + min(0, v.pan))
                v.t += dt
                voices[i] = v
            }

            // Trapped-monster alert warble (warm octave-lower pulse)
            trappedLevel += (trapTarget - trappedLevel) * 0.002
            if trappedLevel > 0.001 {
                trappedLfo += 8.0 * dt
                let f = 240 + 65 * sin(trappedLfo * 2 * .pi)
                trappedPhase += f * dt
                let ph = trappedPhase - floor(trappedPhase)
                let tri = 1.0 - 4.0 * abs(ph - 0.5)
                let s = (tri * 0.7 + sin(ph * 2 * .pi) * 0.3) * 0.065 * trappedLevel
                outL += s; outR += s
            }

            if let song {
                stepClock += dt
                if stepClock >= song.stepDuration {
                    stepClock -= song.stepDuration
                    advanceSong(song)
                }
                for i in musicVoices.indices {
                    let s = musicVoices[i].sample(dt: dt) * musicVol
                    outL += s * (1 - max(0, musicVoices[i].pan))
                    outR += s * (1 + min(0, musicVoices[i].pan))
                }
            }

            l[n] = Float(tanh(outL * 1.1))
            r[n] = Float(tanh(outR * 1.1))
        }
    }

    private func advanceSong(_ s: Song) {
        songStep += 1
        if songStep >= s.length {
            if songLoop { songStep = 0 } else { song = nil; for i in musicVoices.indices { musicVoices[i].gate = false }; return }
        }
        for (ch, track) in s.tracks.enumerated() where ch < musicVoices.count {
            let note = track[songStep % track.count]
            if note > 0 { musicVoices[ch].trigger(midi: note, config: s.voices[ch]) }
            else if note == 0 { musicVoices[ch].gate = false }
        }
    }

    @inline(__always)
    private func polyBlepSquare(phase: Double, inc: Double, duty: Double) -> Double {
        var v = phase < duty ? 1.0 : -1.0
        v += polyBlep(phase, inc)
        var p2 = phase - duty
        if p2 < 0 { p2 += 1 }
        v -= polyBlep(p2, inc)
        return v
    }

    @inline(__always)
    private func polyBlep(_ t: Double, _ dt: Double) -> Double {
        if t < dt { let x = t / dt; return x + x - x * x - 1 }
        if t > 1 - dt { let x = (t - 1) / dt; return x * x + x + x + 1 }
        return 0
    }
}

struct VoiceConfig {
    var wave: AudioEngine.Wave
    var duty: Double
    var volume: Double
    var decay: Double
    var sustain: Double
    var release: Double
    var pan: Double
    var vibrato: Double = 0
    var lpCoef: Double = 0.20
}

struct MusicVoice {
    var gate = false
    var freq = 440.0
    var phase = 0.0
    var level = 0.0
    var t = 0.0
    var cfg = VoiceConfig(wave: .square, duty: 0.5, volume: 0, decay: 0.1, sustain: 0.5, release: 0.1, pan: 0)
    var lfsr: UInt16 = 0x4000
    var out = 1.0
    var lp = 0.0
    var pan: Double { cfg.pan }

    mutating func trigger(midi: Int, config: VoiceConfig) {
        cfg = config
        freq = 440 * pow(2, Double(midi - 69) / 12)
        gate = true
        t = 0
    }

    mutating func sample(dt: Double) -> Double {
        if gate {
            let target = t < cfg.decay ? 1 - (1 - cfg.sustain) * (t / cfg.decay) : cfg.sustain
            level += (target - level) * 0.02
        } else {
            level -= level * min(1, dt / max(0.005, cfg.release) * 4)
        }
        t += dt
        if level < 0.0005 { return 0 }
        var f = freq
        if cfg.vibrato > 0 && t > 0.15 { f *= 1 + cfg.vibrato * sin(t * 2 * .pi * 5.5) }
        phase += f * dt
        var s: Double
        switch cfg.wave {
        case .square:
            if phase >= 1 { phase -= floor(phase) }
            var v = phase < cfg.duty ? 1.0 : -1.0
            let inc = f * dt
            func blep(_ t: Double) -> Double {
                if t < inc { let x = t / inc; return x + x - x * x - 1 }
                if t > 1 - inc { let x = (t - 1) / inc; return x * x + x + x + 1 }
                return 0
            }
            v += blep(phase)
            var p2 = phase - cfg.duty
            if p2 < 0 { p2 += 1 }
            v -= blep(p2)
            s = v
        case .triangle:
            if phase >= 1 { phase -= floor(phase) }
            let tri = 1.0 - 4.0 * abs(phase - 0.5)
            s = tri * 0.75 + sin(phase * 2.0 * .pi) * 0.25
        case .sine:
            if phase >= 1 { phase -= floor(phase) }
            s = sin(phase * 2.0 * .pi)
        case .noise, .periodic:
            while phase >= 1 {
                phase -= 1
                let fb = (lfsr ^ (lfsr >> 1)) & 1
                lfsr = (lfsr >> 1) | (fb << 14)
                out = (lfsr & 1) == 1 ? 1 : -1
            }
            s = out
        }
        lp += (s - lp) * cfg.lpCoef
        return lp * level * cfg.volume
    }
}

struct Song {
    var stepDuration: Double
    var tracks: [[Int]]
    var voices: [VoiceConfig]
    var length: Int { tracks.map(\.count).max() ?? 0 }

    static func parse(_ text: String) -> [Int] {
        text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "|" }).map { tok -> Int in
            if tok == "-" { return -1 }
            if tok == "." { return 0 }
            if tok == "x" { return 100 }
            return midi(String(tok))
        }
    }

    static func midi(_ s: String) -> Int {
        let names: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
        var chars = Array(s)
        guard let base = names[chars.removeFirst()] else { return 0 }
        var semis = base
        if let c = chars.first, c == "#" { semis += 1; chars.removeFirst() } else if let c = chars.first, c == "b" { semis -= 1; chars.removeFirst() }
        let octave = Int(String(chars)) ?? 4
        return (octave + 1) * 12 + semis
    }

    /// Original moody A-Dorian / A-minor orbital synth theme for MONSTERS (warm octave-lower voices).
    static let title: Song = {
        let lead = """
        A3 - C4 - D4 - - - | E4 - D4 - C4 - A3 - | G3 - A3 - B3 - D4 - | C4 - B3 - A3 - . . |
        A3 - C4 - F#4 - E4 - | D4 - C4 - B3 - G3 - | F3 - G3 - A3 - C4 - | B3 - - - E4 - . . |
        E4 - D4 C4 D4 - A3 - | C4 - B3 A3 G3 - E3 - | F3 - G3 A3 B3 - G#3 - | A3 - - - . . . .
        """
        let counter = """
        . E3 A3 . D3 A3 F#3 . | E3 G3 . . C3 E3 . . | D3 G3 . . B2 G3 . . | C3 E3 B2 . A2 . . . |
        . E3 A3 . D3 A3 F#3 . | B2 G3 . . G2 D3 . . | F2 C3 . . A2 F3 . . | E3 G#3 B3 . E3 . . . |
        . E3 A3 . D3 F#3 A3 . | C3 E3 . . G2 B2 E3 . | F2 A2 D3 . E3 G#3 B2 . | A2 . E3 . A2 . . .
        """
        let bass = """
        A1 . E2 . A2 . E2 . | C2 . G2 . A1 . E2 . | G1 . D2 . G2 . D2 . | C2 . G1 . A1 . E2 . |
        A1 . E2 . D2 . A2 . | G1 . D2 . G2 . D2 . | F1 . C2 . F2 . C2 . | E1 . B1 . E2 . . . |
        A1 . E2 . D2 . A1 . | C2 . G2 . E1 . B1 . | D2 . A2 . E2 . B1 . | A1 . E2 . A1 . . .
        """
        let drums = String(repeating: "x . . . x . x . | ", count: 12)
        return Song(
            stepDuration: 60.0 / 116.0 / 2.0,
            tracks: [parse(lead), parse(counter), parse(bass), parse(drums).map { $0 == 100 ? 84 : $0 }],
            voices: [
                VoiceConfig(wave: .triangle, duty: 0.5, volume: 0.22, decay: 0.26, sustain: 0.58, release: 0.14, pan: -0.1, vibrato: 0.004, lpCoef: 0.16),
                VoiceConfig(wave: .sine, duty: 0.5, volume: 0.12, decay: 0.16, sustain: 0.42, release: 0.10, pan: 0.18, lpCoef: 0.15),
                VoiceConfig(wave: .sine, duty: 0.5, volume: 0.22, decay: 0.14, sustain: 0.50, release: 0.08, pan: -0.05, lpCoef: 0.14),
                VoiceConfig(wave: .noise, duty: 0.5, volume: 0.045, decay: 0.035, sustain: 0.0, release: 0.02, pan: 0, lpCoef: 0.18)
            ])
    }()

    static let gameOver: Song = {
        let lead = "E4 - - D4 - - C4 - - B3 - - A3 - - - . . . ."
        let bass = "A1 - - - - - E1 - - - - - A1 - - - . . . ."
        return Song(
            stepDuration: 60.0 / 104.0 / 2.0,
            tracks: [parse(lead), parse(bass)],
            voices: [
                VoiceConfig(wave: .triangle, duty: 0.5, volume: 0.20, decay: 0.30, sustain: 0.55, release: 0.22, pan: 0, lpCoef: 0.16),
                VoiceConfig(wave: .sine, duty: 0.5, volume: 0.19, decay: 0.22, sustain: 0.45, release: 0.22, pan: 0, lpCoef: 0.14)
            ])
    }()
}
