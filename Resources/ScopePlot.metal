#include <metal_stdlib>
using namespace metal;

struct ScopePoint { float4 pos [[position]]; float2 uv; };

vertex ScopePoint scopeVertex(uint i [[vertex_id]]) {
    float2 uv = float2((i << 1) & 2, i & 2);
    return {float4(uv * float2(2, -2) + float2(-1, 1), 0, 1), uv};
}

// Same dB scale as the frozen phrase. Interpolate in dB before mapping
// to the palette to retain detail as the cursor traverses a column.
constant float3 ramp[] = {
    float3(9,15,28), float3(23,36,63), float3(35,69,133), float3(54,123,181),
    float3(55,207,202), float3(196,239,181), float3(255,190,95), float3(255,114,86)
};

fragment float4 scopeFragment(ScopePoint p [[stage_in]], device const float *db [[buffer(0)]],
                              constant float4 &params [[buffer(1)]]) {
    float age = (1 - p.uv.x) * 312.5f;
    float column = params.x - age;
    int index = int(floor(column));
    int side = int(params.z);
    int a = (index & 511) * 514 + side * 257;
    int b = ((index + 1) & 511) * 514 + side * 257;
    float t = fract(column);
    bool available = age <= params.y;
    float y = p.uv.y * params.w;
    float wave = max(42.f, params.w * 0.32f);
    if (y < wave) {
        float3 ink = side ? float3(80,229,194) : float3(128,182,255);
        float3 base = float3(13,17,23);
        float grid = abs(fract(p.uv.x * 4 + 0.5f) - 0.5f);
        if (grid < fwidth(p.uv.x)*3) base = float3(41,50,62);
        float h = available ? saturate(1 + mix(db[a+256],db[b+256],t) / 72) : 0;
        float dist = abs(y - wave * 0.5f);
        float alpha = max(0.55f * saturate(1.f-dist), 0.86f*saturate(h*wave*0.5f - dist + 0.5f));
        return float4(mix(base, ink, alpha)/255, 1);
    }
    if (y < wave + 8) return float4(float3(21,27,35)/255, 1);
    if (!available) return float4(ramp[0]/255, 1);
    float k = clamp(256.f * (params.w - y) / max(1.f,params.w - wave - 8) - 0.5f, 0.f, 255.f);
    int lo = int(k), hi = min(lo+1,255);
    float value = mix(mix(db[a+lo],db[b+lo],t), mix(db[a+hi],db[b+hi],t), fract(k));
    float d = saturate((value + 101) * (2.9f / 255)) * 6.999f;
    return float4(mix(ramp[int(d)], ramp[int(d)+1], fract(d))/255, 1);
}
