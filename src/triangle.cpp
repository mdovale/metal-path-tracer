#include "triangle.hpp"

#include <cfloat>

glm::vec3 triangleMin(const Triangle& triangle) {
    return glm::min(glm::min(triangle.v0, triangle.v1), triangle.v2);
}

glm::vec3 triangleMax(const Triangle& triangle) {
    return glm::max(glm::max(triangle.v0, triangle.v1), triangle.v2);
}

glm::vec3 faceNormal(const Triangle& triangle) {
    return glm::normalize(glm::cross(triangle.v0 - triangle.v1, triangle.v0 - triangle.v2));
}

float intersectTriangle(const Ray& ray, const Triangle& triangle, glm::vec2& barycentric) {
    const glm::vec3 edge1 = triangle.v1 - triangle.v0;
    const glm::vec3 edge2 = triangle.v2 - triangle.v0;
    const glm::vec3 h = glm::cross(ray.direction, edge2);
    const float det = glm::dot(edge1, h);
    if (det > -1e-4f && det < 1e-4f) {
        return FLT_MAX;
    }

    const float invDet = 1.0f / det;
    const glm::vec3 s = ray.origin - triangle.v0;
    const float u = invDet * glm::dot(s, h);
    if (u < 0.0f || u > 1.0f) {
        return FLT_MAX;
    }

    const glm::vec3 q = glm::cross(s, edge1);
    const float v = invDet * glm::dot(ray.direction, q);
    if (v < 0.0f || u + v > 1.0f) {
        return FLT_MAX;
    }

    const float t = invDet * glm::dot(edge2, q);
    if (t > 0.0f) {
        barycentric = glm::vec2(u, v);
        return t;
    }
    return FLT_MAX;
}
