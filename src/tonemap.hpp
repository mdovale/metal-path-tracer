#pragma once

#include <glm/glm.hpp>

#include <algorithm>

inline float smoothstepScalar(float edge0, float edge1, float x) {
    const float t = std::clamp((x - edge0) / (edge1 - edge0), 0.0f, 1.0f);
    return t * t * (3.0f - 2.0f * t);
}

// Grade, then the Narkowicz fit on 0.275 times the color, then gamma 2.2.
inline glm::vec3 tonemap(glm::vec3 color) {
    const glm::vec3 graded(color.x * smoothstepScalar(-0.75f, 1.45f, color.x),
                           color.y * smoothstepScalar(-0.75f, 1.45f, color.y),
                           color.z * smoothstepScalar(-0.75f, 1.45f, color.z));
    const glm::vec3 exposed = 0.275f * graded;
    const glm::vec3 mapped = glm::clamp((exposed * (2.51f * exposed + 0.03f)) / (exposed * (2.43f * exposed + 0.59f) + 0.14f),
                                        0.0f,
                                        1.0f);
    return glm::pow(mapped, glm::vec3(1.0f / 2.2f));
}
