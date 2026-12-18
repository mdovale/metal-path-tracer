#pragma once

#include "image.hpp"
#include "scene.hpp"

// Returns false when the device or the shader library cannot be created.
bool renderMetal(const Scene& scene, Image& image, int samples, int bounces, bool heatmap);
