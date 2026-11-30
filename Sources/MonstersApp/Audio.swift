import AVFoundation
import Foundation
import os

/// Real-time 48 kHz chip synthesiser: polyBLEP square and LFSR-noise voices with hall reverb.
final class AudioEngine {
    enum Wave: UInt8 { case square, noise, periodic }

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
        play(Voice(active: true, wave: .square, dur: 0.075, f0: 880, f1: 880, vol: 0.11, duty: 0.25, lpCoef: 0.45))
    }

    func playerDeath(pan: Double) {
        play(Voice(active: true, wave: .noise, dur: 0.65, f0: 2400, f1: 180, vol: 0.28, curve: 1.5, pan: pan, lpCoef: 0.35))
        for (i, f) in [440.0, 392.0, 349.23, 293.66, 220.0].enumerated() {
            play(Voice(active: true, wave: .square, delay: Double(i) * 0.11, dur: 0.14, f0: f, f1: f * 0.85,
                       vol: 0.14, duty: 0.5, pan: pan, lpCoef: 0.45))
        }
    }

    func levelStart() {
        for (i, f) in [392.0, 523.25, 659.25, 783.99].enumerated() {
            play(Voice(active: true, wave: .square, delay: Double(i) * 0.09, dur: i == 3 ? 0.20 : 0.085,
                       f0: f, f1: f, vol: 0.13, duty: 0.25, lpCoef: 0.5))
        }
    }

    func oxygenTick(step: Int) {
        let f = min(1320.0, 460.0 + Double(step) * 26.0)
        play(Voice(active: true, wave: .square, dur: 0.036, f0: f, f1: f, vol: 0.09, duty: 0.25, lpCoef: 0.5))
    }

    func extraLife() {
        for (i, f) in [523.25, 659.25, 783.99, 1046.5, 783.99, 1046.5].enumerated() {
            play(Voice(active: true, wave: .square, delay: Double(i) * 0.085, dur: i == 5 ? 0.22 : 0.085,
                       f0: f, f1: f, vol: 0.14, duty: 0.25, lpCoef: 0.55))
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

            // Frantic trapped-monster warble
            trappedLevel += (trapTarget - trappedLevel) * 0.002
            if trappedLevel > 0.001 {
                trappedLfo += 9.5 * dt
                let f = 380 + 130 * sin(trappedLfo * 2 * .pi)
                trappedPhase += f * dt
                let ph = trappedPhase - floor(trappedPhase)
                let s = polyBlepSquare(phase: ph, inc: f * dt, duty: 0.25) * 0.055 * trappedLevel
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
        if cfg.wave == .square {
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
        } else {
            while phase >= 1 {
                phase -= 1
                let fb = (lfsr ^ (lfsr >> 1)) & 1
                lfsr = (lfsr >> 1) | (fb << 14)
                out = (lfsr & 1) == 1 ? 1 : -1
            }
            s = out
        }
        lp += (s - lp) * 0.55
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

    /// Original driving sci-fi arcade theme for MONSTERS.
    static let title: Song = {
        let lead = """
        E5 - B4 - C5 - D5 - | E5 - - - B4 - G4 - | A4 - B4 - C5 - E5 - | D5 - - - B4 - . . |
        E5 - F#5 - G5 - E5 - | D5 - E5 - F#5 - D5 - | C5 - D5 - E5 - C5 - | B4 - - - . . . . |
        G5 - F#5 E5 D5 - B4 - | C5 - D5 E5 B4 - G4 - | A4 - B4 C5 D5 - B4 - | E5 - - - . . . .
        """
        let bass = """
        E2 . E3 . B2 . E3 . | E2 . E3 . G2 . B2 . | A2 . E3 . A2 . C3 . | G2 . D3 . G2 . B2 . |
        E2 . B2 . E3 . B2 . | D2 . A2 . D3 . A2 . | C2 . G2 . C3 . G2 . | B1 . F#2 . B2 . . . |
        G2 . D3 . B2 . G2 . | C2 . G2 . G2 . D3 . | A2 . E3 . B2 . F#2 . | E2 . B2 . E2 . . .
        """
        let drums = String(repeating: "x . . x . . x . | ", count: 12)
        return Song(
            stepDuration: 60.0 / 138.0 / 2.0,
            tracks: [parse(lead), parse(bass), parse(drums).map { $0 == 100 ? 96 : $0 }],
            voices: [
                VoiceConfig(wave: .square, duty: 0.25, volume: 0.13, decay: 0.22, sustain: 0.55, release: 0.08, pan: -0.1, vibrato: 0.006),
                VoiceConfig(wave: .square, duty: 0.5, volume: 0.12, decay: 0.10, sustain: 0.4, release: 0.04, pan: 0.1),
                VoiceConfig(wave: .noise, duty: 0.5, volume: 0.075, decay: 0.04, sustain: 0.0, release: 0.02, pan: 0)
            ])
    }()

    static let gameOver: Song = {
        let lead = "B4 - - G4 - - A4 - - F#4 - - E4 - - - . . . ."
        let bass = "E2 - - - - - B1 - - - - - E2 - - - . . . ."
        return Song(
            stepDuration: 60.0 / 112.0 / 2.0,
            tracks: [parse(lead), parse(bass)],
            voices: [
                VoiceConfig(wave: .square, duty: 0.5, volume: 0.14, decay: 0.28, sustain: 0.5, release: 0.18, pan: 0),
                VoiceConfig(wave: .square, duty: 0.25, volume: 0.12, decay: 0.2, sustain: 0.45, release: 0.18, pan: 0)
            ])
    }()
}
