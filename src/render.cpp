#include "scene.hpp"

#include "brdf.hpp"
#include "rng.hpp"
#include "tonemap.hpp"

#include <cfloat>
#include <cmath>
#include <cstdint>
#include <iostream>

namespace {

constexpr double kPi = 3.14159265358979323846;

glm::vec3 rotateY(const glm::vec3& direction, float angle) {
    const double half = static_cast<double>(angle) / 2.0;
    const glm::vec4 q(0.0f, static_cast<float>(std::sin(half)), 0.0f, static_cast<float>(std::cos(half)));
    const glm::vec3 axis(q);
    return 2.0f * glm::cross(axis, direction * q.w + glm::cross(axis, direction)) + direction;
}

glm::vec3 environmentRadiance(const Image& environment, const glm::vec3& direction) {
    if (environment.width <= 0 || environment.height <= 0) {
        return glm::vec3(0.0f);
    }
    const glm::vec3 rotated = glm::normalize(rotateY(direction, static_cast<float>(-kPi)));
    const float uCoord = static_cast<float>(environment.width) *
                         (std::atan2(rotated.z, rotated.x) * static_cast<float>(1.0 / (2.0 * kPi)) + 0.5f);
    const float vCoord = static_cast<float>(environment.height) * std::acos(rotated.y) * static_cast<float>(1.0 / kPi);
    const std::uint32_t u = static_cast<std::uint32_t>(uCoord);
    const std::uint32_t v = static_cast<std::uint32_t>(vCoord);
    std::uint32_t index = u + v * static_cast<std::uint32_t>(environment.width);
    const std::uint32_t last = static_cast<std::uint32_t>(environment.width * environment.height) - 1u;
    if (index > last) {
        index = last;
    }
    const std::size_t texel = static_cast<std::size_t>(index) * 3u;
    return glm::vec3(environment.rgb[texel], environment.rgb[texel + 1u], environment.rgb[texel + 2u]);
}

glm::vec2 surfaceUv(const Geometry& geometry, const Hit& hit) {
    if (geometry.texcoords.size() < static_cast<std::size_t>(hit.index + 1) * 3u) {
        return glm::vec2(0.0f);
    }
    const std::size_t base = static_cast<std::size_t>(hit.index) * 3u;
    const float weight = 1.0f - (hit.barycentric.x + hit.barycentric.y);
    return hit.barycentric.x * geometry.texcoords[base + 1u] + hit.barycentric.y * geometry.texcoords[base + 2u] +
           weight * geometry.texcoords[base];
}

glm::vec3 surfaceNormal(const Geometry& geometry, const Instance& instance, const Hit& hit, const glm::vec3& direction) {
    glm::vec3 normal(0.0f);
    if (geometry.normals.size() < static_cast<std::size_t>(hit.index + 1) * 3u) {
        normal = faceNormal(geometry.triangles[static_cast<std::size_t>(hit.index)]);
    } else {
        const std::size_t base = static_cast<std::size_t>(hit.index) * 3u;
        const float weight = 1.0f - (hit.barycentric.x + hit.barycentric.y);
        normal = hit.barycentric.x * geometry.normals[base + 1u] + hit.barycentric.y * geometry.normals[base + 2u] +
                 weight * geometry.normals[base];
    }
    normal = glm::normalize(glm::vec3(instance.normalMatrix * glm::vec4(normal, 0.0f)));
    if (glm::dot(direction, normal) > 0.0f) {
        normal = -normal;
    }
    return normal;
}

glm::vec3 trace(Ray ray, const Scene& scene, int bounces, std::uint32_t& rng) {
    glm::vec3 throughput(1.0f);
    for (int bounce = 0; bounce < bounces; ++bounce) {
        Hit hit;
        std::uint32_t tests = 0;
        const int instanceIndex = intersectScene(ray, scene, hit, tests);
        if (instanceIndex < 0) {
            throughput *= environmentRadiance(scene.environment, ray.direction);
            break;
        }
        const Instance& instance = scene.instances[static_cast<std::size_t>(instanceIndex)];
        const Geometry& geometry = scene.geometries[static_cast<std::size_t>(instance.geometry)];
        const Material& material = scene.materials[static_cast<std::size_t>(instance.material)];
        const glm::vec3 point = ray.origin + ray.direction * ray.t;
        const glm::vec3 normal = surfaceNormal(geometry, instance, hit, ray.direction);
        const glm::vec2 uv = surfaceUv(geometry, hit);
        const glm::vec3 albedo = material.albedoAt(uv);
        const glm::vec3 emissive = material.emissiveAt(uv);
        const glm::vec3 view = -ray.direction;
        const glm::vec2 xi = randomVec2(rng);
        glm::vec3 sampleDir(0.0f);
        glm::vec3 weight(0.0f);
        if (material.metalness == 0.0f) {
            sampleDir = sampleCosine(xi, normal);
            weight = albedo;
        } else {
            const glm::vec3 half = sampleGgx(xi, normal, material.roughness);
            sampleDir = glm::normalize(glm::reflect(-view, half));
            const float nDotL = clampedDot(normal, sampleDir);
            const float nDotV = clampedDot(normal, view);
            const float nDotH = clampedDot(normal, half);
            const float vDotH = clampedDot(view, half);
            const glm::vec3 f0 = glm::mix(material.f0, albedo, material.metalness);
            const glm::vec3 fresnel = fresnelSchlick(vDotH, f0);
            const float geometryTerm = geometrySmith(nDotV, nDotL, material.roughness);
            weight = specularWeight(fresnel, geometryTerm, vDotH, nDotV, nDotH);
        }
        throughput *= weight + emissive;
        ray.origin = point + 1e-4f * normal;
        ray.direction = sampleDir;
        ray.invDirection = 1.0f / sampleDir;
        ray.t = FLT_MAX;
    }
    return throughput;
}

}  // namespace

void renderScene(const Scene& scene,
                 Image& image,
                 int samples,
                 int bounces,
                 std::uint32_t seed,
                 int pixelBegin,
                 int pixelStride,
                 bool heatmap,
                 bool reportProgress,
                 const Lens* lens) {
    std::uint32_t rng = seed;
    const int sampleCount = heatmap || samples < 1 ? 1 : samples;
    const int bounceCount = heatmap ? 1 : bounces;
    const int stride = pixelStride < 1 ? 1 : pixelStride;
    const float invSamples = 1.0f / static_cast<float>(sampleCount);
    const int pixelCount = image.width * image.height;
    for (int index = pixelBegin; index < pixelCount; index += stride) {
        if (reportProgress && pixelCount > 0) {
            std::cout << "\r" << static_cast<int>(101.0f * static_cast<float>(index) / static_cast<float>(pixelCount)) << "%";
        }
        const int x = index % image.width;
        const int y = index / image.width;
        if (heatmap) {
            Ray ray = primaryRay(scene.camera, static_cast<float>(image.width), static_cast<float>(image.height), static_cast<float>(x), static_cast<float>(y));
            Hit hit;
            std::uint32_t tests = 0;
            intersectScene(ray, scene, hit, tests);
            const float count = static_cast<float>(tests);
            image.set(x, y, count, count, count);
            continue;
        }
        glm::vec3 color(0.0f);
        const bool lensBeauty = lens != nullptr && lens->enabled && !heatmap;
        for (int sample = 0; sample < sampleCount; ++sample) {
            float fragX = static_cast<float>(x);
            float fragY = static_cast<float>(y);
            if (sampleCount > 1) {
                const glm::vec2 jitter = randomVec2(rng);
                fragX += 0.5f * (2.0f * jitter.x - 1.0f);
                fragY += 0.5f * (2.0f * jitter.y - 1.0f);
            }
            Ray ray;
            if (lensBeauty) {
                const glm::vec2 pupil = randomVec2(rng);
                ray = lensRay(scene.camera, *lens, static_cast<float>(image.width), static_cast<float>(image.height), fragX, fragY, pupil.x, pupil.y);
            } else {
                ray = primaryRay(scene.camera, static_cast<float>(image.width), static_cast<float>(image.height), fragX, fragY);
            }
            color += trace(ray, scene, bounceCount, rng);
        }
        color = tonemap(color * invSamples);
        image.set(x, y, color.x, color.y, color.z);
    }
}
