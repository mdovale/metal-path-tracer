#pragma once

#include "camera.hpp"
#include "triangle.hpp"

#include <glm/glm.hpp>

#include <cstdint>
#include <vector>

struct Aabb {
    glm::vec3 min{FLT_MAX};
    glm::vec3 max{-FLT_MAX};

    void grow(const glm::vec3& point);
    void grow(const Aabb& other);
    float area() const;
};

struct BvhNode {
    Aabb box;
    std::uint32_t leftFirst = 0;
    std::uint32_t count = 0;
};

struct BuildPrim {
    glm::vec3 bmin{0.0f};
    glm::vec3 bmax{0.0f};
    glm::vec3 centroid{0.0f};
};

struct BvhBuild {
    std::vector<BvhNode> nodes;
    // Slot i of the reordered primitive array comes from old index order[i].
    std::vector<std::uint32_t> order;
};

BvhBuild buildBvh(const std::vector<BuildPrim>& prims);

// `tests` counts non-root nodes entered through a successful child box test.
void intersectBvh(Ray& ray,
                  const BvhNode* nodes,
                  const Triangle* triangles,
                  Hit& hit,
                  std::uint32_t& tests);
