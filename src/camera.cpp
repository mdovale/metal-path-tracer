#include "camera.hpp"

#include <cmath>

namespace {

glm::vec3 cameraSpaceDirection(float width, float height, float fieldOfViewDegrees, float fragX, float fragY) {
    const float x = fragX - 0.5f * width;
    const float y = fragY - 0.5f * height;
    const float z = (0.5f * height) / std::tan(0.5f * glm::radians(fieldOfViewDegrees));
    return glm::normalize(glm::vec3(x, y, -z));
}

}  // namespace

void cameraBasis(const Camera& camera, glm::vec3& right, glm::vec3& up, glm::vec3& forward) {
    forward = glm::normalize(camera.target - camera.position);
    right = glm::normalize(glm::cross(forward, camera.up));
    up = glm::cross(right, forward);
}

Ray primaryRay(const Camera& camera, float width, float height, float fragX, float fragY) {
    Ray ray;
    ray.origin = camera.position;
    glm::vec3 right(0.0f);
    glm::vec3 up(0.0f);
    glm::vec3 forward(0.0f);
    cameraBasis(camera, right, up, forward);
    const glm::vec3 local = cameraSpaceDirection(width, height, camera.fieldOfViewDegrees, fragX, fragY);
    ray.direction = glm::normalize(glm::mat3(right, up, -forward) * local);
    ray.invDirection = 1.0f / ray.direction;
    ray.t = FLT_MAX;
    return ray;
}
