// Metal shader source, compiled at launch.
let shaderSource = #"""
#include <metal_stdlib>
using namespace metal;

struct FSOut {
    float4 position [[position]];
    float2 uv;
};

vertex FSOut fullscreenVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    FSOut o;
    o.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = float2(p.x, 1.0 - p.y);
    return o;
}

// ---------------------------------------------------------------- noise

float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

float vnoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float a = hash21(i);
    float b = hash21(i + float2(1, 0));
    float c = hash21(i + float2(0, 1));
    float d = hash21(i + float2(1, 1));
    float2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(float2 p) {
    float v = 0.0;
    float a = 0.5;
    for (int i = 0; i < 5; i++) {
        v += a * vnoise(p);
        p = p * 2.03 + float2(17.1, 9.7);
        a *= 0.5;
    }
    return v;
}

// ---------------------------------------------------------------- orbital mining station backdrop

struct TerrainU {
    float4 cam;        // xy centre, zw view size in world units
    float4 params;     // x time, y unused, z world units per pixel, w seed
    float4 level;      // xy arena size (720, 768), z level index, w low-oxygen pulse (0..1)
    float4 rockA;      // hull plating tint
    float4 rockB;      // girder / structural rib accent
    float4 rockC;      // reactor / ember tint
    float4 edge;       // arena rail accent
    float4 skyTop;     // deep space zenith
    float4 skyBottom;  // horizon nebula glow
    float4 cave;       // side panel colour
    float4 planet;     // ringed gas-giant tint
    float4 lightPos[6];
    float4 lightCol[6];
};

fragment float4 terrainFragment(FSOut in [[stage_in]],
                                constant TerrainU& u [[buffer(0)]],
                                texture2d<float> sdfTex [[texture(0)]],
                                sampler s [[sampler(0)]]) {
    float2 w = float2(u.cam.x + (in.uv.x - 0.5) * u.cam.z, u.cam.y + (0.5 - in.uv.y) * u.cam.w);
    float t = u.params.x;
    float2 arena = u.level.xy;
    float2 normP = w / arena;
    bool isRetro = u.params.y > 0.5;
    float3 col;

    if (isRetro) {
        // Pure jet-black 1982 BBC Micro / arcade playfield without distracting backdrop art.
        col = float3(0.0);
    } else {
        // 1. Deep cosmos gradient + cosmic nebula cloud
        float skyH = clamp(normP.y, 0.0, 1.0);
        float neb = fbm(w * 0.0045 + float2(t * 0.01, -t * 0.005) + u.params.w);
        col = mix(u.skyBottom.rgb, u.skyTop.rgb, pow(skyH, 0.78));
        col += u.planet.rgb * pow(neb, 1.6) * 0.24;

        // 2. Crisp starfield seen through orbital hull bay
        float2 starCell = floor(w / 17.0);
        float sh = hash21(starCell + 13.7);
        if (sh < 0.024) {
            float2 so = float2(hash21(starCell + 2.1), hash21(starCell + 6.9)) * 0.7 + 0.15;
            float sd = length(fract(w / 17.0) - so);
            float tw = 0.55 + 0.45 * sin(t * (2.2 + sh * 22.0) + sh * 35.0);
            col += float3(0.85, 0.94, 1.0) * smoothstep(0.11, 0.0, sd) * tw * 0.85;
        }

        // 3. Crescent ringed gas-giant planet anchored at upper-right outside the orbital deck
        float2 pc = float2(525.0, 560.0);
        float2 dp = w - pc;
        float pr = 116.0;
        float pd = length(dp);
        // Ring plane tilted slightly
        float ang = -0.34;
        float ca = cos(ang), sa = sin(ang);
        float2 rp = float2(dp.x * ca - dp.y * sa, dp.x * sa + dp.y * ca);
        float ringDist = length(float2(rp.x, rp.y * 3.4));
        bool inFrontRing = rp.y < 0.0;
        if (ringDist > pr * 1.24 && ringDist < pr * 2.18 && (inFrontRing || pd > pr)) {
            float band = sin((ringDist - pr * 1.24) * 0.25) * 0.5 + 0.5;
            float ringMask = smoothstep(pr * 1.24, pr * 1.32, ringDist) * smoothstep(pr * 2.18, pr * 2.02, ringDist);
            float shadow = smoothstep(-0.2, 0.5, dot(normalize(dp), float2(-0.6, 0.7)));
            col = mix(col, u.planet.rgb * (0.35 + 0.45 * band) * (0.35 + 0.65 * shadow), ringMask * 0.52);
        }
        if (pd < pr) {
            float3 n = float3(dp / pr, sqrt(max(0.0, 1.0 - dot(dp / pr, dp / pr))));
            float sun = clamp(dot(n, normalize(float3(-0.65, 0.55, 0.52))), 0.0, 1.0);
            float limb = pow(1.0 - n.z, 2.2);
            float bands = fbm(float2(rp.y * 0.045, rp.x * 0.008));
            float3 pCol = u.planet.rgb * (0.45 + 0.55 * bands) * (0.08 + 0.92 * pow(sun, 0.75));
            pCol += u.edge.rgb * limb * sun * 0.45;
            col = mix(col, pCol, smoothstep(pr, pr - 2.0, pd));
        }

        // 4. Orbital station interior stanchions, skylight shafts & lower reactor glow
        float colSpacing = 144.0;
        float sx = abs(fract(w.x / colSpacing + 0.5) - 0.5) * colSpacing;
        if (sx < 11.0) {
            float beam = smoothstep(11.0, 7.0, sx);
            float flange = smoothstep(11.0, 8.5, sx) - smoothstep(7.5, 5.5, sx);
            col = mix(col, u.rockA.rgb * 0.7, beam * 0.58);
            col += u.rockB.rgb * flange * 0.16;
        }

        // Overhead skylight beams
        for (int b = 0; b < 2; b++) {
            float bx = b == 0 ? 185.0 : 510.0;
            float2 rel = float2(w.x - bx + (768.0 - w.y) * 0.18, 768.0 - w.y);
            float shaft = smoothstep(55.0 + rel.y * 0.08, 0.0, abs(rel.x)) * smoothstep(700.0, 60.0, rel.y);
            col += u.edge.rgb * shaft * 0.10;
        }

        // Reactor heat pit glow below floor 5
        float reactor = exp(-max(0.0, w.y) / 115.0) * (0.85 + 0.15 * sin(t * 4.5 + w.x * 0.03));
        col += u.rockC.rgb * reactor * 0.34;

        // Drifting welding sparks / dust specks
        float2 sp = float2(w.x + sin(t * 0.6 + w.y * 0.02) * 12.0, w.y - t * 14.0) / 28.0;
        float2 sc = floor(sp);
        float eh = hash21(sc + 29.3);
        if (eh < 0.015) {
            float2 eo = float2(hash21(sc + 3.0), hash21(sc + 8.0)) * 0.8 + 0.1;
            float ed = length(fract(sp) - eo);
            float tw = 0.4 + 0.6 * sin(t * (2.5 + eh * 12.0) + eh * 20.0);
            col += u.rockC.rgb * smoothstep(0.10, 0.0, ed) * tw * 1.25;
        }

        // 5. Dynamic point lights (Hero suit lamp, molten plasma cuts, trapped glows, crush explosions)
        float3 lit = float3(0);
        for (int i = 0; i < 6; i++) {
            float4 lp = u.lightPos[i];
            if (lp.w <= 0.0) { continue; }
            float dist = length(lp.xy - w);
            if (dist > lp.z) { continue; }
            float att = 1.0 - dist / lp.z;
            lit += u.lightCol[i].rgb * lp.w * att * att;
        }
        col += col * lit * 2.0 + lit * 0.05;
    }

    // Low-oxygen perimeter alarm pulse
    float o2Warn = smoothstep(180.0, 0.0, min(w.x, arena.x - w.x)) * u.level.w * (0.5 + 0.5 * sin(t * 10.0));
    col += float3(0.85, 0.06, 0.08) * o2Warn * 0.22;

    // 6. Side HUD hull panels + glowing frame rail
    float outside = max(max(-w.x, w.x - arena.x), max(-w.y, w.y - arena.y));
    if (outside > 0.0) {
        float3 panel = u.cave.rgb * (0.78 + 0.22 * fbm(w * 0.018));
        float2 g = fract(w / 36.0);
        panel += u.edge.rgb * 0.038 * (step(g.x, 0.03) + step(g.y, 0.03));
        col = mix(col * 0.25, panel, smoothstep(0.0, 6.0, outside));
    }
    float rail = exp(-abs(outside) / 1.3) * 0.8 + exp(-abs(outside) / 6.5) * 0.05;
    col += u.edge.rgb * rail;

    return float4(col, 1.0);
}

// ---------------------------------------------------------------- sprites

struct SpriteInst {
    float4 posSize;
    float4 uv;
    float4 color;
    float4 extra;
};

struct SpriteU {
    float4 xform;
};

struct SVOut {
    float4 position [[position]];
    float2 uv;
    float4 color;
};

vertex SVOut spriteVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                          const device SpriteInst* inst [[buffer(0)]],
                          constant SpriteU& u [[buffer(1)]]) {
    SpriteInst s = inst[iid];
    float2 corner = float2(vid & 1, vid >> 1);
    float2 local = (corner - 0.5) * s.posSize.zw;
    float c = cos(s.extra.x), sn = sin(s.extra.x);
    float2 p = float2(local.x * c - local.y * sn, local.x * sn + local.y * c) + s.posSize.xy;
    SVOut o;
    o.position = float4((p.x - u.xform.x) * u.xform.z, (p.y - u.xform.y) * u.xform.w, 0.0, 1.0);
    o.uv = float2(mix(s.uv.x, s.uv.z, corner.x), mix(s.uv.w, s.uv.y, corner.y));
    o.color = s.color;
    return o;
}

fragment float4 spriteFragment(SVOut in [[stage_in]], texture2d<float> tex [[texture(0)]], sampler s [[sampler(0)]]) {
    return tex.sample(s, in.uv) * in.color;
}

// ---------------------------------------------------------------- bloom

fragment float4 bloomPrefilter(FSOut in [[stage_in]], texture2d<float> src [[texture(0)]],
                               sampler s [[sampler(0)]], constant float4& p [[buffer(0)]]) {
    float2 t = p.zw;
    float3 c = src.sample(s, in.uv + t * float2(-0.5, -0.5)).rgb
             + src.sample(s, in.uv + t * float2(0.5, -0.5)).rgb
             + src.sample(s, in.uv + t * float2(-0.5, 0.5)).rgb
             + src.sample(s, in.uv + t * float2(0.5, 0.5)).rgb;
    c *= 0.25;
    float br = max(c.r, max(c.g, c.b));
    float knee = p.y;
    float soft = clamp(br - p.x + knee, 0.0, 2.0 * knee);
    soft = soft * soft / (4.0 * knee + 1e-4);
    float contrib = max(soft, br - p.x) / max(br, 1e-4);
    return float4(min(c * contrib, float3(60.0)), 1.0);
}

fragment float4 bloomDown(FSOut in [[stage_in]], texture2d<float> src [[texture(0)]],
                          sampler s [[sampler(0)]], constant float4& p [[buffer(0)]]) {
    float2 t = p.zw;
    float3 a = src.sample(s, in.uv + t * float2(-1, -1)).rgb;
    float3 b = src.sample(s, in.uv + t * float2(1, -1)).rgb;
    float3 c = src.sample(s, in.uv + t * float2(-1, 1)).rgb;
    float3 d = src.sample(s, in.uv + t * float2(1, 1)).rgb;
    float3 e = src.sample(s, in.uv).rgb;
    return float4((a + b + c + d) * 0.125 + e * 0.5, 1.0);
}

fragment float4 bloomUp(FSOut in [[stage_in]], texture2d<float> src [[texture(0)]],
                        sampler s [[sampler(0)]], constant float4& p [[buffer(0)]]) {
    float2 t = p.zw * p.x;
    float3 c = src.sample(s, in.uv).rgb * 4.0;
    c += (src.sample(s, in.uv + t * float2(-1, 0)).rgb + src.sample(s, in.uv + t * float2(1, 0)).rgb
        + src.sample(s, in.uv + t * float2(0, -1)).rgb + src.sample(s, in.uv + t * float2(0, 1)).rgb) * 2.0;
    c += src.sample(s, in.uv + t * float2(-1, -1)).rgb + src.sample(s, in.uv + t * float2(1, -1)).rgb
       + src.sample(s, in.uv + t * float2(-1, 1)).rgb + src.sample(s, in.uv + t * float2(1, 1)).rgb;
    return float4(c / 16.0 * p.y, 1.0);
}

// ---------------------------------------------------------------- composite

struct CompU {
    float4 a;
    float4 res;
    float4 flash;
    float4 shake;
};

float3 aces(float3 x) {
    const float a = 2.51, b = 0.03, c = 2.43, d = 0.59, e = 0.14;
    return clamp((x * (a * x + b)) / (x * (c * x + d) + e), 0.0, 1.0);
}

fragment float4 compositeFragment(FSOut in [[stage_in]],
                                  texture2d<float> scene [[texture(0)]],
                                  texture2d<float> bloom [[texture(1)]],
                                  sampler s [[sampler(0)]],
                                  constant CompU& u [[buffer(0)]]) {
    int mode = int(u.a.x + 0.5);
    float2 uv = in.uv;
    float2 res = u.res.xy;
    float t = u.a.z;

    if (mode == 1) {
        float2 cc = uv * 2.0 - 1.0;
        cc *= 1.0 + dot(cc, cc) * float2(0.035, 0.05);
        uv = cc * 0.5 + 0.5;
        if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) { return float4(0, 0, 0, 1); }
    }

    float2 suv = uv;

    float3 col;
    if (mode == 0) {
        float2 dir = (uv - 0.5);
        float ca = 0.0005 * dot(dir, dir) * 4.0;
        col.r = scene.sample(s, uv - dir * ca).r;
        col.g = scene.sample(s, uv).g;
        col.b = scene.sample(s, uv + dir * ca).b;
    } else {
        col = scene.sample(s, suv).rgb;
    }
    if (mode != 2) {
        float3 bl = bloom.sample(s, suv).rgb;
        col += bl * u.a.y;
    }
    col += u.flash.rgb;

    if (mode == 2) {
        col = aces(col * 1.05) * u.a.w;
        return float4(col, 1.0);
    }

    col = aces(col * 1.05);
    float2 v = uv - 0.5;
    col *= 1.0 - dot(v, v) * (mode == 1 ? 0.9 : 0.55);

    if (mode == 1) {
        float line = sin(uv.y * res.y * 3.14159 / 3.0) * 0.5 + 0.5;
        col *= 0.72 + 0.28 * line;
        int m = int(floor(in.position.x)) % 3;
        float3 mask = m == 0 ? float3(1.0, 0.82, 0.82) : (m == 1 ? float3(0.82, 1.0, 0.82) : float3(0.82, 0.82, 1.0));
        col *= mask * 1.12;
    } else {
        float gr = hash21(in.position.xy + fract(t) * 91.0) - 0.5;
        col += gr * 0.016;
    }
    col *= u.a.w;
    return float4(col, 1.0);
}
"""#
