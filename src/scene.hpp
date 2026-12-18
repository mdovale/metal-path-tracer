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
    Image environment;
};

// Pixels where `index % stride == begin` share one PCG stream starting at `seed`.
// One thread uses begin 0 and stride 1, which walks every pixel in order.
void renderScene(const Scene& scene,
                 Image& image,
                 int samples,
                 int bounces,
                 std::uint32_t seed,
                 int pixelBegin = 0,
                 int pixelStride = 1,
                 bool heatmap = false,
                 bool reportProgress = false,
                 const Lens* lens = nullptr);

Scene makePreset(int preset);

// Returns the instance index, or -1 on a miss. `tests` counts BLAS and TLAS
// child-box entries and does not count triangle tests or either root.
int intersectScene(Ray& ray, const Scene& scene, Hit& hit, std::uint32_t& tests);
