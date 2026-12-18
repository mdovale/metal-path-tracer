#pragma once

#include <glm/glm.hpp>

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
