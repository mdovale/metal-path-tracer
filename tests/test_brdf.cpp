#include "brdf.hpp"
#include "camera.hpp"
#include "shade.hpp"
#include "tonemap.hpp"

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

}  // namespace

int main() {
    const float alpha2 = 0.2f * 0.2f;
    const float peak = alpha2 / (static_cast<float>(kPi) * alpha2 * alpha2);
    if (!near(distributionGgx(1.0f, 0.2f), peak)) {
        return fail("ggx peak");
    }

    const glm::vec3 f0(0.04f);
    if (fresnelSchlick(1.0f, f0) != f0) {
        return fail("fresnel at normal incidence");
    }
    if (!near(fresnelSchlick(0.0f, f0).x, 1.0f)) {
        return fail("fresnel at grazing");
    }

    const glm::vec3 normal(0.0f, 0.0f, 1.0f);
    const glm::vec3 view = glm::normalize(glm::vec3(0.2f, -0.1f, 0.9f));
    const glm::vec3 half = glm::normalize(glm::vec3(0.05f, 0.02f, 1.0f));
    const glm::vec3 light = glm::normalize(glm::reflect(-view, half));
    const float nDotL = clampedDot(normal, light);
    const float nDotV = clampedDot(normal, view);
    const float nDotH = clampedDot(normal, half);
    const float vDotH = clampedDot(view, half);
    const glm::vec3 f = fresnelSchlick(vDotH, f0);
    const float g = geometrySmith(nDotV, nDotL, 0.2f);
    const float d = distributionGgx(nDotH, 0.2f);
    const glm::vec3 brdf = d * f * g / (4.0f * nDotV * nDotL);
    const float pdf = (d * nDotH) / (4.0f * vDotH);
    const glm::vec3 expanded = brdf * nDotL / pdf;
    const glm::vec3 simplified = specularWeight(f, g, vDotH, nDotV, nDotH);
    if (!near(expanded.x, simplified.x, 1e-4f) || !near(expanded.y, simplified.y, 1e-4f) ||
        !near(expanded.z, simplified.z, 1e-4f)) {
        return fail("cook-torrance weight");
    }

    const glm::vec2 xi(0.3f, 0.7f);
    const glm::vec3 cosine = sampleCosine(xi, normal);
    const glm::vec3 ggx = sampleGgx(xi, normal, 0.2f);
    if (!near(glm::length(cosine), 1.0f) || glm::dot(cosine, normal) <= 0.0f) {
        return fail("cosine sample");
    }
    if (!near(glm::length(ggx), 1.0f) || glm::dot(ggx, normal) <= 0.0f) {
        return fail("ggx sample");
    }

    Material metal;
    metal.albedo = glm::vec3(1.0f, 0.8f, 0.6f);
    metal.metalness = 1.0f;
    metal.roughness = 0.05f;
    Triangle triangle;
    triangle.v0 = glm::vec3(-2.0f, -2.0f, 0.0f);
    triangle.v1 = glm::vec3(2.0f, -2.0f, 0.0f);
    triangle.v2 = glm::vec3(0.0f, 2.0f, 0.0f);
    const Camera camera;
    Image first(12, 8);
    Image second(12, 8);
    renderCpu(camera, first, {triangle}, metal, 4, 2, 1031u, glm::vec3(0.25f));
    renderCpu(camera, second, {triangle}, metal, 4, 2, 1031u, glm::vec3(0.25f));
    if (first.rgb != second.rgb) {
        return fail("metal frames differ");
    }
    float red = 0.0f;
    float green = 0.0f;
    float blue = 0.0f;
    first.get(6, 4, red, green, blue);
    if (!std::isfinite(red) || !std::isfinite(green) || !std::isfinite(blue)) {
        return fail("metal pixel");
    }

    Material diffuse;
    diffuse.albedo = glm::vec3(0.8f, 0.4f, 0.2f);
    Image lambert(32, 16);
    renderCpu(camera, lambert, {triangle}, diffuse, 1, 1, 1031u, glm::vec3(0.0f));
    lambert.get(16, 8, red, green, blue);
    const glm::vec3 mapped = tonemap(diffuse.albedo);
    if (red != mapped.x || green != mapped.y || blue != mapped.z) {
        return fail("diffuse weight changed");
    }

    std::cout << "ok\n";
    return 0;
}
