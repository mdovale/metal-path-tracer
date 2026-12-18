#pragma once

#include "image.hpp"

#include <string>

// Write a 24-bit BMP. Channels are clamped to [0, 1] and truncated toward zero
// after scaling by 255. Buffer row 0 is the bottom row of the file.
bool writeBmp(const std::string& path, const Image& image);
