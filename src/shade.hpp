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
    glm::vec3 f0{0.04f};
    Image albedoTexture;
    Image emissiveTexture;

    glm::vec3 albedoAt(const glm::vec2& uv) const;
    glm::vec3 emissiveAt(const glm::vec2& uv) const;
};

// Single-thread CPU trace. The stream starts at `seed` and walks pixels in
// order, so two calls with the same arguments write the same image. Metalness
// of zero is Lambertian. Any other value is specular only. A miss multiplies
// by `environment`.
void renderCpu(const Camera& camera,
               Image& image,
               const std::vector<Triangle>& triangles,
               const Material& material,
               int samples,
               int bounces,
               std::uint32_t seed,
               const glm::vec3& environment);
