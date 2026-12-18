#pragma once

#include <glm/glm.hpp>

#include <algorithm>
#include <cmath>

constexpr double kPi = 3.14159265358979323846;

// Pixar orthonormal basis. `tangent` and `bitangent` are not re-normalized
// beyond the construction; callers normalize before use.
inline void pixarBasis(const glm::vec3& n, glm::vec3& tangent, glm::vec3& bitangent) {
    const float sign = n.z >= 0.0f ? 1.0f : -1.0f;
    const float a = -1.0f / (sign + n.z);
    const float b = n.x * n.y * a;
    tangent = glm::vec3(1.0f + sign * n.x * n.x * a, sign * b, -sign * n.x);
    bitangent = glm::vec3(b, sign + n.y * n.y * a, -n.y);
}

inline glm::vec3 rotateToNormal(const glm::vec3& local, const glm::vec3& normal) {
    glm::vec3 tangent;
    glm::vec3 bitangent;
    pixarBasis(normal, tangent, bitangent);
    tangent = glm::normalize(tangent);
    bitangent = glm::normalize(bitangent);
    return glm::normalize(tangent * local.x + bitangent * local.y + normal * local.z);
}

inline glm::vec3 sampleCosine(const glm::vec2& xi, const glm::vec3& normal) {
    const float cosTheta = std::sqrt(1.0f - xi.x);
    const float sinTheta = std::sqrt(1.0f - cosTheta * cosTheta);
    const float phi = static_cast<float>(static_cast<double>(xi.y) * 2.0 * kPi);
    const glm::vec3 local = glm::normalize(glm::vec3(std::cos(phi) * sinTheta, std::sin(phi) * sinTheta, cosTheta));
    return rotateToNormal(local, normal);
}

inline glm::vec3 sampleGgx(const glm::vec2& xi, const glm::vec3& normal, float alpha) {
    const float cosTheta = std::sqrt((1.0f - xi.x) / (1.0f + (alpha * alpha - 1.0f) * xi.x));
    const float sinTheta = std::sqrt(1.0f - cosTheta * cosTheta);
    const float phi = static_cast<float>(static_cast<double>(xi.y) * 2.0 * kPi);
    const glm::vec3 local = glm::normalize(glm::vec3(std::cos(phi) * sinTheta, std::sin(phi) * sinTheta, cosTheta));
    return rotateToNormal(local, normal);
}

inline float clampedDot(const glm::vec3& a, const glm::vec3& b) {
    return std::max(glm::dot(a, b), 1e-5f);
}

// Trowbridge-Reitz. Alpha is roughness, not roughness squared.
inline float distributionGgx(float nDotH, float roughness) {
    const float alpha2 = roughness * roughness;
    const float base = (nDotH * nDotH) * (alpha2 - 1.0f) + 1.0f;
    return alpha2 / (static_cast<float>(kPi) * base * base);
}

inline float geometrySmith(float nDotV, float nDotL, float roughness) {
    const float k = roughness * 0.5f;
    const auto factor = [k](float cosine) { return cosine / (cosine * (1.0f - k) + k); };
    return factor(nDotV) * factor(nDotL);
}

inline glm::vec3 fresnelSchlick(float cosTheta, const glm::vec3& f0) {
    return f0 + (glm::vec3(1.0f) - f0) * std::pow(1.0f - cosTheta, 5.0f);
}

// Cook-Torrance after the GGX D term and the cosine terms cancel with the PDF.
inline glm::vec3 specularWeight(const glm::vec3& f, float g, float vDotH, float nDotV, float nDotH) {
    return (f * g * vDotH) / (nDotV * nDotH);
}
