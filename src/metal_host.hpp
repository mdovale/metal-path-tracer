#pragma once

#include "image.hpp"
#include "scene.hpp"
#include "trace_config.hpp"

#include <cstdint>
#include <string>
#include <vector>

bool renderMetal(const Scene& scene, Image& image, int samples, int bounces, bool heatmap);
bool renderMetal(const Scene& scene,
                 Image& image,
                 const TraceRequest& request,
                 PackedBytes* bytes = nullptr,
                 std::vector<BounceProfile>* profile = nullptr,
                 std::uint32_t* completions = nullptr);

// Fills a qualification sentence. Returns false when hardware ray tracing cannot run.
bool metalHardwareNote(std::string& note, std::string& error);

bool intersectRaysMetal(const Scene& scene, const std::vector<Ray>& rays, std::vector<MetalHit>& hits, bool hardware);
bool captureWitness(const Scene& scene,
                    int width,
                    int height,
                    const std::vector<std::uint32_t>& pixels,
                    int samples,
                    int bounces,
                    const Lens* lens,
                    std::vector<WitnessEvent>& events);
// fragPupil holds fragX, fragY, pupilU, pupilW per ray.
bool generateRaysMetal(const Scene& scene,
                       int width,
                       int height,
                       const Lens* lens,
                       const std::vector<float>& fragPupil,
                       std::vector<Ray>& rays);
bool metalRoundTrip(std::string& error);
