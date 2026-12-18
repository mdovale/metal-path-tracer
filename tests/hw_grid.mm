#include "metal_host.hpp"

#include <cmath>
#include <iostream>
#include <vector>

int main() {
    const Scene scene = makePreset(2);
    const int width = 160;
    const int height = 96;
    std::vector<Ray> rays;
    rays.reserve(static_cast<std::size_t>(width * height));
    for (int y = 0; y < height; ++y) {
        for (int x = 0; x < width; ++x) {
            rays.push_back(primaryRay(scene.camera, static_cast<float>(width), static_cast<float>(height), static_cast<float>(x), static_cast<float>(y)));
        }
    }
    std::vector<Hit> cpu(rays.size());
    for (std::size_t i = 0; i < rays.size(); ++i) {
        std::uint32_t tests = 0;
        cpu[i].instance = intersectScene(rays[i], scene, cpu[i], tests);
    }
    std::vector<MetalHit> hardware;
    if (!intersectRaysMetal(scene, rays, hardware, true)) {
        std::cerr << "hardware grid failed\n";
        return 1;
    }
    int idDiff = 0;
    int missDiff = 0;
    int bary = 0;
    float worstT = 0.0f;
    std::size_t worst = 0;
    for (std::size_t i = 0; i < rays.size(); ++i) {
        const bool cpuHit = cpu[i].instance >= 0;
        if (cpuHit != hardware[i].hit || (cpuHit && (hardware[i].instance != cpu[i].instance || hardware[i].primitive != cpu[i].index))) {
            ++idDiff;
            if (cpuHit != hardware[i].hit) {
                ++missDiff;
            }
        } else if (cpuHit) {
            const float dt = std::fabs(hardware[i].t - rays[i].t);
            const float du = std::fabs(hardware[i].u - cpu[i].barycentric.x);
            const float dv = std::fabs(hardware[i].v - cpu[i].barycentric.y);
            if (dt > worstT) {
                worstT = dt;
                worst = i;
            }
            if (du > 1e-3f || dv > 1e-3f || dt > 1e-3f) {
                ++bary;
            }
        }
    }
    std::cout << "rays " << rays.size() << " id " << idDiff << " miss " << missDiff << " loose_geom " << bary << " worst_t " << worstT
              << " at " << (worst % static_cast<std::size_t>(width)) << "," << (worst / static_cast<std::size_t>(width)) << "\n";
    if (idDiff > 0) {
        for (std::size_t i = 0; i < rays.size(); ++i) {
            const bool cpuHit = cpu[i].instance >= 0;
            if (cpuHit != hardware[i].hit || (cpuHit && hardware[i].primitive != cpu[i].index)) {
                std::cout << "ray " << (i % width) << "," << (i / width) << " cpu " << cpu[i].instance << ":" << cpu[i].index
                          << " hw " << hardware[i].instance << ":" << hardware[i].primitive << "\n";
                if (--idDiff == 0 || idDiff < 5) {
                    break;
                }
            }
        }
    }
    return 0;
}
