#include "bmp.hpp"
#include "metal_host.hpp"
#include "scene.hpp"

#include <chrono>
#include <cmath>
#include <cstdlib>
#include <iostream>
#include <string>
#include <unistd.h>

namespace {

TraceSchedule scheduleFrom(const std::string& name) {
    if (name == "fused") {
        return TraceSchedule::Fused;
    }
    if (name == "dense") {
        return TraceSchedule::Dense;
    }
    if (name == "compact") {
        return TraceSchedule::Compact;
    }
    if (name == "bucket") {
        return TraceSchedule::Bucket;
    }
    return TraceSchedule::Dense;
}

}  // namespace

int main(int argc, char** argv) {
    if (argc < 2) {
        std::cerr << "usage: bench_trace fused|dense|compact|bucket|profile [path tracer flags]\n";
        return EXIT_FAILURE;
    }
    const std::string mode(argv[1]);
    const bool profile = mode == "profile";
    int width = 750;
    int height = 400;
    int samples = 32;
    int bounces = 6;
    int preset = 0;
    bool heatmap = false;
    Lens lens;
    bool sawLens = false;
    optind = 2;
    int opt = 0;
    while ((opt = getopt(argc, argv, "w:h:s:b:p:aL:")) != -1) {
        switch (opt) {
        case 'w': width = std::atoi(optarg); break;
        case 'h': height = std::atoi(optarg); break;
        case 's': samples = std::atoi(optarg); break;
        case 'b': bounces = std::atoi(optarg); break;
        case 'p': preset = std::atoi(optarg); break;
        case 'a': heatmap = true; break;
        case 'L': {
            std::string error;
            if (!parseLensOption(optarg, lens, error)) {
                std::cerr << error << "\n";
                return EXIT_FAILURE;
            }
            sawLens = true;
            break;
        }
        default:
            return EXIT_FAILURE;
        }
    }
    if (heatmap) {
        samples = 1;
        bounces = 1;
    }
    Image image(width, height);
    const Scene scene = makePreset(preset);
    TraceRequest request;
    request.samples = samples;
    request.bounces = bounces;
    request.heatmap = heatmap;
    request.schedule = profile ? TraceSchedule::Dense : scheduleFrom(mode);
    request.lens = sawLens ? &lens : nullptr;
    request.profile = profile;
    PackedBytes bytes;
    std::vector<BounceProfile> rows;
    const auto start = std::chrono::steady_clock::now();
    if (!renderMetal(scene, image, request, &bytes, profile ? &rows : nullptr, nullptr)) {
        return EXIT_FAILURE;
    }
    const double seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
    std::cout << "\nRender time: " << std::floor(seconds * 1e4f) / 1e4f << " s\n";
    std::cerr << "schedule " << mode << " live_bytes " << bytes.total << " dispatches " << bytes.dispatches << "\n";
    if (profile) {
        for (std::size_t bounce = 0; bounce < rows.size(); ++bounce) {
            const BounceProfile& row = rows[bounce];
            std::cerr << "bounce " << bounce << " incoming " << row.incoming << " hits " << (row.terminatingHits + row.nextLive)
                      << " misses " << row.misses << " terminating " << row.terminatingHits << " next " << row.nextLive << "\n";
        }
    }
    if (!writeBmp("output.bmp", image)) {
        return EXIT_FAILURE;
    }
    return EXIT_SUCCESS;
}
