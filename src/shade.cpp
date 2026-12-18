#include "shade.hpp"

#include "brdf.hpp"
#include "rng.hpp"
#include "tonemap.hpp"

#include <cfloat>

namespace {

bool closestHit(Ray& ray, const std::vector<Triangle>& triangles, Hit& hit) {
    bool found = false;
    for (int i = 0; i < static_cast<int>(triangles.size()); ++i) {
        glm::vec2 bary(0.0f);
        const float distance = intersectTriangle(ray, triangles[static_cast<std::size_t>(i)], bary);
        if (distance < ray.t) {
            ray.t = distance;
            hit.barycentric = bary;
            hit.index = i;
            found = true;
        }
    }
    return found;
}

glm::vec3 trace(Ray ray,
                const std::vector<Triangle>& triangles,
                const Material& material,
                int bounces,
                std::uint32_t& rng,
                const glm::vec3& environment) {
    glm::vec3 throughput(1.0f);
    for (int bounce = 0; bounce < bounces; ++bounce) {
        Hit hit;
        if (!closestHit(ray, triangles, hit)) {
            throughput *= environment;
            break;
        }
        const Triangle& triangle = triangles[static_cast<std::size_t>(hit.index)];
        const glm::vec3 point = ray.origin + ray.direction * ray.t;
        glm::vec3 normal = faceNormal(triangle);
        if (glm::dot(ray.direction, normal) > 0.0f) {
            normal = -normal;
        }
        const glm::vec3 view = -ray.direction;
        const glm::vec2 xi = randomVec2(rng);
        glm::vec3 sampleDir(0.0f);
        glm::vec3 weight(0.0f);
        if (material.metalness == 0.0f) {
            sampleDir = sampleCosine(xi, normal);
            weight = material.albedo;
        } else {
            const glm::vec3 half = sampleGgx(xi, normal, material.roughness);
            sampleDir = glm::normalize(glm::reflect(-view, half));
            const float nDotL = clampedDot(normal, sampleDir);
            const float nDotV = clampedDot(normal, view);
            const float nDotH = clampedDot(normal, half);
            const float vDotH = clampedDot(view, half);
            const glm::vec3 f0 = glm::mix(material.f0, material.albedo, material.metalness);
            const glm::vec3 f = fresnelSchlick(vDotH, f0);
            const float g = geometrySmith(nDotV, nDotL, material.roughness);
            weight = specularWeight(f, g, vDotH, nDotV, nDotH);
        }
        throughput *= weight + material.emissive;
        ray.origin = point + 1e-4f * normal;
        ray.direction = sampleDir;
        ray.invDirection = 1.0f / sampleDir;
        ray.t = FLT_MAX;
    }
    return throughput;
}

}  // namespace

glm::vec3 Material::albedoAt(const glm::vec2& uv) const {
    if (albedoTexture.width <= 0) {
        return albedo;
    }
    float r = 0.0f;
    float g = 0.0f;
    float b = 0.0f;
    sampleImage(albedoTexture, uv.x, uv.y, r, g, b);
    return albedo * glm::vec3(r, g, b);
}

glm::vec3 Material::emissiveAt(const glm::vec2& uv) const {
    if (emissiveTexture.width <= 0) {
        return emissive;
    }
    float r = 0.0f;
    float g = 0.0f;
    float b = 0.0f;
    sampleImage(emissiveTexture, uv.x, uv.y, r, g, b);
    return emissive * glm::vec3(r, g, b);
}

void renderCpu(const Camera& camera,
                   Image& image,
                   const std::vector<Triangle>& triangles,
                   const Material& material,
                   int samples,
                   int bounces,
                   std::uint32_t seed,
                   const glm::vec3& environment) {
    std::uint32_t rng = seed;
    const int sampleCount = samples < 1 ? 1 : samples;
    const float invSamples = 1.0f / static_cast<float>(sampleCount);
    for (int y = 0; y < image.height; ++y) {
        for (int x = 0; x < image.width; ++x) {
            glm::vec3 color(0.0f);
            for (int s = 0; s < sampleCount; ++s) {
                float fragX = static_cast<float>(x);
                float fragY = static_cast<float>(y);
                if (sampleCount > 1) {
                    const glm::vec2 jitter = randomVec2(rng);
                    fragX += 0.5f * (2.0f * jitter.x - 1.0f);
                    fragY += 0.5f * (2.0f * jitter.y - 1.0f);
                }
                Ray ray = primaryRay(camera, static_cast<float>(image.width), static_cast<float>(image.height), fragX, fragY);
                color += trace(ray, triangles, material, bounces, rng, environment);
            }
            color *= invSamples;
            color = tonemap(color);
            image.set(x, y, color.x, color.y, color.z);
        }
    }
}
