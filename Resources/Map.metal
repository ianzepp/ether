#include <metal_stdlib>
using namespace metal;

// Coefficients match MapCamera.project, so labels follow terrain vertices.
struct Camera {
    float4 right, up, eye, options;
};
struct Terrain {
    float4 pos [[position]];
    float3 normal;
    float2 uv;
    float altitude;
    float exposure;
};
vertex Terrain terrainVertex(uint id [[vertex_id]], uint row [[instance_id]],
                            device const float4 *mesh [[buffer(0)]], constant Camera &c [[buffer(1)]]) {
    uint x=id/2, y=row+id%2, index=y*1536+x;
    float4 sampleData=mesh[index];
    float2 uv=(float2(x,y)+0.5)/float2(1536,1024);
    float3 p=float3((uv.x-0.5)*160.0,(0.5-uv.y)*(320.0/3.0),sampleData.w-3.0);
    float3 q=float3(dot(c.right.xyz,p),dot(c.up.xyz,p),dot(c.eye.xyz,p));
    float4 position=float4(q.x*c.right.w+c.options.x,q.y*c.up.w+c.options.y,0.5-q.z/300.0,1);
    float avg=0;
    for(uint r=3;r<=12;r*=4) {
        avg+=mesh[y*1536+min(1535u,x+r)].w+mesh[y*1536+max(x,r)-r].w+
             mesh[min(1023u,y+r)*1536+x].w+mesh[(max(y,r)-r)*1536+x].w;
    }
    return {position,sampleData.xyz,uv,sampleData.w*250.0,clamp((sampleData.w-avg/8.0)*0.8,-0.42,0.45)};
}
fragment float4 terrainFragment(Terrain v [[stage_in]], texture2d<float> roads [[texture(0)]],
                                 constant Camera &c [[buffer(1)]]) {
    constexpr sampler samp(coord::normalized, address::clamp_to_edge, filter::linear,mip_filter::linear);
    float3 n=normalize(v.normal);
    float shade=dot(n,normalize(float3(-0.72,0.58,0.49)));
    float elevation=saturate((v.altitude-320)/1650.0);
    float3 low=float3(0.064,0.132,0.179);
    float3 high=float3(0.32,0.51,0.54);
    float3 col=mix(low,high,pow(elevation,0.87));
    col=mix(col,float3(0.63,0.75,0.75),smoothstep(0.7,1.0,elevation)*0.65);
    col=col*(0.61+0.63*max(shade,0.0)+v.exposure) + float3(0.013,0.024,0.05)*(1.0-shade);
    float lineWidth=fwidth(v.altitude);
    float d=abs(fract(v.altitude/200.0+0.5)-0.5)*200.0;
    float contours=(1-smoothstep(0.0,max(0.05,lineWidth*1.0),d))*(1-smoothstep(45.0,125.0,lineWidth));
    col+=float3(0.035,0.085,0.085)*contours*c.options.z;
    float route=roads.sample(samp,v.uv).r;
    col=mix(col,float3(0.72,0.82,0.81),min(0.72,route*1.15)*c.options.w);
    float2 edge=min(v.uv,1-v.uv);
    float fade=smoothstep(0,0.07,min(edge.x,edge.y));
    return float4(mix(float3(0.04,0.072,0.10),col,fade),1);
}
