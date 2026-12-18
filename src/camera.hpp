#pragma once

#include <glm/glm.hpp>

#include <cfloat>
#include <string>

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

// Thin lens in millimetres. k is millimetres per scene unit. Seidel coefficients
// are transverse displacements in the film plane, also in millimetres. A sensor
// distance of 0 derives v from f and S; a positive value holds the sensor still.
struct Lens {
    float focalLengthMm = 50.0f;
    float diameterMm = 25.0f;
    float focusMm = 2000.0f;
    float sensorHeightMm = 24.0f;
    float mmPerSceneUnit = 10.0f;
    float sphericalMm = 0.0f;
    float comaMm = 0.0f;
    float astigmatismMm = 0.0f;
    float fieldCurvatureMm = 0.0f;
    float distortionMm = 0.0f;
    float sensorDistanceMm = 0.0f;
    bool enabled = false;
};

void cameraBasis(const Camera& camera, glm::vec3& right, glm::vec3& up, glm::vec3& forward);
float lensSensorDistanceMm(const Lens& lens);

// pupilU and pupilW are uniform on the unit square. The caller owns the RNG.
Ray lensRay(const Camera& camera, const Lens& lens, float width, float height, float fragX, float fragY, float pupilU, float pupilW);

// Five comma-separated finite numbers: f, D, S, H, k. On failure returns a diagnostic.
bool parseLensOption(const char* text, Lens& lens, std::string& error);
bool parseSeidelOption(const char* text, Lens& lens, std::string& error);
