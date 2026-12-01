#include <metal_stdlib>
using namespace metal;

[[ stitchable ]] half4 mediaPreparationShimmer(
    float2 position,
    float2 size,
    float phase,
    half4 highlight
) {
    const float2 normalized = position / size;
    const float progress = (normalized.x + normalized.y) * 0.5f;
    const float halfWidth = 0.16f;
    const float center = mix(-halfWidth, 1.0f + halfWidth, phase);
    const float brightness = 1.0f - smoothstep(0.0f, halfWidth, abs(progress - center));
    return highlight * half(brightness);
}
