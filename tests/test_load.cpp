#include "image.hpp"
#include "load.hpp"

#include <cmath>
#include <iostream>

namespace {

int fail(const char* message) {
    std::cerr << message << "\n";
    return 1;
}

bool near(float a, float b, float eps = 1e-5f) {
    return std::fabs(a - b) <= eps;
}

}  // namespace

int main() {
    Image pattern(2, 2);
    pattern.set(0, 0, 0.25f, 0.0f, 0.0f);
    pattern.set(1, 0, 0.5f, 0.0f, 0.0f);
    pattern.set(0, 1, 0.75f, 0.0f, 0.0f);
    pattern.set(1, 1, 1.0f, 0.0f, 0.0f);
    float r = 0.0f;
    float g = 0.0f;
    float b = 0.0f;
    sampleImage(pattern, 1.0f, 1.0f, r, g, b);
    if (r != 0.25f) {
        return fail("fract(1) did not wrap to texel 0");
    }
    sampleImage(pattern, 0.6f, 0.1f, r, g, b);
    if (r != 0.5f) {
        return fail("nearest texel");
    }

    const std::vector<Triangle> stl = loadStl(siblingAsset("models/bust-of-menelaus.stl"));
    if (stl.size() != 505848u) {
        return fail("stl triangle count");
    }

    const MeshData obj = loadObj(siblingAsset("models/viking-room/viking_room.obj"));
    if (obj.triangles.size() != 3828u || obj.normals.size() != 3828u * 3u || obj.texcoords.size() != 3828u * 3u) {
        return fail("obj counts");
    }
    if (!near(obj.triangles[0].v0.x, -0.573651f, 1e-5f) || !near(obj.triangles[0].v0.y, 0.001530f, 1e-5f) ||
        !near(obj.triangles[0].v0.z, 0.713748f, 1e-5f)) {
        return fail("obj position");
    }
    if (!near(obj.texcoords[0].x, 0.198708f, 1e-5f) || !near(obj.texcoords[0].y, 1.0f - 0.637534f, 1e-5f)) {
        return fail("obj uv flip");
    }
    if (!near(obj.normals[0].x, 1.0f, 1e-5f) || !near(obj.normals[0].y, 0.0f, 1e-5f)) {
        return fail("obj normal");
    }

    const Image albedo = loadTexture(siblingAsset("models/viking-room/albedo.png"));
    const Image emissive = loadTexture(siblingAsset("models/viking-room/emissive.png"));
    if (albedo.width != 1024 || albedo.height != 1024 || emissive.width != 1024 || emissive.height != 1024) {
        return fail("texture size");
    }
    const Image hdr = loadHdr(siblingAsset("environment/evening_road_01_puresky_2k.hdr"));
    if (hdr.width != 2048 || hdr.height != 1024) {
        return fail("hdr size");
    }
    hdr.get(0, 0, r, g, b);
    if (!std::isfinite(r) || !std::isfinite(g) || !std::isfinite(b)) {
        return fail("hdr texel");
    }

    std::cout << "ok\n";
    return 0;
}
