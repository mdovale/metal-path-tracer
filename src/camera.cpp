#include "camera.hpp"

#include <cmath>

namespace {

glm::vec3 cameraSpaceDirection(float width, float height, float fieldOfViewDegrees, float fragX, float fragY) {
    const float x = fragX - 0.5f * width;
    const float y = fragY - 0.5f * height;
    const float z = (0.5f * height) / std::tan(0.5f * glm::radians(fieldOfViewDegrees));
    return glm::normalize(glm::vec3(x, y, -z));
}

glm::mat3 viewMatrix(const Camera& camera) {
    const glm::vec3 forward = glm::normalize(camera.target - camera.position);
    const glm::vec3 right = glm::normalize(glm::cross(forward, camera.up));
    const glm::vec3 up = glm::cross(right, forward);
    return glm::mat3(right, up, -forward);
}

}  // namespace

Ray primaryRay(const Camera& camera, float width, float height, float fragX, float fragY) {
    Ray ray;
    ray.origin = camera.position;
    const glm::vec3 local = cameraSpaceDirection(width, height, camera.fieldOfViewDegrees, fragX, fragY);
    ray.direction = glm::normalize(viewMatrix(camera) * local);
    ray.invDirection = 1.0f / ray.direction;
    ray.t = FLT_MAX;
    return ray;
}
