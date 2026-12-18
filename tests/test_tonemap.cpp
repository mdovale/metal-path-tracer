#include "camera.hpp"
#include "shade.hpp"
#include "tonemap.hpp"
#include "triangle.hpp"

#include <algorithm>
#include <cmath>
#include <iostream>

namespace {

int fail(const char* message) {
    std::cerr << message << "\n";
    return 1;
}

bool near(float a, float b, float eps = 1e-6f) {
    return std::fabs(a - b) <= eps;
}

float aces(float x) {
    return std::clamp((x * (2.51f * x + 0.03f)) / (x * (2.43f * x + 0.59f) + 0.14f), 0.0f, 1.0f);
}

}  // namespace

int main() {
    if (aces(0.0f) != 0.0f) {
        return fail("aces zero");
    }
    const float x = 0.275f;
    const float expected = (x * (2.51f * x + 0.03f)) / (x * (2.43f * x + 0.59f) + 0.14f);
    if (!near(aces(x), expected)) {
        return fail("aces formula");
    }

    const glm::vec3 linear(0.8f, 0.4f, 0.2f);
    const glm::vec3 mapped = tonemap(linear);
    const float t = std::clamp((0.8f + 0.75f) / 2.2f, 0.0f, 1.0f);
    const float graded = 0.8f * t * t * (3.0f - 2.0f * t);
    const float film = aces(0.275f * graded);
    const float gamma = std::pow(film, 1.0f / 2.2f);
    if (!near(mapped.x, gamma, 1e-5f)) {
        return fail("grade and gamma");
    }
    if (mapped.x < 0.0f || mapped.x > 1.0f || mapped.y < 0.0f || mapped.z > 1.0f) {
        return fail("tonemap range");
    }

    Triangle triangle;
    triangle.v0 = glm::vec3(-2.0f, -2.0f, 0.0f);
    triangle.v1 = glm::vec3(2.0f, -2.0f, 0.0f);
    triangle.v2 = glm::vec3(0.0f, 2.0f, 0.0f);
    Material material;
    material.albedo = glm::vec3(0.8f, 0.4f, 0.2f);
    const Camera camera;
    Image one(8, 4);
    Image two(8, 4);
    Image again(8, 4);
    const glm::vec3 environment(0.2f, 0.3f, 0.4f);
    renderCpu(camera, one, {triangle}, material, 1, 1, 1031u, environment);
    renderCpu(camera, two, {triangle}, material, 1, 2, 1031u, environment);
    renderCpu(camera, again, {triangle}, material, 1, 2, 1031u, environment);
    if (two.rgb != again.rgb) {
        return fail("multi-bounce frames differ");
    }
    if (one.rgb == two.rgb) {
        return fail("second bounce did not change the frame");
    }

    std::cout << "ok\n";
    return 0;
}
