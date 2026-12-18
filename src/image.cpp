#include "image.hpp"

#include <cmath>
#include <stdexcept>

Image::Image(int widthIn, int heightIn) : width(widthIn), height(heightIn) {
    if (width < 0 || height < 0) {
        throw std::invalid_argument("image dimensions must be non-negative");
    }
    rgb.assign(static_cast<std::size_t>(width) * static_cast<std::size_t>(height) * 3u, 0.0f);
}

std::size_t Image::pixelCount() const {
    return static_cast<std::size_t>(width) * static_cast<std::size_t>(height);
}

bool Image::contains(int x, int y) const {
    return x >= 0 && y >= 0 && x < width && y < height;
}

void Image::set(int x, int y, float r, float g, float b) {
    const std::size_t i = (static_cast<std::size_t>(y) * static_cast<std::size_t>(width) + static_cast<std::size_t>(x)) * 3u;
    rgb[i] = r;
    rgb[i + 1u] = g;
    rgb[i + 2u] = b;
}

void Image::get(int x, int y, float& r, float& g, float& b) const {
    const std::size_t i = (static_cast<std::size_t>(y) * static_cast<std::size_t>(width) + static_cast<std::size_t>(x)) * 3u;
    r = rgb[i];
    g = rgb[i + 1u];
    b = rgb[i + 2u];
}

void sampleImage(const Image& image, float u, float v, float& r, float& g, float& b) {
    r = 0.0f;
    g = 0.0f;
    b = 0.0f;
    if (image.width <= 0 || image.height <= 0) {
        return;
    }
    u = u - std::floor(u);
    v = v - std::floor(v);
    const int x = static_cast<int>(u * static_cast<float>(image.width));
    const int y = static_cast<int>(v * static_cast<float>(image.height));
    if (x < 0 || y < 0 || x >= image.width || y >= image.height) {
        return;
    }
    image.get(x, y, r, g, b);
}
