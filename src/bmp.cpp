#include "bmp.hpp"

#include <cstdint>
#include <fstream>
#include <vector>

namespace {

void storeU16(std::uint8_t* dst, std::uint16_t value) {
    dst[0] = static_cast<std::uint8_t>(value & 0xffu);
    dst[1] = static_cast<std::uint8_t>((value >> 8) & 0xffu);
}

void storeU32(std::uint8_t* dst, std::uint32_t value) {
    dst[0] = static_cast<std::uint8_t>(value & 0xffu);
    dst[1] = static_cast<std::uint8_t>((value >> 8) & 0xffu);
    dst[2] = static_cast<std::uint8_t>((value >> 16) & 0xffu);
    dst[3] = static_cast<std::uint8_t>((value >> 24) & 0xffu);
}

std::uint8_t quantize(float channel) {
    if (channel < 0.0f) {
        channel = 0.0f;
    } else if (channel > 1.0f) {
        channel = 1.0f;
    }
    return static_cast<std::uint8_t>(static_cast<double>(channel) * 255.0);
}

}  // namespace

bool writeBmp(const std::string& path, const Image& image) {
    if (image.width < 0 || image.height < 0) {
        return false;
    }
    const int width = image.width;
    const int height = image.height;
    const int pad = (-width * 3) & 3;
    const int stride = width * 3 + pad;
    const std::uint32_t pixelBytes = static_cast<std::uint32_t>(stride) * static_cast<std::uint32_t>(height);
    const std::uint32_t fileSize = 54u + pixelBytes;

    std::vector<std::uint8_t> bytes(fileSize, 0);
    bytes[0] = 'B';
    bytes[1] = 'M';
    storeU32(bytes.data() + 2, fileSize);
    storeU16(bytes.data() + 6, 0);
    storeU16(bytes.data() + 8, 0);
    storeU32(bytes.data() + 10, 54u);
    storeU32(bytes.data() + 14, 40u);
    storeU32(bytes.data() + 18, static_cast<std::uint32_t>(width));
    storeU32(bytes.data() + 22, static_cast<std::uint32_t>(height));
    storeU16(bytes.data() + 26, 1u);
    storeU16(bytes.data() + 28, 24u);

    for (int y = 0; y < height; ++y) {
        std::uint8_t* row = bytes.data() + 54 + static_cast<std::size_t>(y) * static_cast<std::size_t>(stride);
        for (int x = 0; x < width; ++x) {
            float r = 0.0f;
            float g = 0.0f;
            float b = 0.0f;
            image.get(x, y, r, g, b);
            row[x * 3 + 0] = quantize(b);
            row[x * 3 + 1] = quantize(g);
            row[x * 3 + 2] = quantize(r);
        }
    }

    std::ofstream out(path, std::ios::binary);
    if (!out) {
        return false;
    }
    out.write(reinterpret_cast<const char*>(bytes.data()), static_cast<std::streamsize>(bytes.size()));
    return static_cast<bool>(out);
}
