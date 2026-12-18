#include "measure.hpp"
#include "metal_host.hpp"

#include <cmath>
#include <iostream>
#include <vector>

namespace {

double visibility(const std::vector<Ray>& rays, float zPlane) {
    double bright = 0.0;
    for (const Ray& ray : rays) {
        const float t = (zPlane - ray.origin.z) / ray.direction.z;
        const float x = ray.origin.x + t * ray.direction.x;
        if (x >= 0.0f) {
            bright += 1.0;
        }
    }
    return bright / static_cast<double>(rays.size());
}

double diameterAt(const Lens& lens, double sMm) {
    Scene scene;
    scene.camera.position = glm::vec3(0.0f);
    scene.camera.target = glm::vec3(0.0f, 0.0f, -1.0f);
    scene.camera.up = glm::vec3(0.0f, 1.0f, 0.0f);
    const int radial = 128;
    const int angular = 128;
    const double step = 1.0 / 16.0;
    const int steps = static_cast<int>(std::lround(80.0 / step));
    std::vector<double> profile;
    profile.reserve(static_cast<std::size_t>(steps) + 1u);
    const float zPlane = -static_cast<float>(sMm) / lens.mmPerSceneUnit;
    const int pupils = radial * angular;
    std::vector<float> packed;
    packed.reserve(static_cast<std::size_t>((steps + 1) * pupils * 4));
    for (int stepIndex = 0; stepIndex <= steps; ++stepIndex) {
        const double offset = -40.0 + static_cast<double>(stepIndex) * step;
        for (int j = 0; j < angular; ++j) {
            const float w = (static_cast<float>(j) + 0.5f) / static_cast<float>(angular);
            for (int i = 0; i < radial; ++i) {
                const float u = (static_cast<float>(i) + 0.5f) / static_cast<float>(radial);
                packed.push_back(static_cast<float>(1800.0 + offset));
                packed.push_back(1200.0f);
                packed.push_back(u);
                packed.push_back(w);
            }
        }
    }
    std::vector<Ray> rays;
    if (!generateRaysMetal(scene, 3600, 2400, &lens, packed, rays)) {
        return -1.0;
    }
    for (int stepIndex = 0; stepIndex <= steps; ++stepIndex) {
        const auto begin = rays.begin() + static_cast<std::ptrdiff_t>(stepIndex * pupils);
        profile.push_back(visibility(std::vector<Ray>(begin, begin + pupils), zPlane));
    }
    double moment = 0.0;
    double weight = 0.0;
    for (std::size_t i = 0; i + 1 < profile.size(); ++i) {
        const double w = profile[i + 1] - profile[i];
        const double mid = -40.0 + (static_cast<double>(i) + 0.5) * step;
        moment += w * mid;
        weight += w;
    }
    const double centroid = weight == 0.0 ? 0.0 : moment / weight;
    double variance = 0.0;
    for (std::size_t i = 0; i + 1 < profile.size(); ++i) {
        const double w = (profile[i + 1] - profile[i]) / weight;
        const double mid = -40.0 + (static_cast<double>(i) + 0.5) * step;
        variance += w * (mid - centroid) * (mid - centroid);
    }
    return 4.0 * std::sqrt(std::max(variance, 0.0));
}

}  // namespace

int main() {
    Lens lens;
    std::string error;
    if (!parseLensOption("50,25,2000,24,10", lens, error)) {
        std::cerr << error << "\n";
        return 1;
    }
    Scene scene;
    scene.camera.position = glm::vec3(0.0f);
    scene.camera.target = glm::vec3(0.0f, 0.0f, -1.0f);
    scene.camera.up = glm::vec3(0.0f, 1.0f, 0.0f);
    const float samples[][4] = {{1800, 1200, 0, 0}, {1800, 1200, 1, 0.25f}, {2100, 900, 0.5f, 0.5f}, {300, 2100, 0.2f, 0.8f}};
    std::vector<float> packed;
    for (const float* sample : samples) {
        packed.insert(packed.end(), sample, sample + 4);
    }
    std::vector<Ray> gpu;
    if (!generateRaysMetal(scene, 3600, 2400, &lens, packed, gpu)) {
        std::cerr << "generate failed\n";
        return 1;
    }
    for (std::size_t i = 0; i < gpu.size(); ++i) {
        const Ray cpu = lensRay(scene.camera, lens, 3600, 2400, samples[i][0], samples[i][1], samples[i][2], samples[i][3]);
        const float scaleO = std::max(1.0f, glm::length(cpu.origin));
        const float scaleD = 1.0f;
        if (glm::length(gpu[i].origin - cpu.origin) > 1e-4f * scaleO || glm::length(gpu[i].direction - cpu.direction) > 1e-4f * scaleD) {
            std::cerr << "ray " << i << " origin delta " << glm::length(gpu[i].origin - cpu.origin) << " direction delta "
                      << glm::length(gpu[i].direction - cpu.direction) << "\n";
            return 1;
        }
    }
    const double depths[] = {1000.0, 1250.0, 1600.0, 1980.0, 2000.0, 2500.0, 4000.0};
    const double predicted[] = {64.102564, 38.461538, 16.025641, 0.647501, 0.0, 12.820513, 32.051282};
    for (int i = 0; i < 7; ++i) {
        const double measured = diameterAt(lens, depths[i]);
        std::cout << "gpu_edge s " << depths[i] << " measured " << measured << " predicted " << predicted[i] << "\n";
        if (predicted[i] >= 2.0 && std::fabs(measured - predicted[i]) / predicted[i] > 0.02) {
            std::cerr << "gpu edge outside 2 percent\n";
            return 1;
        }
        if (predicted[i] < 2.0 && predicted[i] > 0.0) {
            continue;
        }
        if (predicted[i] == 0.0 && measured > 0.25) {
            std::cerr << "gpu focus too wide\n";
            return 1;
        }
    }
    std::cout << "ok\n";
    return 0;
}
