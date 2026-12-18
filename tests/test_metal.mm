#include "bvh.hpp"
#include "bmp.hpp"
#include "metal_host.hpp"
#include "triangle.hpp"

#include <glm/gtc/matrix_inverse.hpp>
#include <glm/gtc/matrix_transform.hpp>

#include <algorithm>
#include <cfloat>
#include <cmath>
#include <cstdint>
#include <iostream>
#include <string>
#include <vector>

namespace {

int fail(const std::string& message) {
    std::cerr << message << "\n";
    return 1;
}

bool closeTo(float got, float expected) {
    const float scale = std::max(1.0f, std::fabs(expected));
    return std::fabs(got - expected) <= 1e-5f * scale;
}

Triangle makeTri(glm::vec3 a, glm::vec3 b, glm::vec3 c) {
    Triangle triangle;
    triangle.v0 = a;
    triangle.v1 = b;
    triangle.v2 = c;
    triangle.centroid = (a + b + c) / 3.0f;
    return triangle;
}

void growBox(Aabb& box, const Triangle& triangle) {
    box.grow(triangle.v0);
    box.grow(triangle.v1);
    box.grow(triangle.v2);
}

Scene witnessScene() {
    Scene scene;
    Geometry far;
    far.triangles.push_back(makeTri({0, 0, 0}, {1, 0, 0}, {0, 1, 0}));
    far.triangles.push_back(makeTri({1, 0, 0}, {1, 1, 0}, {0, 1, 0}));
    far.bvh.resize(1);
    far.bvh[0].leftFirst = 0;
    far.bvh[0].count = 2;
    growBox(far.bvh[0].box, far.triangles[0]);
    growBox(far.bvh[0].box, far.triangles[1]);
    far.local = far.bvh[0].box;
    Geometry near;
    near.triangles.push_back(makeTri({0, 0, 0.5f}, {0.4f, 0, 0.5f}, {0, 0.4f, 0.5f}));
    near.bvh.resize(1);
    near.bvh[0].leftFirst = 0;
    near.bvh[0].count = 1;
    growBox(near.bvh[0].box, near.triangles[0]);
    near.local = near.bvh[0].box;
    scene.geometries.push_back(far);
    scene.geometries.push_back(near);
    scene.materials.resize(2);
    scene.materials[0].albedo = glm::vec3(0.2f, 0.4f, 0.6f);
    scene.materials[1].albedo = glm::vec3(0.8f, 0.1f, 0.1f);
    auto add = [&](int geometry, const glm::mat4& model) {
        Instance instance;
        instance.geometry = geometry;
        instance.material = geometry;
        instance.invModel = glm::inverse(model);
        instance.normalMatrix = glm::transpose(instance.invModel);
        instance.world = scene.geometries[static_cast<std::size_t>(geometry)].local;
        scene.instances.push_back(instance);
    };
    add(0, glm::mat4(1.0f));
    add(0, glm::scale(glm::mat4(1.0f), glm::vec3(2.0f)));
    add(1, glm::mat4(1.0f));
    scene.tlas.resize(1);
    scene.tlas[0].leftFirst = 0;
    scene.tlas[0].count = static_cast<std::uint32_t>(scene.instances.size());
    for (const Instance& instance : scene.instances) {
        scene.tlas[0].box.grow(instance.world.min);
        scene.tlas[0].box.grow(instance.world.max);
    }
    scene.camera.position = glm::vec3(0.2f, 0.2f, 2.0f);
    scene.camera.target = glm::vec3(0.2f, 0.2f, 0.0f);
    return scene;
}

Ray rayTo(glm::vec3 origin, glm::vec3 direction) {
    Ray ray;
    ray.origin = origin;
    ray.direction = direction;
    ray.invDirection = 1.0f / direction;
    ray.t = FLT_MAX;
    return ray;
}

std::string pixelMessage(const char* pixel, int got, int expected) {
    if (got == expected) {
        return {};
    }
    return std::string("pixel ") + pixel + " primitive " + std::to_string(got) + " expected " + std::to_string(expected);
}

}  // namespace

int main() {
    std::string error;
    if (!metalRoundTrip(error)) {
        return fail(error.empty() ? "round trip" : error);
    }
    std::cout << "layout 32 48 96 24 20 32 96 144\n";
    std::cout << "tie rule: a later hit replaces the current one only when its distance is strictly smaller\n";

    Scene scene = witnessScene();
    const Ray rays[] = {
        rayTo({0.1f, 0.1f, 1.0f}, {0, 0, -1}),
        rayTo({0.5f, 0.5f, 1.0f}, {0, 0, -1}),
        rayTo({5, 5, 1}, {0, 0, -1}),
        rayTo({1.5f, 0.2f, 1.0f}, {0, 0, -1}),
        rayTo({0.99f, 0.005f, 1.0f}, {0, 0, -1}),
    };
    std::vector<Ray> inputs(std::begin(rays), std::end(rays));
    std::vector<Hit> cpu(inputs.size());
    for (std::size_t i = 0; i < inputs.size(); ++i) {
        std::uint32_t tests = 0;
        const int instance = intersectScene(inputs[i], scene, cpu[i], tests);
        cpu[i].instance = instance;
    }
    if (cpu[0].instance != 2 || cpu[0].index != 0) {
        return fail("occluder was not the nearer hit, instance " + std::to_string(cpu[0].instance));
    }
    if (cpu[3].instance != 1) {
        return fail("scaled instance missed, got " + std::to_string(cpu[3].instance));
    }
    if (cpu[1].index != 0 || cpu[1].instance != 0) {
        return fail("shared edge did not keep the earlier triangle");
    }
    if (cpu[2].instance != -1) {
        return fail("miss was reported as a hit");
    }
    std::string note;
    std::string hardwareError;
    if (metalHardwareNote(note, hardwareError)) {
        std::cout << "hardware " << note << "\n";
        std::vector<MetalHit> hardwareHits;
        if (!intersectRaysMetal(scene, inputs, hardwareHits, true)) {
            return fail("hardware explicit intersect");
        }
        const int interior[] = {0, 3, 4};
        for (int index : interior) {
            if (hardwareHits[index].instance != cpu[index].instance || hardwareHits[index].primitive != cpu[index].index ||
                !closeTo(hardwareHits[index].t, inputs[index].t) || !closeTo(hardwareHits[index].u, cpu[index].barycentric.x) ||
                !closeTo(hardwareHits[index].v, cpu[index].barycentric.y)) {
                return fail("interior hardware mismatch at pixel " + std::to_string(index) + " gpu " +
                            std::to_string(hardwareHits[index].instance) + ":" + std::to_string(hardwareHits[index].primitive) +
                            " t " + std::to_string(hardwareHits[index].t));
            }
        }
        if (hardwareHits[2].hit) {
            return fail("hardware reported a miss as a hit");
        }
        if (hardwareHits[1].instance != cpu[1].instance || hardwareHits[1].primitive != cpu[1].index) {
            std::cout << "edge tie differs, software instance " << cpu[1].instance << " primitive " << cpu[1].index
                      << " hardware " << hardwareHits[1].instance << " " << hardwareHits[1].primitive << "\n";
        }
    } else {
        std::cout << "hardware blocked: " << hardwareError << "\n";
    }
    std::vector<MetalHit> gpu;
    if (!intersectRaysMetal(scene, inputs, gpu, false)) {
        return fail("software explicit intersect");
    }
    for (std::size_t i = 0; i < inputs.size(); ++i) {
        if (gpu[i].instance != cpu[i].instance || gpu[i].primitive != cpu[i].index) {
            return fail("pixel " + std::to_string(i) + " id mismatch");
        }
        if (cpu[i].instance >= 0 && (!closeTo(gpu[i].t, inputs[i].t) || !closeTo(gpu[i].u, cpu[i].barycentric.x) || !closeTo(gpu[i].v, cpu[i].barycentric.y))) {
            return fail("pixel " + std::to_string(i) + " geometric mismatch");
        }
    }
    const std::string perturbed = pixelMessage("3", gpu[0].primitive, gpu[0].primitive + 1);
    if (perturbed.find("pixel 3") == std::string::npos) {
        return fail("perturbation did not name the pixel");
    }

    TraceRequest request;
    request.samples = 2;
    request.bounces = 2;
    request.schedule = TraceSchedule::Compact;
    request.countCompletions = true;
    Image first(17, 9);
    Image second(17, 9);
    std::uint32_t completions = 0;
    if (!renderMetal(scene, first, request, nullptr, nullptr, &completions) || !renderMetal(scene, second, request)) {
        return fail("small render");
    }
    if (completions != 17u * 9u * 2u) {
        return fail("completions " + std::to_string(completions));
    }
    for (float value : first.rgb) {
        if (!std::isfinite(value)) {
            return fail("nonfinite pixel");
        }
    }
    if (first.rgb != second.rgb) {
        return fail("compact replay changed");
    }
    request.schedule = TraceSchedule::Bucket;
    Image bucket(17, 9);
    if (!renderMetal(scene, bucket, request) || bucket.rgb != first.rgb) {
        return fail("bucket changed the image");
    }
    request.schedule = TraceSchedule::Compact;
    request.scrambleAfterBounce = 0;
    Image scrambled(17, 9);
    if (!renderMetal(scene, scrambled, request) || scrambled.rgb != first.rgb) {
        return fail("scrambled queue changed the image");
    }
    request.scrambleAfterBounce = -1;
    request.samples = 1;
    request.bounces = 1;
    Image one(1, 1);
    if (!renderMetal(scene, one, request)) {
        return fail("1x1");
    }
    for (float value : one.rgb) {
        if (!std::isfinite(value)) {
            return fail("1x1 nonfinite");
        }
    }

    const Scene preset = makePreset(2);
    const std::uint32_t width = 257;
    const std::uint32_t height = 129;
    const std::uint32_t probes[] = {128u + 64u * width, 64u + 32u * width, 192u + 32u * width, 64u + 96u * width, 192u + 96u * width};
    std::vector<std::uint32_t> pixels(std::begin(probes), std::end(probes));
    std::vector<WitnessEvent> firstPass;
    std::vector<WitnessEvent> secondPass;
    if (!captureWitness(preset, static_cast<int>(width), static_cast<int>(height), pixels, 2, 2, nullptr, firstPass) ||
        !captureWitness(preset, static_cast<int>(width), static_cast<int>(height), pixels, 2, 2, nullptr, secondPass)) {
        return fail("witness");
    }
    if (firstPass.empty() || firstPass.size() != secondPass.size()) {
        return fail("witness length");
    }
    for (std::size_t i = 0; i < firstPass.size(); ++i) {
        const WitnessEvent& a = firstPass[i];
        const WitnessEvent& b = secondPass[i];
        if (a.pixel != b.pixel || a.rngBefore != b.rngBefore || a.rngAfter != b.rngAfter || a.instance != b.instance || a.primitive != b.primitive || a.exitReason != b.exitReason) {
            return fail("witness replay diverged");
        }
        std::cout << "witness pixel " << a.pixel << " sample " << a.sample << " bounce " << a.bounce
                  << " rng " << a.rngBefore << " " << a.rngAfter << " hit " << a.hit << " instance " << a.instance
                  << " primitive " << a.primitive << " t " << a.t << " exit " << a.exitReason << "\n";
    }
    std::cout << "ok\n";
    return 0;
}
