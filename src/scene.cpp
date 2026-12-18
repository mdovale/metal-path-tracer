#include "scene.hpp"

#include "load.hpp"
#include "rng.hpp"

#include <glm/gtc/matrix_transform.hpp>

#include <chrono>
#include <cmath>
#include <cstdlib>
#include <iostream>
#include <utility>

namespace {

constexpr double kPi = 3.14159265358979323846;

double elapsedSeconds(std::chrono::steady_clock::time_point start) {
    return std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
}

glm::vec3 hsv(float t) {
    const glm::vec3 c0(0.834511f, -0.153764f, -0.139860f);
    const glm::vec3 c1(8.297883f, 13.629371f, 7.673034f);
    const glm::vec3 c2(-80.602944f, -80.577977f, -90.865764f);
    const glm::vec3 c3(245.028545f, 291.294154f, 390.181844f);
    const glm::vec3 c4(-376.406597f, -575.667879f, -714.180803f);
    const glm::vec3 c5(306.639709f, 538.472148f, 596.580595f);
    const glm::vec3 c6(-102.934273f, -187.108098f, -189.286489f);
    return glm::clamp(c0 + t * (c1 + t * (c2 + t * (c3 + t * (c4 + t * (c5 + t * c6))))), 0.0f, 1.0f);
}

template <typename T>
std::vector<T> reorder(const std::vector<T>& values, const std::vector<std::uint32_t>& order, std::uint32_t group = 1u) {
    std::vector<T> out(values.size());
    for (std::uint32_t i = 0; i < order.size(); ++i) {
        for (std::uint32_t j = 0; j < group; ++j) {
            out[group * i + j] = values[group * order[i] + j];
        }
    }
    return out;
}

void buildGeometry(Geometry& geometry) {
    const auto start = std::chrono::steady_clock::now();
    std::vector<BuildPrim> prims(geometry.triangles.size());
    for (std::size_t i = 0; i < geometry.triangles.size(); ++i) {
        prims[i].bmin = triangleMin(geometry.triangles[i]);
        prims[i].bmax = triangleMax(geometry.triangles[i]);
        prims[i].centroid = geometry.triangles[i].centroid;
    }
    const BvhBuild built = buildBvh(prims);
    geometry.triangles = reorder(geometry.triangles, built.order);
    if (geometry.normals.size() == geometry.triangles.size() * 3u) {
        geometry.normals = reorder(geometry.normals, built.order, 3u);
    }
    if (geometry.texcoords.size() == geometry.triangles.size() * 3u) {
        geometry.texcoords = reorder(geometry.texcoords, built.order, 3u);
    }
    geometry.bvh = std::move(built.nodes);
    geometry.local = geometry.bvh.front().box;
    std::cout << "BVH build time: " << std::floor(elapsedSeconds(start) * 1e4f) / 1e4f << " s\n";
    std::cout << "Nodes: " << geometry.bvh.size() << std::endl;
}

void placeInstance(Instance& instance, const Geometry& geometry, const glm::vec3& translation, const glm::vec3& rotation, float scale) {
    glm::mat4 model(1.0f);
    model = glm::scale(model, glm::vec3(scale));
    model = glm::rotate(model, rotation.x, glm::vec3(1.0f, 0.0f, 0.0f));
    model = glm::rotate(model, rotation.y, glm::vec3(0.0f, 1.0f, 0.0f));
    model = glm::rotate(model, rotation.z, glm::vec3(0.0f, 0.0f, 1.0f));
    model = glm::translate(model, glm::vec3(glm::inverse(model) * glm::vec4(translation, 1.0f)));
    const glm::vec3 center = geometry.local.min + 0.5f * (geometry.local.max - geometry.local.min);
    model = glm::translate(model, -center);
    instance.invModel = glm::inverse(model);
    instance.normalMatrix = glm::transpose(instance.invModel);

    instance.world = Aabb{};
    const glm::vec3 c = geometry.local.min;
    const glm::vec3 d = geometry.local.max;
    const glm::vec3 corners[8] = {
        {c.x, c.y, c.z}, {c.x, d.y, c.z}, {c.x, c.y, d.z}, {c.x, d.y, d.z},
        {d.x, c.y, c.z}, {d.x, d.y, c.z}, {d.x, c.y, d.z}, {d.x, d.y, d.z},
    };
    for (const glm::vec3& corner : corners) {
        instance.world.grow(glm::vec3(model * glm::vec4(corner, 1.0f)));
    }
    instance.centroid = instance.world.min + 0.5f * (instance.world.max - instance.world.min);
}

void buildTlas(Scene& scene) {
    const auto start = std::chrono::steady_clock::now();
    std::vector<BuildPrim> prims(scene.instances.size());
    for (std::size_t i = 0; i < scene.instances.size(); ++i) {
        prims[i].bmin = scene.instances[i].world.min;
        prims[i].bmax = scene.instances[i].world.max;
        prims[i].centroid = scene.instances[i].centroid;
    }
    const BvhBuild built = buildBvh(prims);
    scene.instances = reorder(scene.instances, built.order);
    scene.tlas = built.nodes;
    std::cout << "\nTLAS build time: " << std::floor(elapsedSeconds(start) * 1e4f) / 1e4f << " s\n";
    std::cout << "TLAS nodes: " << scene.tlas.size() << std::endl;
}

void finishObjects(Scene& scene, std::chrono::steady_clock::time_point objectStart) {
    std::cout << "\nObject processing time: " << std::floor(elapsedSeconds(objectStart) * 1e4f) / 1e4f << " s\n";
    buildTlas(scene);
}

void addStl(Scene& scene) {
    Geometry geometry;
    geometry.triangles = loadStl(siblingAsset("models/bust-of-menelaus.stl"));
    buildGeometry(geometry);
    scene.geometries.push_back(std::move(geometry));
}

void finishCamera(Camera& camera, const glm::vec3& position) {
    camera.position = position;
    camera.target = glm::vec3(0.0f);
    camera.up = glm::vec3(0.0f, 1.0f, 0.0f);
    camera.fieldOfViewDegrees = 45.0f;
}

}  // namespace

Scene makePreset(int preset) {
    const auto objectStart = std::chrono::steady_clock::now();
    Scene scene;
    scene.environment = loadHdr(siblingAsset("environment/evening_road_01_puresky_2k.hdr"));
    if (preset == 0) {
        finishCamera(scene.camera, 200.0f * glm::vec3(-1.0f, 0.2f, 0.05f));
        addStl(scene);
        scene.materials.resize(3);
        scene.materials[0].albedo = glm::vec3(1.0f, 0.8f, 0.6f);
        scene.materials[0].metalness = 1.0f;
        scene.materials[0].roughness = 0.05f;
        scene.materials[1].albedo = glm::vec3(1.0f);
        scene.materials[2].albedo = glm::vec3(0.1f, 0.7f, 0.4f);
        scene.materials[2].metalness = 1.0f;
        scene.materials[2].roughness = 0.2f;

        const float rx = -0.5f * static_cast<float>(kPi);
        scene.instances.resize(3);
        placeInstance(scene.instances[0], scene.geometries[0], glm::vec3(0.0f, 0.0f, -90.0f), glm::vec3(rx, 0.0f, 0.0f), 0.85f);
        placeInstance(scene.instances[1], scene.geometries[0], glm::vec3(0.0f), glm::vec3(rx, 0.0f, 0.0f), 1.0f);
        placeInstance(scene.instances[2], scene.geometries[0], glm::vec3(0.0f, 0.0f, 90.0f), glm::vec3(rx, 0.0f, -0.3f * static_cast<float>(kPi)), 0.8f);
        scene.instances[0].material = 0;
        scene.instances[1].material = 1;
        scene.instances[2].material = 2;
        scene.instances[0].geometry = 0;
        scene.instances[1].geometry = 0;
        scene.instances[2].geometry = 0;
        finishObjects(scene, objectStart);
        return scene;
    }

    if (preset == 1) {
        finishCamera(scene.camera, 500.0f * glm::vec3(1.0f, 0.2f, -0.15f));
        addStl(scene);
        scene.materials.resize(2);
        scene.materials[0].albedo = glm::vec3(1.0f, 0.8f, 0.6f);
        scene.materials[0].metalness = 1.0f;
        scene.materials[0].roughness = 0.05f;
        scene.materials[1].albedo = glm::vec3(1.0f);
        std::uint32_t rng = 7142u;
        for (int i = 0; i < 10; ++i) {
            scene.materials.emplace_back();
            scene.materials[static_cast<std::size_t>(i)].albedo = hsv(static_cast<float>(i) / 10.0f);
            scene.materials[static_cast<std::size_t>(i)].metalness = randomFloat(rng) > 0.7f ? 1.0f : 0.0f;
        }
        const float rx = -0.5f * static_cast<float>(kPi);
        scene.instances.resize(10000);
        for (int i = 0; i < 10000; ++i) {
            const int material = static_cast<int>(std::floor(randomFloat(rng) * static_cast<float>(scene.materials.size())));
            const float rotY = static_cast<float>(2.0 * kPi) * randomFloat(rng);
            const float rotZ = static_cast<float>(kPi) * randomFloat(rng);
            const glm::vec3 position = 700.0f * (2.0f * randomVec3(rng) - 1.0f);
            placeInstance(scene.instances[static_cast<std::size_t>(i)], scene.geometries[0], position, glm::vec3(rx, rotY, rotZ), 0.2f);
            scene.instances[static_cast<std::size_t>(i)].geometry = 0;
            scene.instances[static_cast<std::size_t>(i)].material = material;
        }
        finishObjects(scene, objectStart);
        return scene;
    }

    if (preset == 2) {
        finishCamera(scene.camera, glm::vec3(0.5f, 0.35f, -1.0f));
        MeshData loaded = loadObj(siblingAsset("models/viking-room/viking_room.obj"));
        Geometry geometry;
        geometry.triangles = std::move(loaded.triangles);
        geometry.normals = std::move(loaded.normals);
        geometry.texcoords = std::move(loaded.texcoords);
        buildGeometry(geometry);
        scene.geometries.push_back(std::move(geometry));
        scene.materials.resize(1);
        scene.materials[0].emissive = glm::vec3(1.0f);
        scene.materials[0].albedoTexture = loadTexture(siblingAsset("models/viking-room/albedo.png"));
        scene.materials[0].emissiveTexture = loadTexture(siblingAsset("models/viking-room/emissive.png"));
        scene.instances.resize(1);
        const float rx = static_cast<float>(-0.5f * kPi);
        const float rz = static_cast<float>(0.15f * kPi);
        placeInstance(scene.instances[0], scene.geometries[0], glm::vec3(0.0f), glm::vec3(rx, 0.0f, rz), 1.0f);
        scene.instances[0].geometry = 0;
        scene.instances[0].material = 0;
        finishObjects(scene, objectStart);
        return scene;
    }

    std::cout << "Scene " << preset << " is not defined\n";
    std::exit(1);
}

namespace {

void intersectInstance(Ray& ray, const Instance& instance, const Geometry& geometry, Hit& hit, std::uint32_t& tests) {
    Ray local = ray;
    local.origin = glm::vec3(instance.invModel * glm::vec4(ray.origin, 1.0f));
    local.direction = glm::vec3(instance.invModel * glm::vec4(ray.direction, 0.0f));
    local.invDirection = 1.0f / local.direction;
    intersectBvh(local, geometry.bvh.data(), geometry.triangles.data(), hit, tests);
    ray.t = local.t;
}

}  // namespace

int intersectScene(Ray& ray, const Scene& scene, Hit& hit, std::uint32_t& tests) {
    if (scene.tlas.empty()) {
        return -1;
    }
    BvhNode node = scene.tlas[0];
    std::uint32_t stack[32];
    std::uint8_t stackIndex = 0;
    int instanceIndex = -1;
    float closest = FLT_MAX;
    while (true) {
        if (node.count > 0u) {
            for (std::uint32_t i = 0; i < node.count; ++i) {
                const std::uint32_t index = node.leftFirst + i;
                intersectInstance(ray, scene.instances[index], scene.geometries[static_cast<std::size_t>(scene.instances[index].geometry)], hit, tests);
                if (ray.t < closest) {
                    closest = ray.t;
                    instanceIndex = static_cast<int>(index);
                    hit.instance = instanceIndex;
                }
            }
            if (stackIndex == 0u) {
                break;
            }
            node = scene.tlas[stack[--stackIndex]];
            continue;
        }

        std::uint32_t first = node.leftFirst;
        std::uint32_t second = first + 1u;
        const auto slab = [](const Ray& rayIn, const Aabb& box) {
            const glm::vec3 t1 = (box.min - rayIn.origin) * rayIn.invDirection;
            const glm::vec3 t2 = (box.max - rayIn.origin) * rayIn.invDirection;
            const float tmin = std::max(std::max(std::min(t1.x, t2.x), std::min(t1.y, t2.y)), std::min(t1.z, t2.z));
            const float tmax = std::min(std::min(std::max(t1.x, t2.x), std::max(t1.y, t2.y)), std::max(t1.z, t2.z));
            if (tmax >= tmin && tmin < rayIn.t && tmax > 0.0f) {
                return tmin;
            }
            return FLT_MAX;
        };
        float distFirst = slab(ray, scene.tlas[first].box);
        float distSecond = slab(ray, scene.tlas[second].box);
        if (distFirst > distSecond) {
            std::swap(distFirst, distSecond);
            std::swap(first, second);
        }
        if (distFirst == FLT_MAX) {
            if (stackIndex == 0u) {
                break;
            }
            node = scene.tlas[stack[--stackIndex]];
            continue;
        }
        node = scene.tlas[first];
        tests += 1u;
        if (distSecond != FLT_MAX) {
            tests += 1u;
            stack[stackIndex++] = second;
        }
    }
    return instanceIndex;
}
