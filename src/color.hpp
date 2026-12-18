#pragma once

#include <glm/glm.hpp>

inline glm::vec3 afmhot(float t) {
    const glm::vec3 c0(-0.020390f, 0.009557f, 0.018508f);
    const glm::vec3 c1(3.108226f, -0.106297f, -1.105891f);
    const glm::vec3 c2(-14.539061f, -2.943057f, 14.548595f);
    const glm::vec3 c3(71.394557f, 22.644423f, -71.418400f);
    const glm::vec3 c4(-152.022488f, -31.024563f, 152.048692f);
    const glm::vec3 c5(139.593599f, 12.411251f, -139.604042f);
    const glm::vec3 c6(-46.532952f, -0.000874f, 46.532928f);
    return glm::clamp(c0 + t * (c1 + t * (c2 + t * (c3 + t * (c4 + t * (c5 + t * c6))))), 0.0f, 1.0f);
}
