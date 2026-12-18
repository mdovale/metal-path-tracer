#include "image.hpp"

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
