#include "load.hpp"

#include <cstdlib>
#include <iostream>

#define STB_IMAGE_IMPLEMENTATION
#include "stb_image.h"
#include "stl_reader.h"

#define TINYOBJLOADER_IMPLEMENTATION
#include "tiny_obj_loader.h"

std::string siblingAsset(const std::string& relative) {
    return "../path-tracer/" + relative;
}

std::vector<Triangle> loadStl(const std::string& path) {
    stl_reader::StlMesh<float, unsigned int> mesh(path);
    std::vector<Triangle> triangles(mesh.num_tris());
    for (std::size_t i = 0; i < triangles.size(); ++i) {
        const float* c0 = mesh.tri_corner_coords(i, 0);
        const float* c1 = mesh.tri_corner_coords(i, 1);
        const float* c2 = mesh.tri_corner_coords(i, 2);
        triangles[i].v0 = glm::vec3(c0[0], c0[1], c0[2]);
        triangles[i].v1 = glm::vec3(c1[0], c1[1], c1[2]);
        triangles[i].v2 = glm::vec3(c2[0], c2[1], c2[2]);
        triangles[i].centroid = (triangles[i].v0 + triangles[i].v1 + triangles[i].v2) / 3.0f;
    }
    std::cout << "STL triangle count: " << triangles.size() << std::endl;
    return triangles;
}

MeshData loadObj(const std::string& path) {
    tinyobj::ObjReaderConfig config;
    config.triangulate = true;
    tinyobj::ObjReader reader;
    if (!reader.ParseFromFile(path, config)) {
        if (!reader.Error().empty()) {
            std::cerr << "TinyObjReader: " << reader.Error();
        }
        std::exit(1);
    }
    if (!reader.Warning().empty()) {
        std::cout << "TinyObjReader: " << reader.Warning();
    }

    const tinyobj::attrib_t& attrib = reader.GetAttrib();
    const std::vector<tinyobj::shape_t>& shapes = reader.GetShapes();

    MeshData mesh;
    std::vector<glm::vec3> corners;
    for (const tinyobj::shape_t& shape : shapes) {
        std::size_t indexOffset = 0;
        const std::size_t faceCount = shape.mesh.num_face_vertices.size();
        for (std::size_t face = 0; face < faceCount; ++face) {
            const std::size_t vertexCount = shape.mesh.num_face_vertices[face];
            for (std::size_t vertex = 0; vertex < vertexCount; ++vertex) {
                const tinyobj::index_t index = shape.mesh.indices[indexOffset + vertex];
                const std::size_t vertexIndex = static_cast<std::size_t>(index.vertex_index);
                corners.emplace_back(attrib.vertices[3 * vertexIndex + 0],
                                     attrib.vertices[3 * vertexIndex + 1],
                                     attrib.vertices[3 * vertexIndex + 2]);
                if (index.normal_index >= 0) {
                    const std::size_t normalIndex = static_cast<std::size_t>(index.normal_index);
                    mesh.normals.push_back(glm::normalize(glm::vec3(attrib.normals[3 * normalIndex + 0],
                                                                    attrib.normals[3 * normalIndex + 1],
                                                                    attrib.normals[3 * normalIndex + 2])));
                }
                if (index.texcoord_index >= 0) {
                    const std::size_t texIndex = static_cast<std::size_t>(index.texcoord_index);
                    const float u = attrib.texcoords[2 * texIndex + 0];
                    const float v = attrib.texcoords[2 * texIndex + 1];
                    mesh.texcoords.emplace_back(u, 1.0f - v);
                }
            }
            indexOffset += 3;
        }
    }

    mesh.triangles.reserve(corners.size() / 3);
    for (std::size_t i = 0; i + 2 < corners.size(); i += 3) {
        Triangle triangle;
        triangle.v0 = corners[i];
        triangle.v1 = corners[i + 1];
        triangle.v2 = corners[i + 2];
        triangle.centroid = (triangle.v0 + triangle.v1 + triangle.v2) / 3.0f;
        mesh.triangles.push_back(triangle);
    }
    std::cout << "OBJ triangle count: " << mesh.triangles.size() << std::endl;
    return mesh;
}

Image loadHdr(const std::string& path) {
    int width = 0;
    int height = 0;
    int channels = 0;
    float* data = stbi_loadf(path.c_str(), &width, &height, &channels, STBI_rgb);
    if (data == nullptr) {
        std::cerr << "Failed to load image " << path << std::endl;
        return Image();
    }
    Image image(width, height);
    const std::size_t count = image.rgb.size();
    for (std::size_t i = 0; i < count; ++i) {
        image.rgb[i] = data[i];
    }
    stbi_image_free(data);
    return image;
}

Image loadTexture(const std::string& path) {
    int width = 0;
    int height = 0;
    int channels = 0;
    unsigned char* data = stbi_load(path.c_str(), &width, &height, &channels, STBI_rgb);
    if (data == nullptr) {
        std::cerr << "Failed to load image " << path << std::endl;
        return Image();
    }
    Image image(width, height);
    const std::size_t pixels = image.pixelCount();
    for (std::size_t i = 0; i < pixels; ++i) {
        image.rgb[3 * i + 0] = static_cast<float>(data[3 * i + 0]) / 255.0f;
        image.rgb[3 * i + 1] = static_cast<float>(data[3 * i + 1]) / 255.0f;
        image.rgb[3 * i + 2] = static_cast<float>(data[3 * i + 2]) / 255.0f;
    }
    stbi_image_free(data);
    return image;
}
