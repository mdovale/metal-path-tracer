#include "measure.hpp"

#include <algorithm>
#include <cmath>
#include <complex>
#include <vector>

namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr float kWidth = 3600.0f;
constexpr float kHeight = 2400.0f;

Camera axisCamera() {
    Camera camera;
    camera.position = glm::vec3(0.0f);
    camera.target = glm::vec3(0.0f, 0.0f, -1.0f);
    camera.up = glm::vec3(0.0f, 1.0f, 0.0f);
    return camera;
}

double edgeVisibility(const Camera& camera, const Lens& lens, double sMm, double offsetPx, int radial, int angular) {
    const float fragX = static_cast<float>(1800.0 + offsetPx);
    const float zPlane = -static_cast<float>(sMm) / lens.mmPerSceneUnit;
    double bright = 0.0;
    for (int j = 0; j < angular; ++j) {
        const float w = (static_cast<float>(j) + 0.5f) / static_cast<float>(angular);
        for (int i = 0; i < radial; ++i) {
            const float u = (static_cast<float>(i) + 0.5f) / static_cast<float>(radial);
            const Ray ray = lensRay(camera, lens, kWidth, kHeight, fragX, 1200.0f, u, w);
            const float t = (zPlane - ray.origin.z) / ray.direction.z;
            const float x = ray.origin.x + t * ray.direction.x;
            if (x >= 0.0f) {
                bright += 1.0;
            }
        }
    }
    return bright / static_cast<double>(radial * angular);
}

EdgeRow reduceProfile(const Lens& lens, double sMm, int radial, int angular, double stepPx) {
    const Camera camera = axisCamera();
    EdgeRow row;
    row.sMm = sMm;
    const double sensor = lensSensorDistanceMm(lens);
    const double pitch = static_cast<double>(lens.sensorHeightMm) / static_cast<double>(kHeight);
    row.predictedPx = static_cast<double>(lens.diameterMm) * static_cast<double>(lens.focalLengthMm) *
                      std::fabs(sMm - static_cast<double>(lens.focusMm)) /
                      (pitch * sMm * (static_cast<double>(lens.focusMm) - static_cast<double>(lens.focalLengthMm)));
    (void)sensor;
    const int steps = static_cast<int>(std::lround(80.0 / stepPx));
    row.offsets.reserve(static_cast<std::size_t>(steps) + 1u);
    row.profile.reserve(static_cast<std::size_t>(steps) + 1u);
    for (int step = 0; step <= steps; ++step) {
        const double offset = -40.0 + static_cast<double>(step) * stepPx;
        row.offsets.push_back(offset);
        row.profile.push_back(edgeVisibility(camera, lens, sMm, offset, radial, angular));
    }
    double weightSum = 0.0;
    double moment = 0.0;
    std::vector<double> midpoints;
    std::vector<double> weights;
    for (std::size_t i = 0; i + 1 < row.profile.size(); ++i) {
        const double weight = row.profile[i + 1] - row.profile[i];
        const double mid = 0.5 * (row.offsets[i] + row.offsets[i + 1]);
        weights.push_back(weight);
        midpoints.push_back(mid);
        weightSum += weight;
        moment += weight * mid;
    }
    const double centroid = weightSum == 0.0 ? 0.0 : moment / weightSum;
    double variance = 0.0;
    if (weightSum != 0.0) {
        for (std::size_t i = 0; i < weights.size(); ++i) {
            const double delta = midpoints[i] - centroid;
            variance += (weights[i] / weightSum) * delta * delta;
        }
    }
    row.centroidPx = centroid;
    row.measuredPx = 4.0 * std::sqrt(std::max(variance, 0.0));
    row.signedErrorPx = row.measuredPx - row.predictedPx;
    row.eligible = row.predictedPx >= 2.0;
    row.relativeError = row.eligible ? std::fabs(row.signedErrorPx) / row.predictedPx : 0.0;
    return row;
}

glm::vec3 focusPoint(const Camera& camera, const Lens& lens, float filmX, float filmY) {
    glm::vec3 right(0.0f);
    glm::vec3 up(0.0f);
    glm::vec3 forward(0.0f);
    cameraBasis(camera, right, up, forward);
    const float sensor = lensSensorDistanceMm(lens);
    return camera.position + (lens.focusMm / lens.mmPerSceneUnit) * (forward + (filmX * right + filmY * up) / sensor);
}

}  // namespace

EdgeStudy measureKnifeEdge(const Lens& lens, int radial, int angular, double stepPx) {
    EdgeStudy study;
    const double depths[] = {1000.0, 1250.0, 1600.0, 1980.0, 2000.0, 2500.0, 4000.0};
    double worst = -1.0;
    for (double depth : depths) {
        study.rows.push_back(reduceProfile(lens, depth, radial, angular, stepPx));
        const EdgeRow& row = study.rows.back();
        if (row.eligible && row.relativeError > worst) {
            worst = row.relativeError;
            study.worstEligible = static_cast<int>(study.rows.size()) - 1;
        }
    }
    if (study.worstEligible >= 0) {
        const EdgeRow refined = reduceProfile(lens, study.rows[static_cast<std::size_t>(study.worstEligible)].sMm, radial * 2, angular * 2, stepPx * 0.5);
        const double base = study.rows[static_cast<std::size_t>(study.worstEligible)].measuredPx;
        study.refinedChange = base == 0.0 ? 0.0 : std::fabs(refined.measuredPx - base) / base;
    }
    Lens half = lens;
    half.diameterMm *= 0.5f;
    const EdgeRow halved = reduceProfile(half, 1000.0, radial, angular, stepPx);
    study.halvedDiameterPx = halved.measuredPx;
    study.fullDiameterAt1000 = study.rows.empty() ? 0.0 : study.rows.front().measuredPx;
    return study;
}

double diskMeanSquareRadius(float diameterMm, int radial, int angular) {
    double sum = 0.0;
    const double radius = 0.5 * static_cast<double>(diameterMm);
    for (int j = 0; j < angular; ++j) {
        const double theta = 2.0 * kPi * ((static_cast<double>(j) + 0.5) / static_cast<double>(angular));
        for (int i = 0; i < radial; ++i) {
            const double rho = radius * std::sqrt((static_cast<double>(i) + 0.5) / static_cast<double>(radial));
            const double x = rho * std::cos(theta);
            const double y = rho * std::sin(theta);
            sum += x * x + y * y;
        }
    }
    return sum / static_cast<double>(radial * angular);
}

SpotMoment measureSpot(const Camera& camera, const Lens& lens, float fieldX, float fieldY, int radial, int angular) {
    glm::vec3 right(0.0f);
    glm::vec3 up(0.0f);
    glm::vec3 forward(0.0f);
    cameraBasis(camera, right, up, forward);
    const float pitch = lens.sensorHeightMm / kHeight;
    const float filmX = fieldX * 0.5f * lens.sensorHeightMm;
    const float filmY = fieldY * 0.5f * lens.sensorHeightMm;
    const float fragX = kWidth * 0.5f + filmX / pitch;
    const float fragY = kHeight * 0.5f + filmY / pitch;
    const glm::vec3 ideal = focusPoint(camera, lens, filmX, filmY);
    const float sensor = lensSensorDistanceMm(lens);
    const float scale = lens.mmPerSceneUnit * sensor / lens.focusMm / pitch;
    SpotMoment moment;
    double sumX = 0.0;
    double sumY = 0.0;
    const int count = radial * angular;
    moment.xPx.reserve(static_cast<std::size_t>(count));
    moment.yPx.reserve(static_cast<std::size_t>(count));
    for (int j = 0; j < angular; ++j) {
        const float w = (static_cast<float>(j) + 0.5f) / static_cast<float>(angular);
        for (int i = 0; i < radial; ++i) {
            const float u = (static_cast<float>(i) + 0.5f) / static_cast<float>(radial);
            const Ray ray = lensRay(camera, lens, kWidth, kHeight, fragX, fragY, u, w);
            const float plane = glm::dot(ideal - camera.position, forward);
            const float denom = glm::dot(ray.direction, forward);
            const float t = (plane - glm::dot(ray.origin - camera.position, forward)) / denom;
            const glm::vec3 hit = ray.origin + ray.direction * t;
            const glm::vec3 delta = hit - ideal;
            const float xPx = glm::dot(delta, right) * scale;
            const float yPx = glm::dot(delta, up) * scale;
            moment.xPx.push_back(xPx);
            moment.yPx.push_back(yPx);
            sumX += xPx;
            sumY += yPx;
        }
    }
    moment.centroidX = sumX / static_cast<double>(count);
    moment.centroidY = sumY / static_cast<double>(count);
    double radius = 0.0;
    for (int i = 0; i < count; ++i) {
        const double dx = moment.xPx[static_cast<std::size_t>(i)] - moment.centroidX;
        const double dy = moment.yPx[static_cast<std::size_t>(i)] - moment.centroidY;
        radius += dx * dx + dy * dy;
    }
    moment.rmsRadius = std::sqrt(radius / static_cast<double>(count));
    return moment;
}

SpectralStudy measureSpectralEdge(const Camera& camera, const Lens& lens) {
    (void)camera;
    const double bands[][2] = {{450.0, 49.9}, {550.0, 50.0}, {650.0, 50.2}};
    const float referenceV = 50.0f * 2000.0f / (2000.0f - 50.0f);
    SpectralStudy study;
    for (const double* band : bands) {
        Lens colored = lens;
        colored.focalLengthMm = static_cast<float>(band[1]);
        colored.sensorDistanceMm = referenceV;
        colored.focusMm = 2000.0f;
        const EdgeRow row = [&]() {
            EdgeStudy one;
            (void)one;
            return reduceProfile(colored, 2000.0, 128, 128, 1.0 / 16.0);
        }();
        SpectralRow spectral;
        spectral.wavelengthNm = band[0];
        spectral.focalMm = band[1];
        const double v = static_cast<double>(referenceV);
        const double pitch = static_cast<double>(lens.sensorHeightMm) / static_cast<double>(kHeight);
        spectral.vergence = 1.0 / band[1] - 1.0 / v - 1.0 / 2000.0;
        spectral.predictedPx = static_cast<double>(lens.diameterMm) * v * std::fabs(spectral.vergence) / pitch;
        spectral.measuredPx = row.measuredPx;
        spectral.profile = row.profile;
        study.rows.push_back(spectral);
    }
    Lens flat = lens;
    flat.focalLengthMm = 50.0f;
    flat.sensorDistanceMm = referenceV;
    const EdgeRow collapsed = reduceProfile(flat, 2000.0, 128, 128, 1.0 / 16.0);
    study.collapsed = collapsed.measuredPx <= 0.25;
    return study;
}

namespace {

double firstMinimum(const std::vector<double>& radius, const std::vector<double>& intensity) {
    for (std::size_t i = 1; i + 1 < intensity.size(); ++i) {
        if (intensity[i] < intensity[i - 1] && intensity[i] <= intensity[i + 1] && intensity[i + 1] > intensity[i]) {
            const double y0 = intensity[i - 1];
            const double y1 = intensity[i];
            const double y2 = intensity[i + 1];
            const double denom = (y0 - 2.0 * y1 + y2);
            double shift = 0.0;
            if (std::fabs(denom) > 1e-12) {
                shift = 0.5 * (y0 - y2) / denom;
                if (shift < -1.0) {
                    shift = -1.0;
                }
                if (shift > 1.0) {
                    shift = 1.0;
                }
            }
            const double step = radius[1] - radius[0];
            return radius[i] + shift * step;
        }
    }
    return -1.0;
}

std::vector<double> radialCut(double diameterMm, double lambdaMm, double vMm, const std::vector<double>& radiusMm, int grid, int axis) {
    std::vector<std::complex<double>> amplitude(radiusMm.size());
    const double pupil = 0.5 * diameterMm;
    for (int j = 0; j < grid; ++j) {
        const double y = -pupil + (static_cast<double>(j) + 0.5) * (2.0 * pupil / static_cast<double>(grid));
        for (int i = 0; i < grid; ++i) {
            const double x = -pupil + (static_cast<double>(i) + 0.5) * (2.0 * pupil / static_cast<double>(grid));
            if (x * x + y * y > pupil * pupil) {
                continue;
            }
            const double coordinate = axis == 0 ? x : y;
            for (std::size_t r = 0; r < radiusMm.size(); ++r) {
                const double phase = -2.0 * kPi * coordinate * radiusMm[r] / (lambdaMm * vMm);
                amplitude[r] += std::complex<double>(std::cos(phase), std::sin(phase));
            }
        }
    }
    std::vector<double> intensity(radiusMm.size());
    double peak = 0.0;
    for (std::size_t r = 0; r < radiusMm.size(); ++r) {
        intensity[r] = std::norm(amplitude[r]);
        peak = std::max(peak, intensity[r]);
    }
    if (peak > 0.0) {
        for (double& value : intensity) {
            value /= peak;
        }
    }
    return intensity;
}

}  // namespace

DiffractionCut measureDiffraction(int pupilGrid) {
    const double f = 50.0;
    const double s = 2000.0;
    const double v = f * s / (s - f);
    const double diameter = 25.0;
    const double lambda = 0.00055;
    DiffractionCut cut;
    cut.predictedRadiusUm = 1.22 * lambda * (v / diameter) * 1000.0;
    cut.geometricDiameterUm = 0.0;
    cut.pixelPitchUm = 10.0;
    const int count = static_cast<int>(std::lround(8.0 / 0.05)) + 1;
    cut.radiusUm.resize(static_cast<std::size_t>(count));
    std::vector<double> radiusMm(static_cast<std::size_t>(count));
    for (int i = 0; i < count; ++i) {
        cut.radiusUm[static_cast<std::size_t>(i)] = 0.05 * static_cast<double>(i);
        radiusMm[static_cast<std::size_t>(i)] = cut.radiusUm[static_cast<std::size_t>(i)] * 0.001;
    }
    cut.intensityX = radialCut(diameter, lambda, v, radiusMm, pupilGrid, 0);
    cut.intensityY = radialCut(diameter, lambda, v, radiusMm, pupilGrid, 1);
    cut.observedXUm = firstMinimum(cut.radiusUm, cut.intensityX);
    cut.observedYUm = firstMinimum(cut.radiusUm, cut.intensityY);
    const int fineCount = static_cast<int>(std::lround(8.0 / 0.025)) + 1;
    std::vector<double> fineUm(static_cast<std::size_t>(fineCount));
    std::vector<double> fineMm(static_cast<std::size_t>(fineCount));
    for (int i = 0; i < fineCount; ++i) {
        fineUm[static_cast<std::size_t>(i)] = 0.025 * static_cast<double>(i);
        fineMm[static_cast<std::size_t>(i)] = fineUm[static_cast<std::size_t>(i)] * 0.001;
    }
    const std::vector<double> fineX = radialCut(diameter, lambda, v, fineMm, pupilGrid * 2, 0);
    const std::vector<double> fineY = radialCut(diameter, lambda, v, fineMm, pupilGrid * 2, 1);
    cut.refinedXUm = firstMinimum(fineUm, fineX);
    cut.refinedYUm = firstMinimum(fineUm, fineY);
    const std::vector<double> half = radialCut(diameter * 0.5, lambda, v, radiusMm, pupilGrid, 0);
    cut.halfDiameterUm = firstMinimum(cut.radiusUm, half);
    return cut;
}
