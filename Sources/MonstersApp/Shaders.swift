import Foundation
import simd

public struct SceneVertex {
    public var pos: SIMD2<Float>
    public var uv: SIMD2<Float>
    public var color: SIMD4<Float>

    public init(pos: SIMD2<Float>, uv: SIMD2<Float> = .zero, color: SIMD4<Float>) {
        self.pos = pos
        self.uv = uv
        self.color = color
    }
}

public struct PostUniforms {
    public var destRect: SIMD4<Float>
    public var displayMode: Int32
    public var time: Float
    public var flash: Float
    public var pad0: Float

    public init(destRect: SIMD4<Float>, displayMode: Int32, time: Float, flash: Float) {
        self.destRect = destRect
        self.displayMode = displayMode
        self.time = time
        self.flash = flash
        self.pad0 = 0
    }
}

public enum MetalShaderSource {
    public static let source = #"""
    #include <metal_stdlib>
    using namespace metal;

    struct SceneVertex {
        float2 pos;
        float2 uv;
        float4 color;
    };

    struct SceneOut {
        float4 position [[position]];
        float2 uv;
        float4 color;
    };

    vertex SceneOut sceneVertex(const device SceneVertex *vertices [[buffer(0)]],
                                uint vid [[vertex_id]]) {
        SceneOut out;
        float2 p = vertices[vid].pos;
        float ndcX = (p.x / 720.0) * 2.0 - 1.0;
        float ndcY = 1.0 - (p.y / 768.0) * 2.0;
        out.position = float4(ndcX, ndcY, 0.0, 1.0);
        out.uv = vertices[vid].uv;
        out.color = vertices[vid].color;
        return out;
    }

    fragment float4 sceneFragment(SceneOut in [[stage_in]]) {
        return in.color;
    }

    struct PostUniforms {
        float4 destRect;
        int displayMode;
        float time;
        float flash;
        float pad0;
    };

    struct PostOut {
        float4 position [[position]];
        float2 uv;
    };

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

    static float3 sampleBloom(texture2d<float> tex, sampler s, float2 uv, float radiusScale) {
        float2 texel = float2(1.0 / 1440.0, 1.0 / 1536.0) * radiusScale;
        float3 acc = float3(0.0);
        float2 offsets[8] = {
            float2( 1.0,  0.0), float2(-1.0,  0.0),
            float2( 0.0,  1.0), float2( 0.0, -1.0),
            float2( 0.707,  0.707), float2(-0.707,  0.707),
            float2( 0.707, -0.707), float2(-0.707, -0.707)
        };
        for (int i = 0; i < 8; i++) {
            float3 c = tex.sample(s, uv + offsets[i] * texel).rgb;
            float luma = max(c.r, max(c.g, c.b));
            acc += max(c - 0.50, float3(0.0)) * smoothstep(0.42, 1.0, luma);
        }
        return acc / 8.0;
    }

    fragment float4 postFragment(PostOut in [[stage_in]],
                               texture2d<float> sceneTex [[texture(0)]],
                               constant PostUniforms &u [[buffer(0)]]) {
        constexpr sampler s(address::clamp_to_edge, filter::linear);

        float2 local = (in.uv - u.destRect.xy) / u.destRect.zw;
        if (local.x < 0.0 || local.x > 1.0 || local.y < 0.0 || local.y > 1.0) {
            float edgeDist = max(max(-local.x, local.x - 1.0), max(-local.y, local.y - 1.0));
            float bezelLine = smoothstep(0.004, 0.0, abs(edgeDist - 0.003));
            return float4(float3(0.010, 0.014, 0.024) + float3(0.08, 0.14, 0.22) * bezelLine, 1.0);
        }

        float2 uv = local;
        if (u.displayMode == 1) {
            float2 centered = uv * 2.0 - 1.0;
            float r2 = dot(centered, centered);
            centered *= (1.0 + 0.048 * r2);
            uv = centered * 0.5 + 0.5;
            if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
                return float4(0.006, 0.008, 0.014, 1.0);
            }
        }

        float3 base = sceneTex.sample(s, uv).rgb;
        float3 bloom = float3(0.0);

        if (u.displayMode == 0) {
            bloom = sampleBloom(sceneTex, s, uv, 3.0) * 0.65
                  + sampleBloom(sceneTex, s, uv, 7.2) * 0.38;
        } else if (u.displayMode == 1) {
            bloom = sampleBloom(sceneTex, s, uv, 3.8) * 0.80
                  + sampleBloom(sceneTex, s, uv, 8.6) * 0.44;
        } else {
            bloom = sampleBloom(sceneTex, s, uv, 2.0) * 0.16;
        }

        float3 color = base + bloom;

        if (u.displayMode == 1) {
            float scan = sin(uv.y * 1536.0 * 3.14159265) * 0.5 + 0.5;
            color *= mix(0.84, 1.04, scan);
            float triad = sin(uv.x * 1440.0 * 3.14159265) * 0.04;
            color *= float3(1.0 + triad, 1.0 - triad * 0.5, 1.0 + triad * 0.5);
        }

        if (u.displayMode != 2) {
            float2 v = (uv - 0.5) * 2.0;
            float vig = 1.0 - dot(v, v) * (u.displayMode == 1 ? 0.15 : 0.06);
            color *= clamp(vig, 0.74, 1.0);
        }

        if (u.flash > 0.01) {
            float2 d = abs(uv - 0.5) * 2.0;
            float edge = smoothstep(0.6, 1.0, max(d.x, d.y));
            color += float3(0.85, 0.12, 0.12) * u.flash * (0.18 + 0.45 * edge);
        }

        color = color / (1.0 + color * 0.22);
        return float4(clamp(color, 0.0, 1.0), 1.0);
    }
    """#
}
