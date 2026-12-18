#pragma once

#include "camera.hpp"
#include "image.hpp"
#include "triangle.hpp"

#include <glm/glm.hpp>

#include <cstdint>
#include <vector>

struct Material {
    glm::vec3 albedo{1.0f};
    float metalness = 0.0f;
    float roughness = 0.01f;
    glm::vec3 emissive{0.0f};
};

// Single-thread CPU trace. The stream starts at `seed` and walks pixels in
// order, so two calls with the same arguments write the same image. Metalness
// is ignored until the specular lobe is wired; every hit takes the Lambertian
// weight, which is the albedo. A miss multiplies by `environment`.
void renderLambert(const Camera& camera,
                   Image& image,
                   const std::vector<Triangle>& triangles,
                   const Material& material,
                   int samples,
                   int bounces,
                   std::uint32_t seed,
                   const glm::vec3& environment);
