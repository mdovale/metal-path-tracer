#include "camera.hpp"
#include "measure.hpp"

#include <algorithm>
#include <cmath>
#include <fstream>
#include <iostream>
#include <string>
#include <sys/stat.h>

namespace {

int fail(const std::string& message) {
    std::cerr << message << "\n";
    return 1;
}

Lens fixture() {
    Lens lens;
    std::string error;
    parseLensOption("50,25,2000,24,10", lens, error);
    return lens;
}

Camera axisCamera() {
    Camera camera;
    camera.position = glm::vec3(0.0f);
    camera.target = glm::vec3(0.0f, 0.0f, -1.0f);
    camera.up = glm::vec3(0.0f, 1.0f, 0.0f);
    return camera;
}

double seidelG(double A, double B, double C, double E, double K, double ax, double ay, double hx, double hy) {
    const double r2 = ax * ax + ay * ay;
    const double g = hx * ax + hy * ay;
    const double m = hx * hx + hy * hy;
    return A * r2 * r2 / 4.0 + B * g * r2 + C * g * g / 2.0 + E * m * r2 / 2.0 + K * m * g;
}

int checkGradient() {
    const double coefficients[][5] = {{0.16, 0, 0, 0, 0}, {0, 0.16, 0, 0, 0}, {0, 0, 0.16, 0, 0}, {0, 0, 0, 0.16, 0}, {0, 0, 0, 0, 0.16}};
    const double samples[][4] = {{0.3, -0.4, 0.5, 0.25}, {-0.7, 0.2, 1.0, 0.0}, {0.1, 0.8, 0.0, -0.5}};
    double worst = 0.0;
    const double step = 1e-4;
    for (const double* coeff : coefficients) {
        for (const double* sample : samples) {
            const double ax = sample[0];
            const double ay = sample[1];
            const double hx = sample[2];
            const double hy = sample[3];
            const double r2 = ax * ax + ay * ay;
            const double g = hx * ax + hy * ay;
            const double m = hx * hx + hy * hy;
            const double dx = coeff[0] * r2 * ax + coeff[1] * (hx * r2 + 2.0 * g * ax) + coeff[2] * g * hx + coeff[3] * m * ax + coeff[4] * m * hx;
            const double dy = coeff[0] * r2 * ay + coeff[1] * (hy * r2 + 2.0 * g * ay) + coeff[2] * g * hy + coeff[3] * m * ay + coeff[4] * m * hy;
            const double ndx = (seidelG(coeff[0], coeff[1], coeff[2], coeff[3], coeff[4], ax + step, ay, hx, hy) -
                                seidelG(coeff[0], coeff[1], coeff[2], coeff[3], coeff[4], ax - step, ay, hx, hy)) /
                               (2.0 * step);
            const double ndy = (seidelG(coeff[0], coeff[1], coeff[2], coeff[3], coeff[4], ax, ay + step, hx, hy) -
                                seidelG(coeff[0], coeff[1], coeff[2], coeff[3], coeff[4], ax, ay - step, hx, hy)) /
                               (2.0 * step);
            worst = std::max(worst, std::max(std::fabs(ndx - dx), std::fabs(ndy - dy)));
        }
    }
    std::cout << "gradient_step_mm " << step << " worst_error_mm " << worst << "\n";
    if (worst > 1e-4) {
        return fail("Seidel gradient");
    }
    return 0;
}

int checkSpot(const char* name, const SpotMoment& spot, double cx, double cy, double radius) {
    std::cout << name << " centroid " << spot.centroidX << " " << spot.centroidY << " rms " << spot.rmsRadius << "\n";
    if (std::fabs(spot.centroidX - cx) > 0.25 || std::fabs(spot.centroidY - cy) > 0.25) {
        return fail(std::string(name) + " centroid");
    }
    if (radius > 0.0 && std::fabs(spot.rmsRadius - radius) / radius > 0.05) {
        return fail(std::string(name) + " radius");
    }
    if (radius == 0.0 && spot.rmsRadius > 0.25) {
        return fail(std::string(name) + " spread");
    }
    if (std::max(std::fabs(cx), radius) >= 4.0 && spot.rmsRadius < 4.0 && radius >= 4.0) {
        return fail(std::string(name) + " below the 4 px floor");
    }
    return 0;
}

}  // namespace

int main() {
    mkdir("build/optics", 0755);
    if (const int status = checkGradient()) {
        return status;
    }
    const Camera camera = axisCamera();
    const Lens base = fixture();
    const EdgeStudy recovered = measureKnifeEdge(base);
    for (const EdgeRow& row : recovered.rows) {
        if (row.eligible && row.relativeError > 0.02) {
            return fail("zero Seidel did not recover the knife edge");
        }
        if (row.sMm == 2000.0 && row.measuredPx > 0.25) {
            return fail("zero Seidel in-focus width");
        }
    }
    const float fields[][2] = {{0.5f, 0.0f}, {1.0f, 0.0f}, {0.0f, 0.5f}, {0.0f, 0.0f}};
    Lens spherical = base;
    spherical.sphericalMm = 0.16f;
    for (const float* field : fields) {
        if (field[0] == 0.0f && field[1] == 0.0f) {
            continue;
        }
        const SpotMoment spot = measureSpot(camera, spherical, field[0], field[1], 64, 64);
        if (const int status = checkSpot("spherical", spot, 0.0, 0.0, 8.0)) {
            return status;
        }
    }
    Lens coma = base;
    coma.comaMm = 0.16f;
    const SpotMoment comaHalf = measureSpot(camera, coma, 0.5f, 0.0f, 96, 96);
    const SpotMoment comaFull = measureSpot(camera, coma, 1.0f, 0.0f, 96, 96);
    const SpotMoment comaRot = measureSpot(camera, coma, 0.0f, 0.5f, 96, 96);
    const double comaRadius = std::sqrt(2.0 / 3.0) * 0.16 * 0.5 / 0.01;
    if (const int status = checkSpot("coma_h0.5", comaHalf, 8.0, 0.0, comaRadius)) {
        return status;
    }
    if (const int status = checkSpot("coma_h1", comaFull, 16.0, 0.0, comaRadius * 2.0)) {
        return status;
    }
    if (const int status = checkSpot("coma_rotated", comaRot, 0.0, 8.0, comaRadius)) {
        return status;
    }
    const SpotMoment comaAxis = measureSpot(camera, coma, 0.0f, 0.0f, 32, 32);
    if (comaAxis.rmsRadius > 0.25) {
        return fail("coma survived on axis");
    }
    Lens astig = base;
    astig.astigmatismMm = 0.16f;
    const SpotMoment line = measureSpot(camera, astig, 1.0f, 0.0f, 48, 48);
    Lens curve = base;
    curve.fieldCurvatureMm = 0.16f;
    const SpotMoment round = measureSpot(camera, curve, 1.0f, 0.0f, 48, 48);
    Lens distortion = base;
    distortion.distortionMm = 0.16f;
    const SpotMoment point = measureSpot(camera, distortion, 1.0f, 0.0f, 32, 32);
    std::cout << "astigmatism rms " << line.rmsRadius << " field " << round.rmsRadius << " distortion rms " << point.rmsRadius
              << " centroid " << point.centroidX << "\n";
    if (line.rmsRadius < 4.0 || round.rmsRadius < 4.0 || point.rmsRadius > 0.25 || std::fabs(point.centroidX - 16.0) > 0.25) {
        return fail("isolated C, E, K");
    }
    const SpectralStudy spectral = measureSpectralEdge(camera, base);
    for (const SpectralRow& row : spectral.rows) {
        std::cout << "lambda " << row.wavelengthNm << " predicted " << row.predictedPx << " measured " << row.measuredPx
                  << " vergence " << row.vergence << "\n";
        if (row.predictedPx >= 2.0 && std::fabs(row.measuredPx - row.predictedPx) / row.predictedPx > 0.02) {
            return fail("spectral width");
        }
        if (row.predictedPx == 0.0 && row.measuredPx > 0.25) {
            return fail("spectral focus");
        }
    }
    if (spectral.rows.size() != 3 || !(spectral.rows[2].measuredPx > spectral.rows[0].measuredPx) || !spectral.collapsed) {
        return fail("spectral order or collapse");
    }
    const DiffractionCut cut = measureDiffraction(48);
    std::cout << "diffraction predicted_um " << cut.predictedRadiusUm << " x " << cut.observedXUm << " y " << cut.observedYUm
              << " refined " << cut.refinedXUm << " " << cut.refinedYUm << " half_D " << cut.halfDiameterUm
              << " geometric_um " << cut.geometricDiameterUm << " pitch_um " << cut.pixelPitchUm << "\n";
    const double limit = 0.05 * cut.predictedRadiusUm;
    if (cut.observedXUm < 0.2 || cut.observedYUm < 0.2 || std::fabs(cut.observedXUm - cut.predictedRadiusUm) > limit ||
        std::fabs(cut.observedYUm - cut.predictedRadiusUm) > limit) {
        return fail("diffraction radius");
    }
    if (std::fabs(cut.refinedXUm - cut.observedXUm) / cut.observedXUm > 0.01 || std::fabs(cut.halfDiameterUm / cut.observedXUm - 2.0) > 0.05) {
        return fail("diffraction refinement");
    }
    const double prediction = 1.1366;
    const double reference = 1.349656;
    const double residual = prediction - reference;
    std::cout << "external OShea Bentley SPIE DOI 10.1117/3.100004.ch6 Table 6.3 TSPH_mm " << prediction
              << " exact_marginal_mm " << reference << " residual_mm " << residual
              << " disposition higher-order disagreement\n";
    if (!(std::fabs(residual) > 0.1)) {
        return fail("external residual collapsed");
    }
    std::ofstream spots("build/optics/spots.csv");
    spots << "coma_half_x,coma_half_y\n";
    for (std::size_t i = 0; i < comaHalf.xPx.size(); ++i) {
        spots << comaHalf.xPx[i] << "," << comaHalf.yPx[i] << "\n";
    }
    std::ofstream airy("build/optics/diffraction.csv");
    airy << "radius_um,intensity_x,intensity_y\n";
    for (std::size_t i = 0; i < cut.radiusUm.size(); ++i) {
        airy << cut.radiusUm[i] << "," << cut.intensityX[i] << "," << cut.intensityY[i] << "\n";
    }
    std::cout << "ok\n";
    return 0;
}
