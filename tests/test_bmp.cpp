#include "bmp.hpp"
#include "image.hpp"

#include <cstdint>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <vector>

namespace {

int fail(const char* message) {
    std::cerr << message << "\n";
    return 1;
}

std::uint16_t loadU16(const std::uint8_t* src) {
    return static_cast<std::uint16_t>(src[0] | (src[1] << 8));
}

std::uint32_t loadU32(const std::uint8_t* src) {
    return static_cast<std::uint32_t>(src[0] | (src[1] << 8) | (src[2] << 16) | (src[3] << 24));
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

int main() {
    Image image(3, 2);
    image.set(0, 0, 1.0f / 255.0f, 2.0f / 255.0f, 3.0f / 255.0f);
    image.set(1, 0, 10.0f / 255.0f, 20.0f / 255.0f, 30.0f / 255.0f);
    image.set(2, 0, 40.0f / 255.0f, 50.0f / 255.0f, 60.0f / 255.0f);
    image.set(0, 1, 70.0f / 255.0f, 80.0f / 255.0f, 90.0f / 255.0f);
    image.set(1, 1, 1.5f, -0.25f, 0.5f);
    image.set(2, 1, 0.0f, 1.0f, 200.0f / 255.0f);

    const std::filesystem::path dir = std::filesystem::temp_directory_path() / "mpt-bmp-roundtrip";
    std::filesystem::create_directories(dir);
    const std::filesystem::path path = dir / "output.bmp";
    std::filesystem::remove(path);
    if (!writeBmp(path.string(), image)) {
        return fail("writeBmp failed");
    }

    std::ifstream in(path, std::ios::binary);
    std::vector<std::uint8_t> file((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
    if (file.size() < 54 || file[0] != 'B' || file[1] != 'M') {
        return fail("missing BM header");
    }
    const int pad = (-image.width * 3) & 3;
    const int stride = image.width * 3 + pad;
    const std::uint32_t expectedSize = 54u + static_cast<std::uint32_t>(stride * image.height);
    if (loadU32(file.data() + 2) != expectedSize || file.size() != expectedSize) {
        return fail("file size mismatch");
    }
    if (loadU32(file.data() + 10) != 54u || loadU32(file.data() + 14) != 40u) {
        return fail("header offsets mismatch");
    }
    if (loadU32(file.data() + 18) != 3u || loadU32(file.data() + 22) != 2u) {
        return fail("dimensions mismatch");
    }
    if (loadU16(file.data() + 26) != 1u || loadU16(file.data() + 28) != 24u) {
        return fail("bit count mismatch");
    }
    if (loadU32(file.data() + 30) != 0u) {
        return fail("compression mismatch");
    }

    for (int y = 0; y < image.height; ++y) {
        const std::uint8_t* row = file.data() + 54 + y * stride;
        for (int x = 0; x < image.width; ++x) {
            float r = 0.0f;
            float g = 0.0f;
            float b = 0.0f;
            image.get(x, y, r, g, b);
            const std::uint8_t qb = quantize(b);
            const std::uint8_t qg = quantize(g);
            const std::uint8_t qr = quantize(r);
            if (row[x * 3] != qb || row[x * 3 + 1] != qg || row[x * 3 + 2] != qr) {
                return fail("pixel mismatch");
            }
        }
        for (int p = image.width * 3; p < stride; ++p) {
            if (row[p] != 0) {
                return fail("pad byte mismatch");
            }
        }
    }

    // The first stored row is buffer row 0, which is the bottom of a positive-height BMP.
    if (file[54] != quantize(3.0f / 255.0f) || file[56] != quantize(1.0f / 255.0f)) {
        return fail("bottom row is not buffer row 0");
    }

    std::cout << "ok\n";
    return 0;
}
