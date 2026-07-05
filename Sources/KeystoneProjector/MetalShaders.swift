import Foundation

/// The Metal shading code, compiled at runtime so the app ships as a single
/// self-contained binary with no external `.metallib` resource to bundle.
let metalShaderSource = """
#include <metal_stdlib>
using namespace metal;

struct VertexOut {
    float4 position [[position]];
    // Projector output coordinate in [0,1], top-left origin.
    float2 uv;
};

struct Uniforms {
    // Maps projector uv -> source-image uv (inverse homography).
    float3x3 invH;
    // Per-axis scale applied around the source centre to preserve aspect ratio.
    // > 1 => black bars, < 1 => crop, (1,1) => stretch.
    float2 aspectScale;
    // Grid cells across (width, height), tuned so cells are square.
    float2 gridFrequency;
    float showGrid;       // 0 or 1
    float gridLineWidth;  // grid/border half-width in output pixels
    float2 _pad;
};

// Full-screen triangle. No vertex buffer required.
vertex VertexOut keystone_vertex(uint vid [[vertex_id]]) {
    float2 positions[3] = {
        float2(-1.0, -1.0),
        float2( 3.0, -1.0),
        float2(-1.0,  3.0)
    };
    float2 p = positions[vid];
    VertexOut out;
    out.position = float4(p, 0.0, 1.0);
    // Convert clip space (y up) to top-left origin uv in [0,1].
    out.uv = float2((p.x + 1.0) * 0.5, 1.0 - (p.y + 1.0) * 0.5);
    return out;
}

fragment float4 keystone_fragment(VertexOut in [[stage_in]],
                                  texture2d<float> src [[texture(0)]],
                                  sampler smp [[sampler(0)]],
                                  constant Uniforms& u [[buffer(0)]]) {
    // Perspective-correct inverse mapping.
    float3 srcH = u.invH * float3(in.uv, 1.0);
    float2 suv = srcH.xy / srcH.z;

    // Aspect-ratio adjustment: scale the sampling coordinate around the centre.
    suv = (suv - 0.5) * u.aspectScale + 0.5;

    // Screen-space size of one uv step, used for all edge/line anti-aliasing.
    float2 fwuv = max(fwidth(suv), float2(1e-6));

    // Signed distance (in output pixels) to the nearest source edge; negative
    // outside the image. Gives a soft, anti-aliased letterbox boundary instead
    // of a hard jagged cut.
    float2 inside = min(suv, 1.0 - suv);
    float2 insidePx = inside / fwuv;
    float coverage = clamp(min(insidePx.x, insidePx.y) + 0.5, 0.0, 1.0);

    float4 color = src.sample(smp, clamp(suv, 0.0, 1.0));

    if (u.showGrid > 0.5) {
        // Distance to the nearest grid line, normalised to output pixels via
        // the derivative of the (per-axis) grid coordinate -> constant width,
        // properly anti-aliased even under the perspective warp.
        float2 coord = suv * u.gridFrequency;
        float2 gd = abs(fract(coord - 0.5) - 0.5) / max(fwidth(coord), float2(1e-6));
        float lineDist = min(gd.x, gd.y);
        float grid = 1.0 - smoothstep(0.0, u.gridLineWidth, lineDist);
        color = mix(color, float4(0.0, 1.0, 0.35, 1.0), grid);

        // Bright outer border marks the true edges of the desktop.
        float borderDist = min(insidePx.x, insidePx.y);
        float border = 1.0 - smoothstep(0.0, u.gridLineWidth * 1.5, borderDist);
        color = mix(color, float4(1.0, 0.25, 0.15, 1.0), border);
    }

    // Fade to black across the ~1px content boundary (and everywhere outside).
    color.rgb *= coverage;
    color.a = 1.0;
    return color;
}
"""
