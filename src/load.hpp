#pragma once

#include "image.hpp"
#include "triangle.hpp"

#include <string>
#include <vector>

struct MeshData {
    std::vector<Triangle> triangles;
    std::vector<glm::vec3> normals;
    std::vector<glm::vec2> texcoords;
};

// Sibling checkout. Paths are relative to the working directory, for example
// "models/bust-of-menelaus.stl".
std::string siblingAsset(const std::string& relative);

std::vector<Triangle> loadStl(const std::string& path);
MeshData loadObj(const std::string& path);
Image loadTexture(const std::string& path);
Image loadHdr(const std::string& path);
