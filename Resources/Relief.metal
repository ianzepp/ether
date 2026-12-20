// Generated from KIR by the Metal printer. Do not edit.
#include <metal_stdlib>
using namespace metal;

kernel void kir_k0(
    device const float* b_b0 [[buffer(0)]],
    device const float* b_b1 [[buffer(1)]],
    device float* b_b2 [[buffer(2)]],
    device atomic_uint* kir_fault [[buffer(3)]],
    uint3 kir_tid [[thread_position_in_threadgroup]],
    uint3 kir_gid [[threadgroup_position_in_grid]],
    uint3 kir_gsz [[threads_per_threadgroup]],
    uint kir_sl [[thread_index_in_simdgroup]])
{
    const ulong kir_global_lane_x = (ulong)kir_gid.x * (ulong)kir_gsz.x + (ulong)kir_tid.x;
    long v3;
    float v5;
    float v14;
    float v17;
    float v24;
    float v27;
    float v28;
    float v35;
    float v39;
    float v42;
    float v63;
    const ulong v0 = ((ulong)kir_global_lane_x);
    v3 = ((long)((ulong)kir_global_lane_x));
    const float v4 = b_b0[v0];
    v5 = v4;
    const long v7 = ((long)((uint)((long)((ulong)kir_global_lane_x)) + (uint)1535l));
    const long v9 = ((long)((uint)((long)((ulong)kir_global_lane_x)) + (uint)1537l));
    const float v10 = b_b1[v7];
    const float v11 = b_b1[v9];
    const float v12 = (v10 - v11);
    const float v13 = v12;
    v14 = 0.0192f;
    const float v15 = (v13 * v14);
    const float v16 = v15;
    v17 = v16;
    const long v19 = ((long)((uint)((long)((ulong)kir_global_lane_x)) + (uint)3072l));
    const float v20 = b_b1[v19];
    const float v21 = b_b1[v3];
    const float v22 = (v20 - v21);
    const float v23 = v22;
    v24 = 0.0192f;
    const float v25 = (v23 * v24);
    const float v26 = v25;
    v27 = v26;
    v28 = 1.0f;
    const float v29 = (v17 * v17);
    const float v30 = v29;
    const float v31 = (v27 * v27);
    const float v32 = v31;
    const float v33 = (v30 + v32);
    const float v34 = v33;
    v35 = 1.0f;
    const float v36 = (v34 + v35);
    const float v37 = v36;
    const float v38 = precise::sqrt(v37);
    v39 = v38;
    const float v40 = (v28 / v39);
    const float v41 = v40;
    v42 = v41;
    const long v46 = ((long)((uint)((long)((ulong)kir_global_lane_x)) * (uint)4l));
    const float v47 = (v17 * v42);
    const float v48 = v47;
    b_b2[v46] = v48;
    const long v52 = ((long)((uint)((long)((uint)((long)((ulong)kir_global_lane_x)) * (uint)4l)) + (uint)1l));
    const float v53 = (v27 * v42);
    const float v54 = v53;
    b_b2[v52] = v54;
    const long v58 = ((long)((uint)((long)((uint)((long)((ulong)kir_global_lane_x)) * (uint)4l)) + (uint)2l));
    b_b2[v58] = v42;
    const long v62 = ((long)((uint)((long)((uint)((long)((ulong)kir_global_lane_x)) * (uint)4l)) + (uint)3l));
    v63 = 0.004f;
    const float v64 = (v5 * v63);
    const float v65 = v64;
    b_b2[v62] = v65;
    return;
}
