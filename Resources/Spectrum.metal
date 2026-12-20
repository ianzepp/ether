// Generated from KIR by the Metal printer. Do not edit.
#include <metal_stdlib>
using namespace metal;

kernel void kir_k0(
    device const float* b_b0 [[buffer(0)]],
    device const float* b_b1 [[buffer(1)]],
    device const float* b_b2 [[buffer(2)]],
    device float* b_b3 [[buffer(3)]],
    uint3 kir_tid [[thread_position_in_threadgroup]],
    uint3 kir_gid [[threadgroup_position_in_grid]],
    uint3 kir_gsz [[threads_per_threadgroup]],
    uint kir_sl [[thread_index_in_simdgroup]])
{
    const ulong kir_global_lane_x = (ulong)kir_gid.x * (ulong)kir_gsz.x + (ulong)kir_tid.x;
    long v3;
    float v5;
    float v6;
    float v12;
    float v15;
    float v16;
    float v17;
    float v20;
    float v21;
    float v28;
    float v29;
    float v30;
    float v31;
    float v41;
    float v44;
    const ulong v0 = ((ulong)kir_global_lane_x);
    v3 = ((long)((ulong)kir_global_lane_x));
    const float v4 = b_b0[v0];
    v5 = v4;
    v6 = 1e-12f;
    const float v7 = (v5 + v6);
    const float v8 = v7;
    const float v9 = b_b1[v3];
    const float v10 = (v9 / v8);
    const float v11 = v10;
    v12 = v11;
    const bool v13 = (v12 > 1.0f);
    const bool v14 = v13;
    v15 = 1.0f;
    v16 = (v14 ? v15 : v12);
    v17 = 1.0f;
    const float v18 = (v17 - v16);
    const float v19 = v18;
    v20 = v19;
    v21 = 1.0f;
    const float v22 = b_b2[0l];
    const float v23 = (v22 * v16);
    const float v24 = v23;
    const float v25 = (v21 - v24);
    const float v26 = v25;
    const float v27 = precise::sqrt(v26);
    v28 = v27;
    v29 = v28;
    v30 = 1.0f;
    v31 = 1.0f;
    const float v32 = (v31 - v20);
    const float v33 = v32;
    const float v34 = b_b2[1l];
    const float v35 = (v34 * v33);
    const float v36 = v35;
    const float v37 = (v30 - v36);
    const float v38 = v37;
    const float v39 = (v29 * v38);
    const float v40 = v39;
    v41 = v40;
    const bool v42 = (v41 < 0.12f);
    const bool v43 = v42;
    if (v43) {
        v44 = 0.12f;
        b_b3[v3] = v44;
    } else {
        b_b3[v3] = v41;
    }
    return;
}
