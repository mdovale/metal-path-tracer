#include "scene.hpp"

#include <cmath>
#include <iostream>

namespace {

int fail(const char* message) {
    std::cerr << message << "\n";
    return 1;
}

bool same(const Image& a, const Image& b) {
    return a.width == b.width && a.height == b.height && a.rgb == b.rgb;
}

bool anyFiniteColor(const Image& image) {
    for (std::size_t i = 0; i < image.rgb.size(); i += 3) {
        if (image.rgb[i] > 0.0f || image.rgb[i + 1] > 0.0f || image.rgb[i + 2] > 0.0f) {
            return true;
        }
    }
    return false;
}

}  // namespace

int main() {
    const Scene room = makePreset(2);
    if (room.geometries[0].bvh.size() != 4899u || room.tlas.size() != 1u || room.environment.width != 2048) {
        return fail("scene 2 counts");
    }
    Image first(24, 16);
    Image second(24, 16);
    renderScene(room, first, 2, 3, 1031u, 0, 1);
    renderScene(room, second, 2, 3, 1031u, 0, 1);
    if (!same(first, second) || !anyFiniteColor(first)) {
        return fail("scene 2 frame");
    }
    bool varied = false;
    for (int i = 3; i < static_cast<int>(first.rgb.size()); i += 3) {
        if (first.rgb[static_cast<std::size_t>(i)] != first.rgb[0]) {
            varied = true;
            break;
        }
    }
    if (!varied) {
        return fail("scene 2 is flat");
    }

    const Scene busts = makePreset(0);
    if (busts.geometries[0].bvh.size() != 792591u || busts.tlas.size() != 5u) {
        return fail("scene 0 counts");
    }
    Image bust(16, 8);
    Image bustAgain(16, 8);
    renderScene(busts, bust, 1, 2, 1031u, 0, 1);
    renderScene(busts, bustAgain, 1, 2, 1031u, 0, 1);
    if (!same(bust, bustAgain) || !anyFiniteColor(bust)) {
        return fail("scene 0 frame");
    }

    const Scene scatter = makePreset(1);
    if (scatter.tlas.size() != 19819u || scatter.instances.size() != 10000u) {
        return fail("scene 1 counts");
    }
    Image field(12, 8);
    Image fieldAgain(12, 8);
    renderScene(scatter, field, 1, 1, 1031u, 0, 1);
    renderScene(scatter, fieldAgain, 1, 1, 1031u, 0, 1);
    if (!same(field, fieldAgain)) {
        return fail("scene 1 frame");
    }

    std::cout << "ok\n";
    return 0;
}
