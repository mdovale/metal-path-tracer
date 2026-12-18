#pragma once

#include <cstddef>
#include <cstdint>

// Storage shared with shaders/trace.metal. Integers stay integers.
// Vectors are three scalar floats on the host; the shader loads packed_float3
// for nodes and rays and converts to float3 before arithmetic.

struct GPUNode {
    float bmin[3];
    std::uint32_t leftFirst;
    float bmax[3];
    std::uint32_t count;
};

struct GPUIntersectTri {
    float v0[4];
    float v1[4];
    float v2[4];
};

struct GPUShadeTri {
    float n0[4];
    float n1[4];
    float n2[4];
    float uv0[4];
    float uv1[4];
    float uv2[4];
};

struct GPURayRec {
    float origin[3];
    float direction[3];
};

struct GPUHitRec {
    float t;
    float u;
    float v;
    std::int32_t primitive;
    std::int32_t instance;
};

struct GPUPath {
    std::uint32_t rng;
    std::uint32_t state;
    float throughput[3];
    float sum[3];
};

struct GPUInstance {
    float inv[4][4];
    float normal[4][4];
    std::uint32_t triOffset;
    std::uint32_t nodeOffset;
    std::uint32_t material;
    std::uint32_t pad0;
};

struct GPUMaterial {
    float albedo[4];
    float emissive[4];
    float f0[4];
    float metalness;
    float roughness;
    std::int32_t albedoTex;
    std::int32_t emissiveTex;
};

struct GPUTexture {
    std::int32_t width;
    std::int32_t height;
    std::int32_t offset;
    std::int32_t pad0;
};

struct GPUCamera {
    float camPos[4];
    float camTarget[4];
    float camUp[4];
    float fov;
    float lensF;
    float lensD;
    float lensS;
    float lensH;
    float lensK;
    float seidelA;
    float seidelB;
    float seidelC;
    float seidelE;
    float seidelK;
    float sensorV;
    std::uint32_t width;
    std::uint32_t height;
    std::uint32_t sampleCount;
    std::uint32_t lensOn;
    std::uint32_t heatmap;
    std::uint32_t bounces;
};

struct GPUStage {
    std::uint32_t width;
    std::uint32_t height;
    std::uint32_t pixelCount;
    std::uint32_t bounce;
    std::uint32_t bounceCount;
    std::uint32_t sampleCount;
    std::uint32_t heatmap;
    std::uint32_t lensOn;
    std::uint32_t queued;
    std::uint32_t countFinish;
};

static_assert(sizeof(GPUNode) == 32, "node must be 32 bytes");
static_assert(alignof(GPUNode) == 4, "node alignment");
static_assert(offsetof(GPUNode, bmin) == 0, "node min");
static_assert(offsetof(GPUNode, leftFirst) == 12, "node leftFirst");
static_assert(offsetof(GPUNode, bmax) == 16, "node max");
static_assert(offsetof(GPUNode, count) == 28, "node count");
static_assert(sizeof(GPUIntersectTri) == 48, "intersection triangle");
static_assert(sizeof(GPUShadeTri) == 96, "shading triangle");
static_assert(sizeof(GPURayRec) == 24, "ray record");
static_assert(sizeof(GPUHitRec) == 20, "hit record");
static_assert(offsetof(GPUHitRec, instance) == 16, "hit instance is the last field");
static_assert(sizeof(GPUPath) == 32, "path record");
static_assert(sizeof(GPUInstance) == 144, "instance layout");
static_assert(sizeof(GPUMaterial) == 64, "material layout");
static_assert(sizeof(GPUTexture) == 16, "texture layout");

struct GPUWitness {
    std::uint32_t pixel;
    std::uint32_t sample;
    std::uint32_t bounce;
    std::uint32_t rngBefore;
    std::uint32_t rngAfter;
    float origin[3];
    float direction[3];
    std::int32_t hit;
    std::int32_t instance;
    std::int32_t primitive;
    float t;
    float u;
    float v;
    float throughput[3];
    std::uint32_t exitReason;
    float sum[3];
};

static_assert(sizeof(GPUWitness) == 96, "witness record");
static_assert(offsetof(GPUWitness, sum) == 84, "witness sum");
