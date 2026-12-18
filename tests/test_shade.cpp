#include "bmp.hpp"
#include "camera.hpp"
#include "rng.hpp"
#include "shade.hpp"
#include "tonemap.hpp"
#include "triangle.hpp"

#include <cmath>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <vector>

namespace {

int fail(const char* message) {
    std::cerr << message << "\n";
    return 1;
}

Triangle cover() {
    Triangle triangle;
    triangle.v0 = glm::vec3(-2.0f, -2.0f, 0.0f);
    triangle.v1 = glm::vec3(2.0f, -2.0f, 0.0f);
    triangle.v2 = glm::vec3(0.0f, 2.0f, 0.0f);
    triangle.centroid = (triangle.v0 + triangle.v1 + triangle.v2) / 3.0f;
    return triangle;
}

std::vector<std::uint8_t> readFile(const std::filesystem::path& path) {
    std::ifstream in(path, std::ios::binary);
    return std::vector<std::uint8_t>((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
}

}  // namespace

int main() {
    std::uint32_t state = 1031u;
    if (pcgHash(state) != 661108014u) {
        return fail("pcg hash");
    }
    state = 1031u;
    const float first = randomFloat(state);
    const float expected = static_cast<float>(661108014.0 * (1.0 / 4294967296.0));
    if (first != expected) {
        return fail("pcg float");
    }

    const Camera camera;
    const Triangle triangle = cover();
    Ray axis = primaryRay(camera, 32.0f, 16.0f, 16.0f, 8.0f);
    glm::vec2 bary(0.0f);
    const float t = intersectTriangle(axis, triangle, bary);
    if (!(t < FLT_MAX) || std::fabs(t - glm::length(camera.position)) > 1e-4f) {
        return fail("axis miss");
    }
    const glm::vec3 hitPoint = axis.origin + axis.direction * t;
    if (glm::length(hitPoint) > 1e-4f) {
        return fail("axis hit point");
    }

    Material material;
    material.albedo = glm::vec3(0.8f, 0.4f, 0.2f);
    Image once(32, 16);
    renderCpu(camera, once, {triangle}, material, 1, 1, 1031u, glm::vec3(0.0f));
    float r = 0.0f;
    float g = 0.0f;
    float b = 0.0f;
    once.get(16, 8, r, g, b);
    const glm::vec3 mapped = tonemap(material.albedo);
    if (r != mapped.x || g != mapped.y || b != mapped.z) {
        return fail("lambert weight");
    }

    Image empty(8, 4);
    renderCpu(camera, empty, {}, material, 1, 1, 1031u, glm::vec3(0.0f));
    empty.get(0, 0, r, g, b);
    if (r != 0.0f || g != 0.0f || b != 0.0f) {
        return fail("miss is black");
    }

    const std::filesystem::path root = std::filesystem::temp_directory_path() / "mpt-shade";
    const std::filesystem::path aDir = root / "a";
    const std::filesystem::path bDir = root / "b";
    std::filesystem::create_directories(aDir);
    std::filesystem::create_directories(bDir);
    Image firstImage(24, 12);
    Image secondImage(24, 12);
    const glm::vec3 environment(0.2f, 0.3f, 0.4f);
    renderCpu(camera, firstImage, {triangle}, material, 5, 3, 1031u, environment);
    renderCpu(camera, secondImage, {triangle}, material, 5, 3, 1031u, environment);
    if (firstImage.rgb != secondImage.rgb) {
        return fail("frames differ");
    }
    if (!writeBmp((aDir / "output.bmp").string(), firstImage) || !writeBmp((bDir / "output.bmp").string(), secondImage)) {
        return fail("bmp write");
    }
    if (readFile(aDir / "output.bmp") != readFile(bDir / "output.bmp")) {
        return fail("bmp bytes differ");
    }

    std::cout << "ok\n";
    return 0;
}
