import Foundation
import simd

struct Particle {
    var p: SIMD2<Float>
    var v: SIMD2<Float>
    var life: Float
    var maxLife: Float
    var size0: Float
    var size1: Float
    var c0: RGBA
    var c1: RGBA
    var sprite: Int
    var rot: Float = 0
    var spin: Float = 0
    var drag: Float = 0
    var gravity: Float = 0
    var stretch: Float = 0
}

struct FlashLight {
    var p: SIMD2<Float>
    var color: RGBA
    var intensity: Float
    var radius: Float
    var life: Float
    var maxLife: Float
}

/// Visual-only particles, dynamic lights, shake, and screen flash.
final class Effects {
    static let spriteNames = ["dot", "spark", "smoke", "ring", "flare", "debris0", "debris1", "debris2", "debris3", "bolt"]
    enum S { static let dot = 0, spark = 1, smoke = 2, ring = 3, flare = 4, debris = 5, bolt = 9 }

    var particles: [Particle] = []
    var lights: [FlashLight] = []
    var shake: Float = 0
    var screenFlash = RGBA(0, 0, 0, 0)
    private var rng = SplitMix(seed: 109)

    init() { particles.reserveCapacity(6000) }

    func reset() {
        particles.removeAll(keepingCapacity: true)
        lights.removeAll()
        shake = 0
        screenFlash = .zero
    }

    func r(_ lo: Float, _ hi: Float) -> Float { lo + (hi - lo) * Float(rng.unit()) }

    func add(_ p: Particle) {
        if particles.count < 6000 { particles.append(p) }
    }

    func sparks(at pos: SIMD2<Float>, normal: SIMD2<Float>, count: Int, tint: RGBA, speed: Float = 200) {
        for _ in 0..<count {
            let a = atan2f(normal.y, normal.x) + r(-1.3, 1.3)
            let v = SIMD2(cosf(a), sinf(a)) * r(speed * 0.35, speed)
            let life = r(0.18, 0.48)
            add(Particle(p: pos, v: v, life: life, maxLife: life, size0: r(5, 9), size1: 2,
                         c0: glow(tint, 2.8), c1: glow(tint, 0), sprite: S.spark, drag: 1.8, gravity: 240, stretch: 1))
        }
        add(Particle(p: pos, v: .zero, life: 0.14, maxLife: 0.14, size0: 24, size1: 6, c0: glow(tint, 2.4), c1: glow(tint, 0),
                     sprite: S.dot))
    }

    func explosion(at pos: SIMD2<Float>, size: Float, tint: RGBA, debris: Int = 8, gravity: Float = 320) {
        flash(at: pos, color: tint, intensity: 3.0 * size, radius: 320 * size, life: 0.55 + 0.2 * size)
        shake = max(shake, 8 * size)

        add(Particle(p: pos, v: .zero, life: 0.22, maxLife: 0.22, size0: 76 * size, size1: 130 * size,
                     c0: glow(color(1, 0.96, 0.85), 2.8), c1: glow(tint, 0), sprite: S.flare, rot: r(0, 3)))
        add(Particle(p: pos, v: .zero, life: 0.45, maxLife: 0.45, size0: 18, size1: 180 * size,
                     c0: glow(tint, 1.8), c1: glow(tint, 0), sprite: S.ring))

        for _ in 0..<Int(22 * size) {
            let a = r(0, 6.283)
            let v = SIMD2(cosf(a), sinf(a)) * r(30, 160) * size
            let life = r(0.32, 0.75)
            add(Particle(p: pos, v: v, life: life, maxLife: life, size0: r(12, 24) * size, size1: r(28, 50) * size,
                         c0: glow(tint, 2.4), c1: glow(tint * 0.4, 0), sprite: S.dot, drag: 3))
        }

        for _ in 0..<Int(26 * size) {
            let a = r(0, 6.283)
            let v = SIMD2(cosf(a), sinf(a)) * r(110, 360) * size
            let life = r(0.28, 0.75)
            add(Particle(p: pos, v: v, life: life, maxLife: life, size0: r(7, 13), size1: 2,
                         c0: glow(color(1, 0.86, 0.45), 3), c1: glow(tint, 0), sprite: S.spark,
                         drag: 1.2, gravity: gravity, stretch: 1))
        }

        for _ in 0..<debris {
            let a = r(0.2, 2.94)
            let v = SIMD2(cosf(a), sinf(a)) * r(90, 260)
            let life = r(0.9, 1.8)
            add(Particle(p: pos, v: v, life: life, maxLife: life, size0: r(7, 12), size1: r(6, 10),
                         c0: color(1, 1, 1, 1), c1: color(0.6, 0.7, 0.8, 0), sprite: S.debris + Int(r(0, 3.99)),
                         rot: r(0, 6), spin: r(-12, 12), drag: 0.4, gravity: gravity))
        }
    }

    func flash(at pos: SIMD2<Float>, color c: RGBA, intensity: Float, radius: Float, life: Float) {
        lights.append(FlashLight(p: pos, color: c, intensity: intensity, radius: radius, life: life, maxLife: life))
        if lights.count > 24 { lights.removeFirst(lights.count - 24) }
    }

    func update(dt: Float) {
        shake = max(0, shake - dt * 16)
        screenFlash *= max(0, 1 - dt * 3.8)
        var i = 0
        while i < particles.count {
            var p = particles[i]
            p.life -= dt
            if p.life <= 0 {
                particles.swapAt(i, particles.count - 1)
                particles.removeLast()
                continue
            }
            p.v.y -= p.gravity * dt
            p.v *= max(0, 1 - p.drag * dt)
            p.p += p.v * dt
            p.rot += p.spin * dt
            particles[i] = p
            i += 1
        }
        lights = lights.compactMap { l in
            var l = l
            l.life -= dt
            return l.life > 0 ? l : nil
        }
    }

    func draw(into batch: inout SpriteBatch) {
        for p in particles {
            let t = 1 - p.life / p.maxLife
            let size = p.size0 + (p.size1 - p.size0) * t
            let c = lerp(p.c0, p.c1, t)
            let name = Effects.spriteNames[p.sprite]
            if p.stretch > 0 {
                let speed = simd_length(p.v)
                let len = max(size, speed * 0.032 * p.stretch + size)
                batch.sprite(name, x: p.p.x, y: p.p.y, w: len, h: max(2, size * 0.45), rotation: atan2f(p.v.y, p.v.x), color: c)
            } else {
                batch.sprite(name, x: p.p.x, y: p.p.y, w: size, h: size, rotation: p.rot, color: c)
            }
        }
    }
}
