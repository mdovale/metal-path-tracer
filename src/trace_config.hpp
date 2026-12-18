#pragma once

#include "camera.hpp"

#include <cstdint>

enum class TraceSchedule { Fused, Dense, Compact, Bucket };
enum class TraceBackend { Software, Hardware };

struct TraceRequest {
    int samples = 1;
    int bounces = 1;
    bool heatmap = false;
    TraceSchedule schedule = TraceSchedule::Dense;
    TraceBackend backend = TraceBackend::Software;
    const Lens* lens = nullptr;
    bool countCompletions = false;
    bool profile = false;
    int scrambleAfterBounce = -1;
};

TraceSchedule productionSchedule();

struct PackedBytes {
    std::uint64_t nodes = 0;
    std::uint64_t intersectTris = 0;
    std::uint64_t shadeTris = 0;
    std::uint64_t instances = 0;
    std::uint64_t materials = 0;
    std::uint64_t textures = 0;
    std::uint64_t texels = 0;
    std::uint64_t paths = 0;
    std::uint64_t rays = 0;
    std::uint64_t hits = 0;
    std::uint64_t image = 0;
    std::uint64_t scratch = 0;
    std::uint64_t total = 0;
    int dispatches = 0;
};

struct BounceProfile {
    std::uint32_t incoming = 0;
    std::uint32_t hits = 0;
    std::uint32_t misses = 0;
    std::uint32_t terminatingHits = 0;
    std::uint32_t nextLive = 0;
    std::uint32_t histogram[1024] = {};
};

struct WitnessEvent {
    std::uint32_t pixel = 0;
    std::uint32_t sample = 0;
    std::uint32_t bounce = 0;
    std::uint32_t rngBefore = 0;
    std::uint32_t rngAfter = 0;
    float origin[3] = {};
    float direction[3] = {};
    std::int32_t hit = 0;
    std::int32_t instance = -1;
    std::int32_t primitive = -1;
    float t = 0.0f;
    float u = 0.0f;
    float v = 0.0f;
    float throughput[3] = {};
    std::uint32_t exitReason = 0;
    float sum[3] = {};
};

struct MetalHit {
    float t = 0.0f;
    float u = 0.0f;
    float v = 0.0f;
    std::int32_t primitive = -1;
    std::int32_t instance = -1;
    bool hit = false;
};
