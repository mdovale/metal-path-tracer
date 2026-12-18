#pragma once

#include "camera.hpp"

#include <glm/glm.hpp>

struct Triangle {
    glm::vec3 v0{0.0f};
    glm::vec3 v1{0.0f};
    glm::vec3 v2{0.0f};
    glm::vec3 centroid{0.0f};
};

struct Hit {
    glm::vec2 barycentric{0.0f};
    int index = -1;
    int instance = -1;
};

glm::vec3 triangleMin(const Triangle& triangle);
glm::vec3 triangleMax(const Triangle& triangle);
glm::vec3 faceNormal(const Triangle& triangle);

// Möller–Trumbore. Returns FLT_MAX on a miss. A hit closer than ray.t is not
// filtered here; the caller keeps the closest.
float intersectTriangle(const Ray& ray, const Triangle& triangle, glm::vec2& barycentric);
