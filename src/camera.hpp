#pragma once

#include <glm/glm.hpp>

#include <cfloat>

// Pinhole camera. Field of view is vertical, in degrees.
struct Camera {
    glm::vec3 position{0.5f, 0.25f, -0.8f};
    glm::vec3 target{0.0f, 0.0f, 0.0f};
    glm::vec3 up{0.0f, 1.0f, 0.0f};
    float fieldOfViewDegrees = 45.0f;
};

struct Ray {
    glm::vec3 origin{0.0f};
    glm::vec3 direction{0.0f, 0.0f, -1.0f};
    glm::vec3 invDirection{0.0f, 0.0f, -1.0f};
    float t = FLT_MAX;
};

// fragX grows right and fragY grows up the buffer. There is no half-pixel shift:
// an unjittered sample sits on the corner of the pixel.
Ray primaryRay(const Camera& camera, float width, float height, float fragX, float fragY);

// Right, up, and forward. Forward points from position toward target.
void cameraBasis(const Camera& camera, glm::vec3& right, glm::vec3& up, glm::vec3& forward);
