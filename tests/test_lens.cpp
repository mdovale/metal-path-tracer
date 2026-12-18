#include "camera.hpp"
#include "measure.hpp"

#include <cmath>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <string>
#include <sys/stat.h>

namespace {

int fail(const std::string& message) {
    std::cerr << message << "\n";
    return 1;
}

bool near(double a, double b, double eps) { return std::fabs(a - b) <= eps; }

Lens fixture() {
    Lens lens;
    std::string error;
    if (!parseLensOption("50,25,2000,24,10", lens, error)) {
        lens.enabled = false;
    }
    return lens;
}

Camera axisCamera() {
    Camera camera;
    camera.position = glm::vec3(0.0f);
    camera.target = glm::vec3(0.0f, 0.0f, -1.0f);
    camera.up = glm::vec3(0.0f, 1.0f, 0.0f);
    camera.fieldOfViewDegrees = 45.0f;
    return camera;
}

float planeHitX(const Ray& ray, float zPlane) {
    const float t = (zPlane - ray.origin.z) / ray.direction.z;
    return ray.origin.x + t * ray.direction.x;
}

int checkParser() {
    Lens lens;
    std::string error;
    const char* bad[] = {"", "50,25,2000,24", "50,25,2000,24,10,", "50,25,2000,24,10x", "inf,25,2000,24,10",
                         "nan,1,2,3,4", "50,25,50,24,10", "50,-1,2000,24,10", "0,25,2000,24,10", "50,25,2000,0,10",
                         "50,25,2000,24,0", "1e999,25,1e999,24,10"};
    for (const char* text : bad) {
        if (parseLensOption(text, lens, error)) {
            return fail(std::string("accepted bad lens ") + text);
        }
    }
    if (!parseLensOption("50,25,2000,24,10", lens, error) || !lens.enabled) {
        return fail(error.empty() ? "fixture lens rejected" : error);
    }
    if (!parseSeidelOption("-0.1,0.2,-0.3,0.4,0.5", lens, error)) {
        return fail(error);
    }
    if (parseSeidelOption("1,2,3,4,5,6", lens, error)) {
        return fail("accepted trailing Seidel junk");
    }
    return 0;
}

int checkGeometry() {
    const Camera camera = axisCamera();
    const Lens lens = fixture();
    const float width = 3600.0f;
    const float height = 2400.0f;
    glm::vec3 right(0.0f);
    glm::vec3 up(0.0f);
    glm::vec3 forward(0.0f);
    cameraBasis(camera, right, up, forward);
    if (right.x <= 0.0f || up.y <= 0.0f || forward.z >= 0.0f) {
        return fail("basis signs");
    }
    const float sensor = lensSensorDistanceMm(lens);
    const float frags[][2] = {{1800.0f, 1200.0f}, {2100.0f, 1500.0f}};
    const float pupils[][2] = {{1.0f, 0.0f}, {1.0f, 0.25f}, {1.0f, 0.5f}, {1.0f, 0.75f}};
    for (const float* frag : frags) {
        const float filmX = (frag[0] - 0.5f * width) * lens.sensorHeightMm / height;
        const float filmY = (frag[1] - 0.5f * height) * lens.sensorHeightMm / height;
        const glm::vec3 ideal = camera.position + (lens.focusMm / lens.mmPerSceneUnit) * (forward + (filmX * right + filmY * up) / sensor);
        for (const float* pupil : pupils) {
            const Ray ray = lensRay(camera, lens, width, height, frag[0], frag[1], pupil[0], pupil[1]);
            const float t = glm::dot(ideal - ray.origin, forward) / glm::dot(ray.direction, forward);
            const glm::vec3 hit = ray.origin + ray.direction * t;
            const float missMm = glm::length(hit - ideal) * lens.mmPerSceneUnit;
            if (missMm > 1e-5f * lens.focusMm) {
                return fail("pupil rays miss the focus point by " + std::to_string(missMm) + " mm");
            }
        }
    }
    const Ray positive = lensRay(camera, lens, width, height, 2100.0f, 1500.0f, 0.0f, 0.0f);
    const float tPositive = glm::dot(forward, positive.direction);
    if (std::fabs(positive.origin.x) > 1e-4f || positive.direction.x <= 0.0f || positive.direction.y <= 0.0f || tPositive <= 0.0f) {
        return fail("off-axis chief ray sign");
    }
    const Ray wide = lensRay(camera, lens, width, height, 1800.0f, 1200.0f, 1.0f, 0.0f);
    const Ray chief = lensRay(camera, lens, width, height, 1800.0f, 1200.0f, 0.0f, 0.0f);
    const float nearPlane = -1000.0f / lens.mmPerSceneUnit;
    const float farPlane = -3000.0f / lens.mmPerSceneUnit;
    const float nearDelta = planeHitX(wide, nearPlane) - planeHitX(chief, nearPlane);
    const float farDelta = planeHitX(wide, farPlane) - planeHitX(chief, farPlane);
    if (!(nearDelta * farDelta < 0.0f)) {
        return fail("pupil offset did not reverse across focus");
    }
    Lens doubled = lens;
    doubled.mmPerSceneUnit *= 2.0f;
    const Ray base = lensRay(camera, lens, width, height, 1800.0f, 1200.0f, 0.64f, 0.3f);
    const Ray scaled = lensRay(camera, doubled, width, height, 1800.0f, 1200.0f, 0.64f, 0.3f);
    const float aperture = glm::length(base.origin - camera.position);
    const float aperture2 = glm::length(scaled.origin - camera.position);
    if (!near(aperture2, 0.5f * aperture, 1e-5 * aperture)) {
        return fail("doubling k did not halve the aperture");
    }
    const float depth = lens.focusMm / lens.mmPerSceneUnit;
    const float depth2 = doubled.focusMm / doubled.mmPerSceneUnit;
    if (!near(depth2, 0.5f * depth, 1e-5 * depth)) {
        return fail("doubling k did not halve the focus depth");
    }
    const double meanSquare = diskMeanSquareRadius(lens.diameterMm, 128, 128);
    const double expected = static_cast<double>(lens.diameterMm) * lens.diameterMm / 8.0;
    if (std::fabs(meanSquare - expected) / expected > 0.01) {
        return fail("pupil second moment");
    }
    const float matchedH = 2.0f * sensor * std::tan(0.5f * glm::radians(camera.fieldOfViewDegrees));
    Lens matched = lens;
    matched.sensorHeightMm = matchedH;
    const float samples[][2] = {{0.5f, 0.5f}, {0.2f, 0.8f}, {0.9f, 0.1f}};
    for (const float* sample : samples) {
        const float fragX = sample[0] * width;
        const float fragY = sample[1] * height;
        const Ray pin = primaryRay(camera, width, height, fragX, fragY);
        const Ray chiefRay = lensRay(camera, matched, width, height, fragX, fragY, 0.0f, 0.0f);
        if (glm::dot(glm::normalize(pin.direction), glm::normalize(chiefRay.direction)) < 1.0f - 1e-5f) {
            return fail("matched-FOV chief ray");
        }
    }
    return 0;
}

int checkEdge(const EdgeStudy& study) {
    std::cout << "s_mm predicted_px measured_px signed_error_px relative_error disposition\n";
    for (const EdgeRow& row : study.rows) {
        const char* disposition = "excluded";
        if (row.sMm == 2000.0) {
            disposition = "in-focus";
        } else if (row.eligible) {
            disposition = "gated";
        }
        std::cout << row.sMm << " " << row.predictedPx << " " << row.measuredPx << " " << row.signedErrorPx << " "
                  << (row.eligible ? row.relativeError : 0.0) << " " << disposition << "\n";
        if (row.profile.size() < 3 || !(row.profile.front() < 0.01) || !(row.profile.back() > 0.99)) {
            return fail("knife edge is clipped at " + std::to_string(row.sMm));
        }
        for (std::size_t i = 1; i < row.profile.size(); ++i) {
            if (row.profile[i] + 1e-6 < row.profile[i - 1]) {
                return fail("knife edge decreased");
            }
        }
        const double weight = row.profile.back() - row.profile.front();
        if (std::fabs(weight - 1.0) > 1e-5) {
            return fail("knife-edge weight");
        }
        if (row.eligible && row.relativeError > 0.02) {
            return fail("knife edge relative error at " + std::to_string(row.sMm));
        }
        if (row.sMm == 2000.0 && row.measuredPx > 0.25) {
            return fail("in-focus width");
        }
    }
    if (study.worstEligible < 0 || study.refinedChange > 0.005) {
        return fail("refinement changed the diameter by " + std::to_string(study.refinedChange));
    }
    const double ratio = study.halvedDiameterPx / study.fullDiameterAt1000;
    if (std::fabs(ratio - 0.5) / 0.5 > 0.02) {
        return fail("halving D did not halve the diameter");
    }
    std::cout << "worst_eligible_index " << study.worstEligible << " refinement_relative_change " << study.refinedChange
              << " half_D_px " << study.halvedDiameterPx << "\n";
    return 0;
}

int checkCli() {
    if (std::system("./PathTracer -d 1 -w 8 -h 4 -p 2 -L 50,25,10,24,10 >/tmp/lens-bad.txt 2>&1") == 0) {
        return fail("short focus distance should fail");
    }
    if (std::system("grep -F -q 'S > f' /tmp/lens-bad.txt") != 0) {
        return fail("missing range diagnostic");
    }
    if (std::system("./PathTracer -d 1 -w 16 -h 8 -a -p 2 -L 50,25,2000,24,10 >/tmp/lens-a.txt") != 0) {
        return fail("heat map with -L failed");
    }
    if (std::system("cp output.bmp /tmp/lens-a.bmp") != 0) {
        return fail("copy");
    }
    if (std::system("./PathTracer -d 1 -L 50,25,2000,24,10 -a -w 16 -h 8 -p 2 >/tmp/lens-b.txt") != 0) {
        return fail("heat map with -L after failed");
    }
    if (std::system("cmp /tmp/lens-a.bmp output.bmp") != 0) {
        return fail("-a -L order changed the heat map");
    }
    if (std::system("./PathTracer -d 1 -a -w 16 -h 8 -p 2 >/tmp/lens-c.txt") != 0) {
        return fail("plain heat map failed");
    }
    if (std::system("cmp /tmp/lens-a.bmp output.bmp") != 0) {
        return fail("-L changed the heat map");
    }
    if (std::system("./PathTracer -d 1 -p 2 -w 32 -h 16 -s 2 -b 2 -t 2 -L 50,25,2000,24,10 >/tmp/lens-cpu1.txt") != 0) {
        return fail("cpu lens render failed");
    }
    if (std::system("cp output.bmp /tmp/lens-cpu1.bmp") != 0) {
        return fail("copy lens");
    }
    if (std::system("./PathTracer -d 1 -p 2 -w 32 -h 16 -s 2 -b 2 -t 2 -L 50,25,2000,24,10 >/tmp/lens-cpu2.txt") != 0) {
        return fail("cpu lens second render failed");
    }
    if (std::system("cmp /tmp/lens-cpu1.bmp output.bmp") != 0) {
        return fail("cpu lens renders differ");
    }
    if (std::system("./PathTracer -d 1 -w 64 -h 32 -s 2 -b 2 -t 2 -p 2 >/tmp/lens-pin.txt") != 0) {
        return fail("pinhole replay failed");
    }
    if (std::system("cmp output.bmp build/fused.UbuuZZ/cpu-1.bmp") != 0) {
        return fail("pinhole no longer matches the phase 0 CPU frame");
    }
    if (std::system("./PathTracer -d 0 -w 8 -h 4 -p 2 -L 50,25,2000,24,10 >/tmp/lens-metal.txt 2>&1") == 0) {
        return fail("Metal lens beauty should fail until the generator is ported");
    }
    return 0;
}

}  // namespace

int main() {
    if (const int status = checkParser()) {
        return status;
    }
    if (const int status = checkGeometry()) {
        return status;
    }
    const EdgeStudy study = measureKnifeEdge(fixture(), 128, 128, 1.0 / 16.0);
    if (const int status = checkEdge(study)) {
        return status;
    }
    mkdir("build/optics", 0755);
    std::ofstream edge("build/optics/edge.csv");
    edge << "s_mm,offset_px,visibility\n";
    for (const EdgeRow& row : study.rows) {
        for (std::size_t i = 0; i < row.profile.size(); ++i) {
            edge << row.sMm << "," << row.offsets[i] << "," << row.profile[i] << "\n";
        }
    }
    if (const int status = checkCli()) {
        return status;
    }
    std::cout << "ok\n";
    return 0;
}
