#include "scene.hpp"

#include <algorithm>
#include <cstdint>
#include <iostream>
#include <thread>
#include <vector>

namespace {

int fail(const char* message) {
    std::cerr << message << "\n";
    return 1;
}

std::uint32_t maxTests(const Scene& scene, int width, int height) {
    const unsigned workers = std::max(1u, std::thread::hardware_concurrency());
    std::vector<std::uint32_t> partial(workers, 0u);
    std::vector<std::thread> pool;
    pool.reserve(workers);
    for (unsigned worker = 0; worker < workers; ++worker) {
        pool.emplace_back([&, worker]() {
            std::uint32_t localMax = 0;
            for (int y = static_cast<int>(worker); y < height; y += static_cast<int>(workers)) {
                for (int x = 0; x < width; ++x) {
                    Ray ray = primaryRay(scene.camera, static_cast<float>(width), static_cast<float>(height), static_cast<float>(x), static_cast<float>(y));
                    Hit hit;
                    std::uint32_t tests = 0;
                    intersectScene(ray, scene, hit, tests);
                    if (tests > localMax) {
                        localMax = tests;
                    }
                }
            }
            partial[worker] = localMax;
        });
    }
    for (std::thread& thread : pool) {
        thread.join();
    }
    return *std::max_element(partial.begin(), partial.end());
}

}  // namespace

int main() {
    const Scene room = makePreset(2);
    if (room.geometries[0].triangles.size() != 3828u || room.geometries[0].bvh.size() != 4899u || room.tlas.size() != 1u) {
        std::cerr << "scene 2 triangles " << room.geometries[0].triangles.size() << " blas " << room.geometries[0].bvh.size()
                  << " tlas " << room.tlas.size() << "\n";
        return fail("scene 2 counts");
    }
    const std::uint32_t roomTests = maxTests(room, 1500, 800);
    if (roomTests != 123u) {
        std::cerr << "scene 2 max tests " << roomTests << "\n";
        return fail("scene 2 max tests");
    }

    const Scene busts = makePreset(0);
    if (busts.geometries[0].triangles.size() != 505848u || busts.geometries[0].bvh.size() != 792591u || busts.tlas.size() != 5u) {
        std::cerr << "scene 0 triangles " << busts.geometries[0].triangles.size() << " blas " << busts.geometries[0].bvh.size()
                  << " tlas " << busts.tlas.size() << "\n";
        return fail("scene 0 counts");
    }
    const std::uint32_t bustTests = maxTests(busts, 1500, 800);
    if (bustTests != 267u) {
        std::cerr << "scene 0 max tests " << bustTests << "\n";
        return fail("scene 0 max tests");
    }

    const Scene scatter = makePreset(1);
    if (scatter.geometries[0].bvh.size() != 792591u || scatter.tlas.size() != 19819u || scatter.instances.size() != 10000u) {
        std::cerr << "scene 1 blas " << scatter.geometries[0].bvh.size() << " tlas " << scatter.tlas.size()
                  << " instances " << scatter.instances.size() << "\n";
        return fail("scene 1 counts");
    }
    const std::uint32_t scatterTests = maxTests(scatter, 1500, 800);
    if (scatterTests != 600u) {
        std::cerr << "scene 1 max tests " << scatterTests << "\n";
        return fail("scene 1 max tests");
    }

    std::cout << "ok\n";
    return 0;
}
