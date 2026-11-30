#include <metal_stdlib>
using namespace metal;

// XRGB scanout is display-encoded. The upload texture's sRGB format decodes it to linear light.
kernel void preparePS1(texture2d<float, access::read> scanout [[texture(0)]],
                       texture2d<half, access::write> color [[texture(1)]],
                       texture2d<half, access::write> luminance [[texture(2)]],
                       constant uint4 &layout [[buffer(0)]], uint2 p [[thread_position_in_grid]]) {
    if (p.x >= color.get_width() || p.y >= color.get_height()) return;
    uint grid = layout.x;
    uint2 base = p * grid;
    float3 rgb = scanout.read(base + layout.yz).rgb;
    color.write(half4(half3(rgb), 1), p);
    // Motion estimation compares the same footprint on every jitter phase.
    float3 mean = scanout.read(base).rgb;
    if (grid == 2)
        mean = (mean + scanout.read(base + uint2(1,0)).rgb +
                scanout.read(base + uint2(0,1)).rgb + scanout.read(base + 1).rgb) * 0.25;
    luminance.write(half4(sqrt(dot(mean, float3(.2126,.7152,.0722)))), p);
}

using Luma = texture2d<half, access::read>;
inline float luma(Luma t, int2 at) {
    int2 last = int2(t.get_width(), t.get_height()) - 1;
    return float(t.read(uint2(clamp(at, int2(0), last))).r);
}

inline float blockError(Luma now, Luma prior, int2 p, int2 offset) {
    float error = 0;
    for (int y = -2; y <= 2; y += 2)
        for (int x = -2; x <= 2; x += 2) {
            int2 s = p + int2(x,y);
            error += abs(luma(now,s) - luma(prior,s + offset));
        }
    return error / 9.0 + 0.0008 * float(abs(offset.x) + abs(offset.y));
}

kernel void matchTiles(Luma now [[texture(0)]], Luma prior [[texture(1)]],
                       texture2d<half, access::write> tiles [[texture(2)]],
                       uint2 tile [[thread_position_in_grid]]) {
    if (tile.x >= tiles.get_width() || tile.y >= tiles.get_height()) return;
    int2 p = int2(tile * 4 + 2);
    int2 best = 0;
    float score = blockError(now, prior, p, best);
    for (int step = 8; step >= 1 && score > 0.006; step /= 2) {
        int2 center = best;
        for (int y = -1; y <= 1; ++y)
            for (int x = -1; x <= 1; ++x) {
                if (!(x || y)) continue;
                int2 offset = center + int2(x,y)*step;
                float e = blockError(now,prior,p,offset);
                if (e < score) { score = e; best = offset; }
            }
    }
    tiles.write(half4(half2(best),0,0),tile);
}

kernel void resolveMotion(Luma now [[texture(0)]], Luma prior [[texture(1)]],
                          texture2d<half, access::read> tiles [[texture(2)]],
                          texture2d<half, access::write> motion [[texture(3)]],
                          texture2d<half, access::write> reactive [[texture(4)]],
                          uint2 p [[thread_position_in_grid]]) {
    if (p.x >= motion.get_width() || p.y >= motion.get_height()) return;
    int2 at = int2(p);
    int2 offset = int2(tiles.read(p / 4).rg);
    float e = blockError(now,prior,at,offset);
    float still = blockError(now,prior,at,0);
    if (still <= e) { offset = 0; e = still; }
    motion.write(half4(half2(offset),0,0),p);
    float mismatch = max(e, abs(luma(now,at) - luma(prior,at+offset)));
    reactive.write(half4(smoothstep(0.04,0.20,mismatch)),p);
}

struct ScreenVertex { float4 position [[position]]; float2 uv; };
vertex ScreenVertex screenVertex(uint index [[vertex_id]]) {
    float2 uv = float2((index << 1) & 2, index & 2);
    return {float4(uv * float2(2,-2) + float2(-1,1), 0, 1), uv};
}
fragment half4 screenColor(ScreenVertex in [[stage_in]], texture2d<half> image [[texture(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    return half4(image.sample(s,in.uv).rgb,1);
}

// Original pixels: each PS1 pixel stays a crisp block, but edges between blocks are
// blended over one screen pixel, so non-integer scaling does not shimmer or look uneven.
fragment half4 screenSharp(ScreenVertex in [[stage_in]], texture2d<half> image [[texture(0)]],
                           constant float2 &scale [[buffer(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 size = float2(image.get_width(), image.get_height());
    float2 texel = in.uv * size;
    float2 base = floor(texel);
    float2 d = fract(texel) - 0.5;
    float2 k = max(scale, 1.0);
    float2 range = 0.5 - 0.5 / k;
    float2 f = (d - clamp(d, -range, range)) * k + 0.5;
    return half4(image.sample(s, (base + f) / size).rgb, 1);
}
