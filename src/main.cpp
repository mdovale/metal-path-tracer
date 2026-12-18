#include "bmp.hpp"
#include "camera.hpp"
#include "color.hpp"
#include "metal_host.hpp"
#include "scene.hpp"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <iostream>
#include <string>
#include <thread>
#include <unistd.h>
#include <vector>

namespace {

void printHelp() {
    std::cout << "Options\n-d\t0: Metal (default), 1: CPU\n-w\t<width>\n-h\t<height>\n-s\t<samples>\n-t\t<threads>\n-b\t<bounces>\n-p\t<0|1|2>\tpreset scene\n-a\trender BVH heat map (only main ray, single sample, no jitter)\n-L\t<f,D,S,H,k>\tthin lens, millimetres and mm per scene unit\n";
}

}  // namespace

int main(int argc, char** argv) {
    int width = 750;
    int height = 400;
    int samples = 32;
    int bounces = 6;
    int threads = 10;
    int preset = 0;
    bool heatmap = false;
    bool useMetal = true;
    bool sawLens = false;
    Lens lens;

    int opt = 0;
    while ((opt = getopt(argc, argv, " w:h:s:b:t:p:ad:L:")) != -1) {
        switch (opt) {
        case 'w':
            width = std::atoi(optarg);
            continue;
        case 'h':
            height = std::atoi(optarg);
            continue;
        case 's':
            samples = std::atoi(optarg);
            continue;
        case 'b':
            bounces = std::atoi(optarg);
            continue;
        case 't':
            threads = std::atoi(optarg);
            continue;
        case 'p':
            preset = std::atoi(optarg);
            continue;
        case 'a':
            heatmap = true;
            continue;
        case 'd':
            useMetal = std::atoi(optarg) == 0;
            continue;
        case 'L': {
            std::string error;
            if (!parseLensOption(optarg, lens, error)) {
                std::cerr << error << "\n";
                return EXIT_FAILURE;
            }
            sawLens = true;
            continue;
        }
        default:
            printHelp();
            return EXIT_SUCCESS;
        }
    }

    if (sawLens && useMetal && !heatmap) {
        std::cerr << "Metal lens beauty is not available yet\n";
        return EXIT_FAILURE;
    }
    if (heatmap) {
        samples = 1;
        bounces = 1;
    }
    if (useMetal) {
        threads = 1;
        std::cout << "Rendering using Metal" << std::endl;
    } else {
        std::cout << "Rendering using CPU" << std::endl;
    }

    std::cout << "\nDimensions: [" << width << ", " << height << "]\tSamples: " << samples << "\tBounces: " << bounces
              << "\tThreads: " << threads << std::endl
              << std::endl;

    Image image(width, height);
    const Scene scene = makePreset(preset);

    const auto start = std::chrono::steady_clock::now();
    if (useMetal) {
        if (!renderMetal(scene, image, samples, bounces, heatmap)) {
            return EXIT_FAILURE;
        }
    } else {
        const int workerCount = threads < 1 ? 0 : threads;
        std::vector<std::thread> pool;
        pool.reserve(static_cast<std::size_t>(workerCount));
        for (int worker = 0; worker < workerCount; ++worker) {
            pool.emplace_back([&, worker]() {
                renderScene(scene, image, samples, bounces, 1031u, worker, workerCount, heatmap, worker == 0, sawLens ? &lens : nullptr);
            });
        }
        for (std::thread& worker : pool) {
            worker.join();
        }
    }
    const double seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
    std::cout << "\nRender time: " << std::floor(seconds * 1e4f) / 1e4f << " s\n";

    if (heatmap) {
        float maxTests = 0.0f;
        for (std::size_t i = 0; i < image.rgb.size(); i += 3) {
            maxTests = std::max(maxTests, image.rgb[i]);
        }
        std::cout << "Maximum BVH tests: " << maxTests << std::endl;
        if (maxTests > 0.0f) {
            for (int y = 0; y < image.height; ++y) {
                for (int x = 0; x < image.width; ++x) {
                    float red = 0.0f;
                    float green = 0.0f;
                    float blue = 0.0f;
                    image.get(x, y, red, green, blue);
                    if (red > 0.0f) {
                        const glm::vec3 color = afmhot(red / maxTests);
                        image.set(x, y, color.x, color.y, color.z);
                    }
                }
            }
        }
    }

    if (!writeBmp("output.bmp", image)) {
        std::cerr << "Failed to write output.bmp\n";
        return EXIT_FAILURE;
    }
    std::cout << "Output result to output.bmp" << std::endl;
    return EXIT_SUCCESS;
}
