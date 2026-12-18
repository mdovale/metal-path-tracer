#include "camera.hpp"

#include <cmath>
#include <iostream>

namespace {

int fail(const char* message) {
    std::cerr << message << "\n";
    return 1;
}

bool near(float a, float b, float eps = 1e-5f) {
    return std::fabs(a - b) <= eps;
}

bool near(const glm::vec3& a, const glm::vec3& b, float eps = 1e-5f) {
    return near(a.x, b.x, eps) && near(a.y, b.y, eps) && near(a.z, b.z, eps);
}

}  // namespace

int main() {
    const Camera camera;
    if (!near(camera.position, glm::vec3(0.5f, 0.25f, -0.8f))) {
        return fail("default position");
    }
    if (!near(camera.target, glm::vec3(0.0f))) {
        return fail("default target");
    }
    if (!near(camera.up, glm::vec3(0.0f, 1.0f, 0.0f))) {
        return fail("default up");
    }
    if (!near(camera.fieldOfViewDegrees, 45.0f)) {
        return fail("default fov");
    }

    constexpr float width = 750.0f;
    constexpr float height = 400.0f;
    const Ray axis = primaryRay(camera, width, height, width * 0.5f, height * 0.5f);
    const glm::vec3 forward = glm::normalize(camera.target - camera.position);
    if (!near(axis.origin, camera.position)) {
        return fail("origin");
    }
    if (!near(axis.direction, forward)) {
        return fail("axis direction");
    }
    if (!near(glm::length(axis.direction), 1.0f)) {
        return fail("axis length");
    }
    if (!near(axis.invDirection, 1.0f / axis.direction)) {
        return fail("inverse direction");
    }
    if (axis.t != FLT_MAX) {
        return fail("ray t");
    }

    // The vertical field of view reaches half the angle at fragY = height.
    const Ray top = primaryRay(camera, width, height, width * 0.5f, height);
    const float halfAngle = std::acos(glm::dot(top.direction, forward));
    const float expected = glm::radians(camera.fieldOfViewDegrees * 0.5f);
    if (!near(halfAngle, expected, 1e-4f)) {
        return fail("vertical fov");
    }

    // Width does not change a vertical field of view.
    const Ray topWide = primaryRay(camera, 1500.0f, height, 750.0f, height);
    const float halfAngleWide = std::acos(glm::dot(topWide.direction, forward));
    if (!near(halfAngleWide, expected, 1e-4f)) {
        return fail("fov depends on width");
    }

    // Buffer +Y looks above the axis. Row 0 is the bottom of the image.
    const Ray above = primaryRay(camera, width, height, width * 0.5f, height * 0.5f + 40.0f);
    const Ray below = primaryRay(camera, width, height, width * 0.5f, height * 0.5f - 40.0f);
    if (!(glm::dot(above.direction, camera.up) > glm::dot(forward, camera.up) &&
          glm::dot(below.direction, camera.up) < glm::dot(forward, camera.up))) {
        return fail("image up axis");
    }

    std::cout << "ok\n";
    return 0;
}
