import Foundation
import simd

public struct LitSpriteVertex {
    public var pos: SIMD2<Float>
    public var uv: SIMD2<Float>
    public var color: SIMD4<Float>
    public var emissiveTint: SIMD4<Float> // rgb = HDR emissive color multiplier, w = +1 normal / -1 flip X normal
    public var params: SIMD4<Float>       // x = lightingWeight (0 unlit, 1 lit), y = emissiveGain, z = specPower, w = metallicBoost

    public init(
        pos: SIMD2<Float>,
        uv: SIMD2<Float>,
        color: SIMD4<Float>,
        emissiveTint: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 1),
        params: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 0)
    ) {
        self.pos = pos
        self.uv = uv
        self.color = color
        self.emissiveTint = emissiveTint
        self.params = params
    }
}

public struct SceneLight {
    public var posRadius: SIMD4<Float>      // xy = world pos (720x768), z = Z height above plane, w = radius
    public var colorIntensity: SIMD4<Float> // rgb = color, w = intensity

    public init(pos: SIMD2<Float>, z: Float = 42.0, radius: Float = 140.0, color: SIMD3<Float>, intensity: Float) {
        self.posRadius = SIMD4<Float>(pos.x, pos.y, z, radius)
        self.colorIntensity = SIMD4<Float>(color.x, color.y, color.z, intensity)
    }
}

public struct SceneFrameUniforms {
    public var ambientSky: SIMD4<Float>       // rgb = top ambient, w = time
    public var ambientGround: SIMD4<Float>    // rgb = bottom bounce/reactor glow, w = shakeX
    public var palettePrimary: SIMD4<Float>   // rgb = girder main hue, w = float(level)
    public var paletteSecondary: SIMD4<Float> // rgb = girder highlight/accent hue, w = oxygenRatio
    public var keyLightDir: SIMD4<Float>      // xyz = normalized dir, w = lowOxygenPulse
    public var keyLightColor: SIMD4<Float>    // rgb = key light color, w = float(lightCount)

    public init(
        ambientSky: SIMD4<Float>,
        ambientGround: SIMD4<Float>,
        palettePrimary: SIMD4<Float>,
        paletteSecondary: SIMD4<Float>,
        keyLightDir: SIMD4<Float>,
        keyLightColor: SIMD4<Float>
    ) {
        self.ambientSky = ambientSky
        self.ambientGround = ambientGround
        self.palettePrimary = palettePrimary
        self.paletteSecondary = paletteSecondary
        self.keyLightDir = keyLightDir
        self.keyLightColor = keyLightColor
    }
}

public struct UIPanelVertex {
    public var pos: SIMD2<Float>
    public var localPos: SIMD2<Float>   // centered coordinates inside panel (-w/2 .. +w/2, -h/2 .. +h/2)
    public var sizeRadius: SIMD4<Float> // x = halfW, y = halfH, z = cornerRadius, w = borderThickness
    public var fillColor: SIMD4<Float>
    public var borderColor: SIMD4<Float>

    public init(
        pos: SIMD2<Float>,
        localPos: SIMD2<Float>,
        sizeRadius: SIMD4<Float>,
        fillColor: SIMD4<Float>,
        borderColor: SIMD4<Float>
    ) {
        self.pos = pos
        self.localPos = localPos
        self.sizeRadius = sizeRadius
        self.fillColor = fillColor
        self.borderColor = borderColor
    }
}

public struct TextVertex {
    public var pos: SIMD2<Float>
    public var uv: SIMD2<Float>
    public var color: SIMD4<Float>

    public init(pos: SIMD2<Float>, uv: SIMD2<Float>, color: SIMD4<Float>) {
        self.pos = pos
        self.uv = uv
        self.color = color
    }
}

public struct BlurUniforms {
    public var texelStep: SIMD2<Float>
    public var threshold: Float
    public var knee: Float

    public init(texelStep: SIMD2<Float>, threshold: Float = 0.85, knee: Float = 0.45) {
        self.texelStep = texelStep
        self.threshold = threshold
        self.knee = knee
    }
}

public struct PostUniforms {
    public var destRect: SIMD4<Float>
    public var paletteTint: SIMD4<Float>
    public var displayMode: Int32
    public var time: Float
    public var flash: Float
    public var bloomStrength: Float

    public init(
        destRect: SIMD4<Float>,
        paletteTint: SIMD4<Float>,
        displayMode: Int32,
        time: Float,
        flash: Float,
        bloomStrength: Float
    ) {
        self.destRect = destRect
        self.paletteTint = paletteTint
        self.displayMode = displayMode
        self.time = time
        self.flash = flash
        self.bloomStrength = bloomStrength
    }
}

public enum MetalShaderSource {
    public static let source = #"""
    #include <metal_stdlib>
    using namespace metal;

    // ------------------------------------------------------------------
    // Shared Structs
    // ------------------------------------------------------------------

    struct LitSpriteVertex {
        float2 pos;
        float2 uv;
        float4 color;
        float4 emissiveTint;
        float4 params;
    };

    struct LitSpriteOut {
        float4 position [[position]];
        float2 worldPos;
        float2 uv;
        float4 color;
        float4 emissiveTint;
        float4 params;
    };

    struct SceneLight {
        float4 posRadius;
        float4 colorIntensity;
    };

    struct SceneFrameUniforms {
        float4 ambientSky;
        float4 ambientGround;
        float4 palettePrimary;
        float4 paletteSecondary;
        float4 keyLightDir;
        float4 keyLightColor;
    };

    struct UIPanelVertex {
        float2 pos;
        float2 localPos;
        float4 sizeRadius;
        float4 fillColor;
        float4 borderColor;
    };

    struct UIPanelOut {
        float4 position [[position]];
        float2 localPos;
        float4 sizeRadius;
        float4 fillColor;
        float4 borderColor;
    };

    struct TextVertex {
        float2 pos;
        float2 uv;
        float4 color;
    };

    struct TextOut {
        float4 position [[position]];
        float2 uv;
        float4 color;
    };

    struct BackdropOut {
        float4 position [[position]];
        float2 uv;
    };

    struct PostOut {
        float4 position [[position]];
        float2 uv;
    };

    struct BlurUniforms {
        float2 texelStep;
        float threshold;
        float knee;
    };

    struct PostUniforms {
        float4 destRect;
        float4 paletteTint;
        int displayMode;
        float time;
        float flash;
        float bloomStrength;
    };

    // ------------------------------------------------------------------
    // Noise Helpers
    // ------------------------------------------------------------------

    static float hash21(float2 p) {
        p = fract(p * float2(123.34, 456.21));
        p += dot(p, p + 45.32);
        return fract(p.x * p.y);
    }

    static float noise2D(float2 p) {
        float2 i = floor(p);
        float2 f = fract(p);
        f = f * f * (3.0 - 2.0 * f);
        float a = hash21(i);
        float b = hash21(i + float2(1.0, 0.0));
        float c = hash21(i + float2(0.0, 1.0));
        float d = hash21(i + float2(1.0, 1.0));
        return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
    }

    static float fbm(float2 p) {
        float v = 0.0;
        float amp = 0.5;
        for (int i = 0; i < 4; i++) {
            v += amp * noise2D(p);
            p = p * 2.04 + float2(17.1, 31.7);
            amp *= 0.5;
        }
        return v;
    }

    // ------------------------------------------------------------------
    // 1. Procedural Multi-Layer Sci-Fi Station Backdrop
    // ------------------------------------------------------------------

    vertex BackdropOut backdropVertex(uint vid [[vertex_id]]) {
        float2 positions[4] = {
            float2(-1.0,  1.0),
            float2(-1.0, -1.0),
            float2( 1.0,  1.0),
            float2( 1.0, -1.0)
        };
        float2 uvs[4] = {
            float2(0.0, 0.0),
            float2(0.0, 1.0),
            float2(1.0, 0.0),
            float2(1.0, 1.0)
        };
        BackdropOut out;
        out.position = float4(positions[vid], 0.0, 1.0);
        out.uv = uvs[vid];
        return out;
    }

    fragment float4 backdropFragment(BackdropOut in [[stage_in]],
                                     constant SceneFrameUniforms &frame [[buffer(0)]]) {
        float t = frame.ambientSky.w;
        float2 uv = in.uv;
        float2 world = float2(uv.x * 720.0, uv.y * 768.0);
        float3 pMain = frame.palettePrimary.rgb;
        float3 pAcc = frame.paletteSecondary.rgb;

        // Deep cosmos void seen through upper panoramic orbital bay
        float3 spaceCol = mix(float3(0.010, 0.018, 0.042), float3(0.022, 0.036, 0.074), uv.y);

        // Multi-octave cosmic nebula clouds
        float neb1 = fbm(uv * 3.2 + float2(t * 0.012, -t * 0.006));
        float neb2 = fbm(uv * 6.4 + float2(-t * 0.008, 4.2));
        float nebulaMask = smoothstep(0.28, 0.85, neb1) * smoothstep(0.92, 0.10, uv.y);
        spaceCol += mix(pMain, pAcc, neb2) * nebulaMask * 0.22;

        // Sharp twinkling starfield (2 depth layers)
        for (int layer = 0; layer < 2; layer++) {
            float scale = (layer == 0) ? 95.0 : 155.0;
            float2 starCell = floor(uv * float2(scale, scale * 1.08));
            float2 starFrac = fract(uv * float2(scale, scale * 1.08));
            float starRnd = hash21(starCell + float(layer) * 31.7);
            float threshold = (layer == 0) ? 0.955 : 0.968;
            if (starRnd > threshold) {
                float2 starCenter = float2(0.25 + 0.5 * hash21(starCell + 1.3),
                                           0.25 + 0.5 * hash21(starCell + 7.9));
                float d = length(starFrac - starCenter);
                float twinkle = 0.65 + 0.35 * sin(t * (2.2 + starRnd * 5.0) + starRnd * 40.0);
                float star = smoothstep(0.18, 0.0, d) * twinkle;
                spaceCol += mix(float3(0.85, 0.94, 1.0), pAcc, 0.35) * star * (layer == 0 ? 0.55 : 0.32);
            }
        }

        // Distant Sunlit Ringed Planet in upper-right bay viewport
        float2 pCenter = float2(0.73, 0.28);
        float2 aspectDiff = (uv - pCenter) * float2(720.0 / 768.0, 1.0);
        float pDist = length(aspectDiff);
        float planetRadius = 0.145;
        if (pDist < planetRadius) {
            float nz = sqrt(max(0.0, planetRadius * planetRadius - pDist * pDist)) / planetRadius;
            float3 pNorm = normalize(float3(aspectDiff / planetRadius, nz));
            float3 sunDir = normalize(float3(-0.62, -0.45, 0.64));
            float ndotl = max(dot(pNorm, sunDir), 0.0);
            float bands = 0.76 + 0.24 * sin(pNorm.y * 20.0 + fbm(aspectDiff * 24.0) * 3.2);
            float rim = pow(1.0 - max(pNorm.z, 0.0), 3.0);
            float3 planetCol = (pMain * 0.45 + pAcc * 0.42) * (0.08 + 0.78 * ndotl) * bands
                             + pAcc * rim * (0.22 + 0.52 * ndotl);
            spaceCol = mix(spaceCol, planetCol, 0.88);
        }

        float2 rVec = aspectDiff;
        float ca = cos(0.32), sa = sin(0.32);
        float2 rRot = float2(rVec.x * ca - rVec.y * sa, rVec.x * sa + rVec.y * ca);
        rRot.y *= 3.6;
        float rDist = length(rRot);
        float ringMask = smoothstep(0.175, 0.185, rDist) * smoothstep(0.295, 0.280, rDist);
        if (ringMask > 0.001 && (pDist >= planetRadius || rRot.y > 0.0)) {
            float ringBand = 0.72 + 0.28 * sin(rDist * 210.0);
            spaceCol += mix(pAcc, float3(0.95, 0.90, 0.80), 0.35) * ringMask * ringBand * 0.20;
        }

        // Layered Industrial Station Interior Architecture
        // Upper bays (uv.y < 0.48): huge reinforced armored window frames overlooking deep space
        // Lower bays (uv.y >= 0.48): heavy bulkhead wall panels, recessed coolant pipes, exhaust vents
        float3 col = spaceCol;
        float lowerHullMask = smoothstep(0.42, 0.60, uv.y);

        // Chamfered steel hull wall plates behind lower half of station
        float2 panelCoord = world / float2(90.0, 52.0);
        float2 panelFrac = fract(panelCoord);
        float panelSeam = smoothstep(0.035, 0.01, min(min(panelFrac.x, 1.0 - panelFrac.x), min(panelFrac.y, 1.0 - panelFrac.y)));
        float panelVar = hash21(floor(panelCoord));
        float3 hullColor = mix(float3(0.022, 0.032, 0.056), pMain * 0.14, 0.25) * (0.78 + 0.42 * panelVar);
        hullColor *= (1.0 - panelSeam * 0.55);
        col = mix(col, hullColor, lowerHullMask * 0.78);

        // Horizontal backlit conduit ducts between floor levels
        float interFloorY = fmod(world.y + 44.0, 104.0);
        float ductMask = smoothstep(14.0, 4.0, abs(interFloorY - 52.0));
        if (ductMask > 0.01) {
            float3 ductCol = mix(float3(0.028, 0.042, 0.072), pMain * 0.18, 0.32);
            col = mix(col, ductCol, ductMask * 0.58);
            // Subtle segmented vent grille + warning light pips inside conduit duct
            float grille = 0.7 + 0.3 * sin(world.x * 0.45);
            float lightPip = smoothstep(3.5, 0.5, abs(fmod(world.x + 18.0, 144.0) - 72.0))
                           * smoothstep(4.0, 1.0, abs(interFloorY - 52.0));
            float pipPulse = 0.4 + 0.6 * sin(t * 2.4 + floor(world.y / 104.0) * 1.7 + floor(world.x / 144.0));
            col *= (1.0 - ductMask * (1.0 - grille) * 0.18);
            col += pAcc * lightPip * pipPulse * 0.24;
        }

        // Heavy Vertical Structural Bay Columns
        float ribPeriod = 144.0;
        float ribLocal = fract((world.x + 36.0) / ribPeriod);
        float isRib = smoothstep(0.085, 0.068, abs(ribLocal - 0.5));
        float ribShade = 0.50 + 0.50 * smoothstep(0.07, 0.0, abs(ribLocal - 0.5));
        if (isRib > 0.01) {
            float3 metalBay = mix(float3(0.026, 0.038, 0.064), pMain * 0.16, 0.30) * ribShade;
            col = mix(col, metalBay, isRib * 0.78);
            // Twin bevel edge highlights on structural columns
            float bevel = smoothstep(0.012, 0.002, abs(abs(ribLocal - 0.5) - 0.062));
            col += pAcc * bevel * 0.10;
            // Pulsing vertical plasma conduit slit
            float slot = smoothstep(0.013, 0.003, abs(ribLocal - 0.5));
            float pulse = 0.45 + 0.55 * sin(t * 2.1 + floor((world.x + 36.0) / ribPeriod) * 1.9);
            col += pAcc * slot * pulse * 0.20;
        }

        // Overhead Volumetric Skylight Shafts + Swirling Atmospheric Vapor
        float beam1 = exp(-pow((uv.x - (0.28 + 0.09 * uv.y)) * 5.6, 2.0));
        float beam2 = exp(-pow((uv.x - (0.68 + 0.09 * uv.y)) * 5.2, 2.0));
        float dustMod = 0.62 + 0.38 * fbm(uv * float2(8.0, 3.6) + float2(0.0, -t * 0.09));
        float beamFade = smoothstep(0.95, 0.06, uv.y) * smoothstep(0.02, 0.14, uv.y);
        col += mix(pAcc, float3(0.75, 0.90, 1.0), 0.38) * (beam1 * 0.095 + beam2 * 0.078) * dustMod * beamFade;

        // Reactor Chasm Glow & Rising Heat Haze below bottom deck
        float chasm = smoothstep(0.76, 0.99, uv.y);
        float reactorPulse = 0.78 + 0.22 * sin(t * 2.8 + uv.x * 7.0);
        float haze = fbm(float2(uv.x * 5.5, uv.y * 4.0 - t * 0.15));
        col += mix(frame.ambientGround.rgb, pMain, 0.48) * chasm * (0.34 + 0.24 * haze) * reactorPulse;

        // Top HUD header dark gradient hood
        float topHood = smoothstep(0.13, 0.0, uv.y);
        col = mix(col, float3(0.010, 0.014, 0.024), topHood * 0.78);

        return float4(col, 1.0);
    }

    // ------------------------------------------------------------------
    // 2. Normal-Mapped 2.5D PBR Sprite & Girder Pipeline + Additive VFX
    // ------------------------------------------------------------------

    vertex LitSpriteOut litSpriteVertex(const device LitSpriteVertex *vertices [[buffer(0)]],
                                        constant SceneFrameUniforms &frame [[buffer(1)]],
                                        uint vid [[vertex_id]]) {
        LitSpriteOut out;
        float2 p = vertices[vid].pos;
        float ndcX = (p.x / 720.0) * 2.0 - 1.0;
        float ndcY = 1.0 - (p.y / 768.0) * 2.0;
        out.position = float4(ndcX, ndcY, 0.0, 1.0);
        out.worldPos = p;
        out.uv = vertices[vid].uv;
        out.color = vertices[vid].color;
        out.emissiveTint = vertices[vid].emissiveTint;
        out.params = vertices[vid].params;
        return out;
    }

    fragment float4 litSpriteFragment(LitSpriteOut in [[stage_in]],
                                      texture2d<float> albedoTex [[texture(0)]],
                                      texture2d<float> normalTex [[texture(1)]],
                                      texture2d<float> emissiveTex [[texture(2)]],
                                      constant SceneFrameUniforms &frame [[buffer(0)]],
                                      const device SceneLight *lights [[buffer(1)]]) {
        constexpr sampler s(address::clamp_to_edge, filter::linear, mip_filter::linear);
        float4 albedoSample = albedoTex.sample(s, in.uv);
        if (albedoSample.a < 0.015) {
            discard_fragment();
        }

        // Convert premultiplied CGContext sample back to straight RGB before lighting
        float3 baseAlbedo = (albedoSample.rgb / max(albedoSample.a, 0.001)) * in.color.rgb;
        float alpha = albedoSample.a * in.color.a;

        // Unlit pass-through (shadows, neutral overlays)
        if (in.params.x < 0.02) {
            return float4(baseAlbedo * alpha, alpha);
        }

        float3 normSample = normalTex.sample(s, in.uv).xyz * 2.0 - 1.0;
        if (in.emissiveTint.w < 0.0) {
            normSample.x = -normSample.x;
        }
        float3 N = normalize(float3(normSample.xy, max(0.15, normSample.z)));

        float4 emSample = emissiveTex.sample(s, in.uv);
        float shininessMask = clamp(emSample.a + in.params.w, 0.05, 1.0);
        float specPower = mix(12.0, 54.0, shininessMask) * max(0.5, in.params.z);

        // Hemisphere ambient lighting (cool station zenith + warm reactor floor bounce)
        float hemiMix = clamp(N.y * 0.5 + 0.5, 0.0, 1.0);
        float3 ambient = mix(frame.ambientSky.rgb, frame.ambientGround.rgb, hemiMix);
        float3 lit = baseAlbedo * ambient;

        // Overhead directional key light
        float3 Lkey = normalize(frame.keyLightDir.xyz);
        float3 V = float3(0.0, 0.0, 1.0);
        float ndotlKey = max(dot(N, Lkey), 0.0);
        float3 Hkey = normalize(Lkey + V);
        float specKey = pow(max(dot(N, Hkey), 0.0), specPower) * shininessMask * 0.42;
        lit += (baseAlbedo * ndotlKey + float3(specKey)) * frame.keyLightColor.rgb;

        // Subtle cool Fresnel rim light along grazing edges
        float rim = pow(1.0 - max(N.z, 0.0), 2.5) * 0.28;
        lit += rim * mix(frame.paletteSecondary.rgb, float3(0.75, 0.90, 1.0), 0.5);

        // Real-time Dynamic Point Lights (up to 32)
        int lightCount = min(32, int(frame.keyLightColor.w + 0.5));
        for (int i = 0; i < lightCount; i++) {
            float4 pr = lights[i].posRadius;
            float4 ci = lights[i].colorIntensity;
            float3 delta = float3(pr.xy - in.worldPos, pr.z);
            float dist = length(delta);
            if (dist < pr.w) {
                float3 L = delta / max(dist, 0.001);
                float falloff = 1.0 - dist / pr.w;
                float att = falloff * falloff * ci.w;
                float diff = max(dot(N, L), 0.0);
                float3 H = normalize(L + V);
                float spec = pow(max(dot(N, H), 0.0), specPower * 0.85) * shininessMask * 0.55;
                lit += (baseAlbedo * diff + float3(spec)) * ci.rgb * att;
            }
        }

        // Blend lighting vs flat input via lightingWeight, then soft-compress diffuse before HDR emissives
        float3 shaded = mix(baseAlbedo, lit, in.params.x);
        shaded = shaded / (1.0 + max(shaded - 0.65, float3(0.0)) * 0.45);

        // HDR Self-Illumination (visors, glowing eyes, plasma cutters, molten seams, energy strips)
        float3 emissiveRGB = (emSample.rgb / max(albedoSample.a, 0.001)) * in.emissiveTint.rgb * in.params.y;
        float3 finalRGB = (shaded + emissiveRGB) * alpha;
        return float4(finalRGB, alpha);
    }

    fragment float4 additiveVFXFragment(LitSpriteOut in [[stage_in]],
                                        texture2d<float> albedoTex [[texture(0)]]) {
        constexpr sampler s(address::clamp_to_edge, filter::linear);
        float4 tex = albedoTex.sample(s, in.uv);
        float4 outCol = tex * in.color;
        return float4(outCol.rgb * outCol.a, outCol.a);
    }

    // ------------------------------------------------------------------
    // 3. Anti-Aliased Frosted-Glass Rounded-Rect SDF UI Panels
    // ------------------------------------------------------------------

    vertex UIPanelOut uiPanelVertex(const device UIPanelVertex *vertices [[buffer(0)]],
                                    uint vid [[vertex_id]]) {
        UIPanelOut out;
        float2 p = vertices[vid].pos;
        float ndcX = (p.x / 720.0) * 2.0 - 1.0;
        float ndcY = 1.0 - (p.y / 768.0) * 2.0;
        out.position = float4(ndcX, ndcY, 0.0, 1.0);
        out.localPos = vertices[vid].localPos;
        out.sizeRadius = vertices[vid].sizeRadius;
        out.fillColor = vertices[vid].fillColor;
        out.borderColor = vertices[vid].borderColor;
        return out;
    }

    fragment float4 uiPanelFragment(UIPanelOut in [[stage_in]]) {
        float2 halfSize = in.sizeRadius.xy;
        float radius = min(in.sizeRadius.z, min(halfSize.x, halfSize.y));
        float borderW = in.sizeRadius.w;

        float2 q = abs(in.localPos) - halfSize + float2(radius);
        float dist = min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - radius;

        // Soft outer drop shadow & crisp AA body mask
        float aa = max(0.7, fwidth(dist));
        float shadow = exp(-max(dist, 0.0) * 0.28) * 0.42;
        float bodyMask = 1.0 - smoothstep(-aa, aa, dist);
        float borderMask = (borderW > 0.01)
            ? (smoothstep(-borderW - aa, -borderW + aa, dist) * bodyMask)
            : 0.0;

        // Vertical glass gradient + crisp top inner reflection sheen
        float vNorm = clamp((in.localPos.y / max(halfSize.y, 1.0)) * 0.5 + 0.5, 0.0, 1.0);
        float3 fillRGB = in.fillColor.rgb * mix(1.18, 0.84, vNorm);
        float topSheen = smoothstep(0.14, 0.0, vNorm) * 0.12;
        fillRGB += in.borderColor.rgb * topSheen;

        float3 combinedRGB = mix(fillRGB, in.borderColor.rgb, borderMask);
        float combinedA = clamp(max(bodyMask * in.fillColor.a, shadow * in.fillColor.a), 0.0, 1.0);
        combinedA = max(combinedA, borderMask * in.borderColor.a);

        return float4(combinedRGB * combinedA, combinedA);
    }

    // ------------------------------------------------------------------
    // 4. Retina CoreText Typography
    // ------------------------------------------------------------------

    vertex TextOut textVertex(const device TextVertex *vertices [[buffer(0)]],
                              uint vid [[vertex_id]]) {
        TextOut out;
        float2 p = vertices[vid].pos;
        float ndcX = (p.x / 720.0) * 2.0 - 1.0;
        float ndcY = 1.0 - (p.y / 768.0) * 2.0;
        out.position = float4(ndcX, ndcY, 0.0, 1.0);
        out.uv = vertices[vid].uv;
        out.color = vertices[vid].color;
        return out;
    }

    fragment float4 textFragment(TextOut in [[stage_in]],
                                 texture2d<float> textTex [[texture(0)]]) {
        constexpr sampler s(address::clamp_to_edge, filter::linear);
        float4 sample = textTex.sample(s, in.uv);
        // Preserve CoreText premultiplied drop shadow while tinting white glyph core by HDR color
        float3 straightRGB = sample.rgb / max(sample.a, 0.001);
        float3 tinted = straightRGB * in.color.rgb;
        float a = sample.a * in.color.a;
        return float4(tinted * a, a);
    }

    // ------------------------------------------------------------------
    // 5. Separable HDR Bloom Pyramid + ACES Filmic Composite
    // ------------------------------------------------------------------

    vertex PostOut postVertex(uint vid [[vertex_id]]) {
        float2 positions[4] = {
            float2(-1.0,  1.0),
            float2(-1.0, -1.0),
            float2( 1.0,  1.0),
            float2( 1.0, -1.0)
        };
        float2 uvs[4] = {
            float2(0.0, 0.0),
            float2(0.0, 1.0),
            float2(1.0, 0.0),
            float2(1.0, 1.0)
        };
        PostOut out;
        out.position = float4(positions[vid], 0.0, 1.0);
        out.uv = uvs[vid];
        return out;
    }

    fragment float4 bloomExtractFragment(PostOut in [[stage_in]],
                                         texture2d<float> sceneTex [[texture(0)]],
                                         constant BlurUniforms &u [[buffer(0)]]) {
        constexpr sampler s(address::clamp_to_edge, filter::linear);
        float2 o = u.texelStep;
        float3 c = 0.25 * (
            sceneTex.sample(s, in.uv + float2(-o.x, -o.y)).rgb +
            sceneTex.sample(s, in.uv + float2( o.x, -o.y)).rgb +
            sceneTex.sample(s, in.uv + float2(-o.x,  o.y)).rgb +
            sceneTex.sample(s, in.uv + float2( o.x,  o.y)).rgb
        );

        float br = max(c.r, max(c.g, c.b));
        float soft = clamp(br - u.threshold + u.knee, 0.0, 2.0 * u.knee);
        soft = (soft * soft) / (4.0 * max(u.knee, 0.0001));
        float contrib = max(soft, br - u.threshold) / max(br, 0.0001);
        return float4(c * max(contrib, 0.0), 1.0);
    }

    fragment float4 bloomBlurFragment(PostOut in [[stage_in]],
                                      texture2d<float> srcTex [[texture(0)]],
                                      constant BlurUniforms &u [[buffer(0)]]) {
        constexpr sampler s(address::clamp_to_edge, filter::linear);
        float weights[5] = { 0.227027, 0.1945946, 0.1216216, 0.054054, 0.016216 };
        float3 acc = srcTex.sample(s, in.uv).rgb * weights[0];
        for (int i = 1; i < 5; i++) {
            float2 off = u.texelStep * float(i);
            acc += srcTex.sample(s, in.uv + off).rgb * weights[i];
            acc += srcTex.sample(s, in.uv - off).rgb * weights[i];
        }
        return float4(acc, 1.0);
    }

    static float3 acesFilm(float3 x) {
        float a = 2.51;
        float b = 0.03;
        float c = 2.43;
        float d = 0.59;
        float e = 0.14;
        return clamp((x * (a * x + b)) / (x * (c * x + d) + e), 0.0, 1.0);
    }

    fragment float4 postFragment(PostOut in [[stage_in]],
                               texture2d<float> sceneTex [[texture(0)]],
                               texture2d<float> bloomHalfTex [[texture(1)]],
                               texture2d<float> bloomWideTex [[texture(2)]],
                               constant PostUniforms &u [[buffer(0)]]) {
        constexpr sampler s(address::clamp_to_edge, filter::linear);

        float2 local = (in.uv - u.destRect.xy) / u.destRect.zw;
        if (local.x < 0.0 || local.x > 1.0 || local.y < 0.0 || local.y > 1.0) {
            // Sleek brushed-alloy widescreen side framing matching arena palette
            float edgeDist = max(max(-local.x, local.x - 1.0), max(-local.y, local.y - 1.0));
            float bezelGlow = smoothstep(0.010, 0.0, abs(edgeDist - 0.002));
            float sideShade = exp(-edgeDist * 5.0);
            float3 wing = mix(float3(0.008, 0.011, 0.020), u.paletteTint.rgb * 0.07, sideShade);
            wing += mix(u.paletteTint.rgb, float3(0.75, 0.88, 1.0), 0.4) * bezelGlow * 0.42;
            return float4(wing, 1.0);
        }

        float2 uv = local;
        if (u.displayMode == 1) {
            float2 centered = uv * 2.0 - 1.0;
            float r2 = dot(centered, centered);
            centered *= (1.0 + 0.042 * r2);
            uv = centered * 0.5 + 0.5;
            if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
                return float4(0.005, 0.007, 0.012, 1.0);
            }
        }

        float3 base = sceneTex.sample(s, uv).rgb;
        float3 bloomTight = bloomHalfTex.sample(s, uv).rgb;
        float3 bloomWide = bloomWideTex.sample(s, uv).rgb;
        float3 bloom = bloomTight * 0.42 + bloomWide * 0.58;

        float3 color = base + bloom * u.bloomStrength;

        // Subtle Neo-Arcade CRT scanlines + fine aperture grille only in mode 1
        if (u.displayMode == 1) {
            float scan = sin(uv.y * 1920.0 * 3.14159265) * 0.5 + 0.5;
            color *= mix(0.86, 1.04, scan);
            float triad = sin(uv.x * 1800.0 * 3.14159265) * 0.032;
            color *= float3(1.0 + triad, 1.0 - triad * 0.5, 1.0 + triad * 0.5);
        }

        // Gentle cinematic edge vignette
        if (u.displayMode != 2) {
            float2 v = (uv - 0.5) * 2.0;
            float vig = 1.0 - dot(v, v) * (u.displayMode == 1 ? 0.13 : 0.055);
            color *= clamp(vig, 0.78, 1.0);
        }

        // Hit / Low-Oxygen Danger Pulse
        if (u.flash > 0.01) {
            float2 d = abs(uv - 0.5) * 2.0;
            float edge = smoothstep(0.55, 1.0, max(d.x, d.y));
            color += float3(1.0, 0.14, 0.12) * u.flash * (0.14 + 0.55 * edge);
        }

        // ACES Filmic Tone Mapping + 8-bit micro-dither to prevent gradient banding
        color = acesFilm(color * 1.08);
        float dither = (hash21(in.uv * float2(1920.0, 1920.0) + u.time) - 0.5) / 255.0;
        return float4(clamp(color + dither, 0.0, 1.0), 1.0);
    }
    """#
}
