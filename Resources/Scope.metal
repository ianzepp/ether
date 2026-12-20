// Generated from KIR by the Metal printer. Do not edit.
#include <metal_stdlib>
using namespace metal;

#ifndef KIR_HELPER_MATH_LOG
#define KIR_HELPER_MATH_LOG
static inline float kir_math_log(float a0) {
    #pragma clang fp contract(off)
    float v1 = 1.1754944e-38f;
    bool v2 = (a0 < v1);
    float v3 = 16777216.0f;
    float v4 = (a0 * v3);
    float v5 = (v2 ? v4 : a0);
    int v6 = 24;
    int v7 = 0;
    int v8 = (v2 ? v6 : v7);
    int v9 = as_type<int>(v5);
    int v10 = 1060439283;
    int v11 = as_type<int>(uint(v9) - uint(v10));
    uint v12 = 23u;
    int v13 = (v12 < 32u ? (v11 >> int(v12)) : (v11 >> 31));
    uint v14 = 23u;
    int v15 = as_type<int>(v14 < 32u ? (uint(v13) << v14) : 0u);
    int v16 = as_type<int>(uint(v9) - uint(v15));
    float v17 = as_type<float>(v16);
    int v18 = as_type<int>(uint(v13) - uint(v8));
    float v19 = float(v18);
    float v20 = 1.0f;
    float v21 = (v17 - v20);
    float v22 = 0.5f;
    float v23 = (v21 * v21);
    float v24 = (v23 * v22);
    float v25 = 0.07332538f;
    float v26 = (-0.1165993f);
    float v27 = fma(v25, v21, v26);
    float v28 = 0.116346575f;
    float v29 = fma(v27, v21, v28);
    float v30 = (-0.123967f);
    float v31 = fma(v29, v21, v30);
    float v32 = 0.14251156f;
    float v33 = fma(v31, v21, v32);
    float v34 = (-0.16669151f);
    float v35 = fma(v33, v21, v34);
    float v36 = 0.20000689f;
    float v37 = fma(v35, v21, v36);
    float v38 = (-0.2499998f);
    float v39 = fma(v37, v21, v38);
    float v40 = 0.3333333f;
    float v41 = fma(v39, v21, v40);
    float v42 = (v21 * v41);
    float v43 = (-v24);
    float v44 = fma(v23, v42, v43);
    float v45 = (-v23);
    float v46 = fma(v21, v21, v45);
    float v47 = (v46 * v22);
    float v48 = (v44 - v47);
    float v49 = 0.69314575f;
    float v50 = 1.4286068e-6f;
    float v51 = (v19 * v49);
    float v52 = (v19 * v50);
    float v53 = (v51 + v21);
    float v54 = (v53 - v51);
    float v55 = (v21 - v54);
    float v56 = (v52 + v48);
    float v57 = (v56 + v55);
    float v58 = (v53 + v57);
    float v59 = 0.0f;
    float v60 = as_type<float>(0x7f800000u);
    float v61 = as_type<float>(0xff800000u);
    float v62 = as_type<float>(0x7fc00000u);
    bool v63 = (a0 == v60);
    float v64 = (v63 ? v60 : v58);
    bool v65 = (a0 == v59);
    float v66 = (v65 ? v61 : v64);
    bool v67 = (a0 < v59);
    float v68 = (v67 ? v62 : v66);
    bool v69 = (a0 != a0);
    float v70 = (v69 ? a0 : v68);
    return v70;
}
#endif

kernel void kir_k0(
    device const float* b_b0 [[buffer(0)]],
    device float* b_b1 [[buffer(1)]],
    uint3 kir_tid [[thread_position_in_threadgroup]],
    uint3 kir_gid [[threadgroup_position_in_grid]],
    uint3 kir_gsz [[threads_per_threadgroup]],
    uint kir_sl [[thread_index_in_simdgroup]])
{
    const ulong kir_global_lane_x = (ulong)kir_gid.x * (ulong)kir_gsz.x + (ulong)kir_tid.x;
    long v3;
    float v5;
    float v8;
    float v9;
    float v10;
    float v12;
    const ulong v0 = ((ulong)kir_global_lane_x);
    if ((((ulong)kir_global_lane_x) >= 514ul)) {
        return;
    } else {
        v3 = ((long)((ulong)kir_global_lane_x));
        const float v4 = b_b0[v0];
        v5 = v4;
        const bool v6 = (v5 < 1e-14f);
        const bool v7 = v6;
        v8 = 1e-14f;
        v9 = (v7 ? v8 : v5);
        v10 = 4.3429446f;
        const float v11 = kir_math_log(v9);
        v12 = v11;
        const float v13 = (v10 * v12);
        const float v14 = v13;
        b_b1[v3] = v14;
        return;
    }
}
