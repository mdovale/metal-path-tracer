#pragma once

#include <cstddef>
#include <vector>

// Row-major RGB float buffer. Pixel (x, 0) is the bottom row of a written BMP.
struct Image {
    int width = 0;
    int height = 0;
    std::vector<float> rgb;

    Image() = default;
    Image(int width, int height);

    std::size_t pixelCount() const;
    bool contains(int x, int y) const;
    void set(int x, int y, float r, float g, float b);
    void get(int x, int y, float& r, float& g, float& b) const;
};

// Nearest sample. Coordinates wrap with fract. An empty image or an out-of-range
// index returns black.
void sampleImage(const Image& image, float u, float v, float& r, float& g, float& b);
