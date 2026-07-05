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
    float showGrid;      // 0 or 1
    float gridDensity;   // number of grid cells across the source
    // Per-axis scale applied around the source centre to preserve aspect ratio.
    // > 1 => black bars, < 1 => crop, (1,1) => stretch.
    float2 aspectScale;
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
                                  constant Uniforms& u [[buffer(0)]]) {
    constexpr sampler smp(address::clamp_to_edge, filter::linear);

    // Perspective-correct inverse mapping.
    float3 srcH = u.invH * float3(in.uv, 1.0);
    float2 suv = srcH.xy / srcH.z;

    // Aspect-ratio adjustment: scale the sampling coordinate around the centre.
    suv = (suv - 0.5) * u.aspectScale + 0.5;

    // Anything outside the source image is projected as black (letterbox).
    if (suv.x < 0.0 || suv.x > 1.0 || suv.y < 0.0 || suv.y > 1.0) {
        return float4(0.0, 0.0, 0.0, 1.0);
    }

    float4 color = src.sample(smp, suv);

    if (u.showGrid > 0.5) {
        // Grid lines follow the source, so they warp with the image and make
        // aligning the projected picture to the physical screen easy.
        float2 g = fract(suv * u.gridDensity);
        float2 d = min(g, 1.0 - g);
        float lineDist = min(d.x, d.y);
        float t = smoothstep(0.0, 0.02, lineDist);
        color = mix(float4(0.0, 1.0, 0.35, 1.0), color, t);

        // Bright outer border marks the true edges of the desktop.
        float border = min(min(suv.x, 1.0 - suv.x), min(suv.y, 1.0 - suv.y));
        float bt = smoothstep(0.0, 0.006, border);
        color = mix(float4(1.0, 0.25, 0.15, 1.0), color, bt);
    }

    return color;
}
"""
