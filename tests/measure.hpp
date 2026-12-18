#pragma once

#include "camera.hpp"

#include <vector>

struct EdgeRow {
    double sMm = 0.0;
    double predictedPx = 0.0;
    double measuredPx = 0.0;
    double centroidPx = 0.0;
    double signedErrorPx = 0.0;
    double relativeError = 0.0;
    bool eligible = false;
    std::vector<double> profile;
    std::vector<double> offsets;
};

struct EdgeStudy {
    std::vector<EdgeRow> rows;
    int worstEligible = -1;
    double refinedChange = 0.0;
    double halvedDiameterPx = 0.0;
    double fullDiameterAt1000 = 0.0;
};

// Ideal thin-lens knife edge. The estimator does not take the predicted diameter.
EdgeStudy measureKnifeEdge(const Lens& lens, int radial = 128, int angular = 128, double stepPx = 1.0 / 16.0);

double diskMeanSquareRadius(float diameterMm, int radial, int angular);

struct SpotMoment {
    double centroidX = 0.0;
    double centroidY = 0.0;
    double rmsRadius = 0.0;
    std::vector<float> xPx;
    std::vector<float> yPx;
};

SpotMoment measureSpot(const Camera& camera, const Lens& lens, float fieldX, float fieldY, int radial = 128, int angular = 128);

struct SpectralRow {
    double wavelengthNm = 0.0;
    double focalMm = 0.0;
    double predictedPx = 0.0;
    double measuredPx = 0.0;
    double vergence = 0.0;
    std::vector<double> profile;
};

struct SpectralStudy {
    std::vector<SpectralRow> rows;
    bool collapsed = false;
};

SpectralStudy measureSpectralEdge(const Camera& camera, const Lens& lens);

struct DiffractionCut {
    double predictedRadiusUm = 0.0;
    double observedXUm = 0.0;
    double observedYUm = 0.0;
    double refinedXUm = 0.0;
    double refinedYUm = 0.0;
    double halfDiameterUm = 0.0;
    double geometricDiameterUm = 0.0;
    double pixelPitchUm = 10.0;
    std::vector<double> radiusUm;
    std::vector<double> intensityX;
    std::vector<double> intensityY;
};
DiffractionCut measureDiffraction(int pupilGrid = 64);
