#pragma once

#include <glm/glm.hpp>

#include <cstdint>

// Reed PCG hash. The float is the 32-bit result times 1/2^32, computed in
// double and then narrowed, so the range is [0, 1).
inline std::uint32_t pcgHash(std::uint32_t& seed) {
    seed = seed * 747796405u + 2891336453u;
    const std::uint32_t state = seed;
    const std::uint32_t word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

inline float randomFloat(std::uint32_t& state) {
    return static_cast<float>(static_cast<double>(pcgHash(state)) * (1.0 / 4294967296.0));
}

inline glm::vec2 randomVec2(std::uint32_t& state) {
    // Same right-to-left argument order as randomVec3.
    const double y = static_cast<double>(pcgHash(state)) * (1.0 / 4294967296.0);
    const double x = static_cast<double>(pcgHash(state)) * (1.0 / 4294967296.0);
    return glm::vec2(static_cast<float>(x), static_cast<float>(y));
}

inline glm::vec3 randomVec3(std::uint32_t& state) {
    // The reference constructs a vector from three hashes in one expression.
    // That compiler evaluates the arguments right to left, so z is drawn first.
    const double z = static_cast<double>(pcgHash(state)) * (1.0 / 4294967296.0);
    const double y = static_cast<double>(pcgHash(state)) * (1.0 / 4294967296.0);
    const double x = static_cast<double>(pcgHash(state)) * (1.0 / 4294967296.0);
    return glm::vec3(static_cast<float>(x), static_cast<float>(y), static_cast<float>(z));
}
