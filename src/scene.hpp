#pragma once

#include "bvh.hpp"
#include "camera.hpp"
#include "shade.hpp"

#include <cstdint>
#include <vector>

struct Geometry {
    std::vector<Triangle> triangles;
    std::vector<glm::vec3> normals;
    std::vector<glm::vec2> texcoords;
    std::vector<BvhNode> bvh;
    Aabb local;
};

struct Instance {
    glm::mat4 invModel{1.0f};
    glm::mat4 normalMatrix{1.0f};
    Aabb world;
    glm::vec3 centroid{0.0f};
    int geometry = 0;
    int material = 0;
};

struct Scene {
    Camera camera;
    std::vector<Geometry> geometries;
    std::vector<Instance> instances;
    std::vector<Material> materials;
    std::vector<BvhNode> tlas;
};

Scene makePreset(int preset);

// Returns the instance index, or -1 on a miss. `tests` counts BLAS and TLAS
// child-box entries and does not count triangle tests or either root.
int intersectScene(Ray& ray, const Scene& scene, Hit& hit, std::uint32_t& tests);
