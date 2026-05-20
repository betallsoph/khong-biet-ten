#include <CoreImage/CoreImage.h>

using namespace metal;

inline half rand2(float2 co) {
    return half(fract(sin(dot(co, float2(12.9898, 78.233))) * 43758.5453));
}

[[ stitchable ]] half4 filmGrain(coreimage::sample_h s,
                                 float intensity,
                                 float seed,
                                 coreimage::destination dest)
{
    float2 uv = dest.coord();
    half n = rand2(float2(uv.x + seed, uv.y + seed * 1.3));
    half grain = (n - 0.5h) * 2.0h * half(intensity);
    half3 rgb = clamp(s.rgb + grain, 0.0h, 1.0h);
    return half4(rgb, s.a);
}

[[ stitchable ]] half4 halationMask(coreimage::sample_h s,
                                    coreimage::destination dest)
{
    half lum = dot(s.rgb, half3(0.2126h, 0.7152h, 0.0722h));
    half mask = smoothstep(0.85h, 1.0h, lum);
    half3 warm = half3(1.0h, 0.55h, 0.3h);
    return half4(warm * mask, mask);
}
