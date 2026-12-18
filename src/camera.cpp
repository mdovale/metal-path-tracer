#include "camera.hpp"

#include <cmath>
#include <cstdlib>
#include <limits>

namespace {

constexpr double kPi = 3.14159265358979323846;

glm::vec3 cameraSpaceDirection(float width, float height, float fieldOfViewDegrees, float fragX, float fragY) {
    const float x = fragX - 0.5f * width;
    const float y = fragY - 0.5f * height;
    const float z = (0.5f * height) / std::tan(0.5f * glm::radians(fieldOfViewDegrees));
    return glm::normalize(glm::vec3(x, y, -z));
}

bool parseNumber(const char*& text, double& value) {
    const char* begin = text;
    if (*text == '+' || *text == '-') {
        ++text;
    }
    bool digits = false;
    while (*text >= '0' && *text <= '9') {
        digits = true;
        ++text;
    }
    if (*text == '.') {
        ++text;
        while (*text >= '0' && *text <= '9') {
            digits = true;
            ++text;
        }
    }
    if (!digits) {
        return false;
    }
    if (*text == 'e' || *text == 'E') {
        const char* exponent = text + 1;
        if (*exponent == '+' || *exponent == '-') {
            ++exponent;
        }
        bool exponentDigits = false;
        while (*exponent >= '0' && *exponent <= '9') {
            exponentDigits = true;
            ++exponent;
        }
        if (!exponentDigits) {
            return false;
        }
        text = exponent;
    }
    char* end = nullptr;
    value = std::strtod(begin, &end);
    return end == text && std::isfinite(value);
}

bool parseFive(const char* text, double out[5], std::string& error, const char* what) {
    if (text == nullptr || *text == '\0') {
        error = std::string(what) + " expects five comma-separated numbers";
        return false;
    }
    const char* cursor = text;
    for (int i = 0; i < 5; ++i) {
        if (i > 0) {
            if (*cursor != ',') {
                error = std::string(what) + " expects five comma-separated numbers";
                return false;
            }
            ++cursor;
        }
        if (!parseNumber(cursor, out[i])) {
            error = std::string(what) + " expects five finite numbers";
            return false;
        }
    }
    if (*cursor != '\0') {
        error = std::string(what) + " has trailing junk";
        return false;
    }
    return true;
}

glm::vec2 seidelDelta(const Lens& lens, const glm::vec2& filmMm, const glm::vec2& pupilMm) {
    const float radius = 0.5f * lens.diameterMm;
    const float field = 0.5f * lens.sensorHeightMm;
    const glm::vec2 a = pupilMm / radius;
    const glm::vec2 h = filmMm / field;
    const float r2 = glm::dot(a, a);
    const float g = glm::dot(h, a);
    const float m = glm::dot(h, h);
    return lens.sphericalMm * r2 * a + lens.comaMm * (h * r2 + 2.0f * g * a) + lens.astigmatismMm * g * h +
           lens.fieldCurvatureMm * m * a + lens.distortionMm * m * h;
}

}  // namespace

void cameraBasis(const Camera& camera, glm::vec3& right, glm::vec3& up, glm::vec3& forward) {
    forward = glm::normalize(camera.target - camera.position);
    right = glm::normalize(glm::cross(forward, camera.up));
    up = glm::cross(right, forward);
}

float lensSensorDistanceMm(const Lens& lens) {
    if (lens.sensorDistanceMm > 0.0f) {
        return lens.sensorDistanceMm;
    }
    return lens.focalLengthMm * lens.focusMm / (lens.focusMm - lens.focalLengthMm);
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

Ray lensRay(const Camera& camera, const Lens& lens, float width, float height, float fragX, float fragY, float pupilU, float pupilW) {
    glm::vec3 right(0.0f);
    glm::vec3 up(0.0f);
    glm::vec3 forward(0.0f);
    cameraBasis(camera, right, up, forward);
    const float sensor = lensSensorDistanceMm(lens);
    const float pitch = lens.sensorHeightMm / height;
    glm::vec2 film((fragX - 0.5f * width) * pitch, (fragY - 0.5f * height) * pitch);
    const float theta = static_cast<float>(2.0 * kPi) * pupilW;
    const float pupilRadius = 0.5f * lens.diameterMm * std::sqrt(pupilU);
    const glm::vec2 pupil(pupilRadius * std::cos(theta), pupilRadius * std::sin(theta));
    film += seidelDelta(lens, film, pupil);
    const glm::vec2 slope = film / sensor + pupil * (1.0f / sensor - 1.0f / lens.focalLengthMm);
    Ray ray;
    ray.origin = camera.position + (pupil.x * right + pupil.y * up) / lens.mmPerSceneUnit;
    ray.direction = glm::normalize(forward + slope.x * right + slope.y * up);
    ray.invDirection = 1.0f / ray.direction;
    ray.t = FLT_MAX;
    return ray;
}

bool parseLensOption(const char* text, Lens& lens, std::string& error) {
    double values[5] = {};
    if (!parseFive(text, values, error, "lens")) {
        return false;
    }
    if (!(values[0] > 0.0) || !(values[1] > 0.0) || !(values[3] > 0.0) || !(values[4] > 0.0) || !(values[2] > values[0])) {
        error = "lens requires f, D, H, k > 0 and S > f";
        return false;
    }
    const float stored[5] = {
        static_cast<float>(values[0]), static_cast<float>(values[1]), static_cast<float>(values[2]),
        static_cast<float>(values[3]), static_cast<float>(values[4])};
    for (float value : stored) {
        if (!std::isfinite(value)) {
            error = "lens expects five finite numbers";
            return false;
        }
    }
    lens.focalLengthMm = stored[0];
    lens.diameterMm = stored[1];
    lens.focusMm = stored[2];
    lens.sensorHeightMm = stored[3];
    lens.mmPerSceneUnit = stored[4];
    lens.enabled = true;
    return true;
}

bool parseSeidelOption(const char* text, Lens& lens, std::string& error) {
    double values[5] = {};
    if (!parseFive(text, values, error, "Seidel")) {
        return false;
    }
    lens.sphericalMm = static_cast<float>(values[0]);
    lens.comaMm = static_cast<float>(values[1]);
    lens.astigmatismMm = static_cast<float>(values[2]);
    lens.fieldCurvatureMm = static_cast<float>(values[3]);
    lens.distortionMm = static_cast<float>(values[4]);
    return true;
}
