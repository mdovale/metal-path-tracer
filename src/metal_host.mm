#include "metal_host.hpp"

#include <Metal/Metal.h>
#include <Foundation/Foundation.h>

#include <cstdint>
#include <cstring>
#include <iostream>
#include <vector>

namespace {

struct GPUUniforms {
    std::uint32_t width;
    std::uint32_t height;
    std::uint32_t samples;
    std::uint32_t bounces;
    float camPos[4];
    float camTarget[4];
    float camUp[4];
    float fov;
    std::uint32_t heatmap;
    std::uint32_t seed;
    std::uint32_t pad0;
};

struct GPUTri {
    float v0[4];
    float v1[4];
    float v2[4];
    float n0[4];
    float n1[4];
    float n2[4];
    float uv0[4];
    float uv1[4];
    float uv2[4];
};

struct GPUNode {
    float bmin[4];
    float bmax[4];
    std::uint32_t leftFirst;
    std::uint32_t count;
    std::uint32_t pad0;
    std::uint32_t pad1;
};

struct GPUInstance {
    float inv[4][4];
    float normal[4][4];
    std::uint32_t triOffset;
    std::uint32_t nodeOffset;
    std::uint32_t material;
    std::uint32_t pad0;
};

struct GPUMaterial {
    float albedo[4];
    float emissive[4];
    float f0[4];
    float metalness;
    float roughness;
    std::int32_t albedoTex;
    std::int32_t emissiveTex;
};

struct GPUTexture {
    std::int32_t width;
    std::int32_t height;
    std::int32_t offset;
    std::int32_t pad0;
};

static_assert(sizeof(GPUUniforms) == 80, "Uniforms layout drifted from the shader");
static_assert(sizeof(GPUNode) == 48, "Node layout drifted from the shader");
static_assert(sizeof(GPUTri) == 144, "Triangle layout drifted from the shader");
static_assert(sizeof(GPUInstance) == 144, "Instance layout drifted from the shader");
static_assert(sizeof(GPUMaterial) == 64, "Material layout drifted from the shader");
static_assert(sizeof(GPUTexture) == 16, "Texture layout drifted from the shader");

void storeVec4(float dst[4], const glm::vec3& value) {
    dst[0] = value.x;
    dst[1] = value.y;
    dst[2] = value.z;
    dst[3] = 0.0f;
}

void storeMat(float dst[4][4], const glm::mat4& matrix) {
    for (int column = 0; column < 4; ++column) {
        dst[column][0] = matrix[column].x;
        dst[column][1] = matrix[column].y;
        dst[column][2] = matrix[column].z;
        dst[column][3] = matrix[column].w;
    }
}

GPUNode packNode(const BvhNode& node) {
    GPUNode packed{};
    storeVec4(packed.bmin, node.box.min);
    storeVec4(packed.bmax, node.box.max);
    packed.leftFirst = node.leftFirst;
    packed.count = node.count;
    return packed;
}

id<MTLBuffer> newBuffer(id<MTLDevice> device, const void* data, std::size_t bytes) {
    const std::size_t length = bytes == 0 ? 16 : bytes;
    id<MTLBuffer> buffer = [device newBufferWithLength:length options:MTLResourceStorageModeShared];
    if (bytes > 0 && data != nullptr) {
        std::memcpy(buffer.contents, data, bytes);
    }
    return buffer;
}

}  // namespace

bool renderMetal(const Scene& scene, Image& image, int samples, int bounces, bool heatmap) {
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        if (device == nil) {
            std::cerr << "No Metal device\n";
            return false;
        }
        id<MTLCommandQueue> queue = [device newCommandQueue];
        NSError* error = nil;
        NSURL* url = [NSURL fileURLWithPath:@"trace.metallib"];
        id<MTLLibrary> library = [device newLibraryWithURL:url error:&error];
        if (library == nil) {
            std::cerr << "Metal library: " << (error != nil ? error.localizedDescription.UTF8String : "missing") << "\n";
            return false;
        }
        id<MTLFunction> function = [library newFunctionWithName:@"renderPixels"];
        if (function == nil) {
            std::cerr << "Missing renderPixels kernel\n";
            return false;
        }
        id<MTLComputePipelineState> pipeline = [device newComputePipelineStateWithFunction:function error:&error];
        if (pipeline == nil) {
            std::cerr << "Metal pipeline: " << error.localizedDescription.UTF8String << "\n";
            return false;
        }

        if (scene.geometries.empty() || scene.tlas.empty()) {
            std::cerr << "Scene has no acceleration structure\n";
            return false;
        }

        std::vector<GPUTri> tris;
        std::vector<GPUNode> blas;
        std::vector<std::uint32_t> triOffset(scene.geometries.size());
        std::vector<std::uint32_t> nodeOffset(scene.geometries.size());
        for (std::size_t geometryIndex = 0; geometryIndex < scene.geometries.size(); ++geometryIndex) {
            const Geometry& geometry = scene.geometries[geometryIndex];
            triOffset[geometryIndex] = static_cast<std::uint32_t>(tris.size());
            nodeOffset[geometryIndex] = static_cast<std::uint32_t>(blas.size());
            for (std::size_t i = 0; i < geometry.triangles.size(); ++i) {
                const Triangle& triangle = geometry.triangles[i];
                GPUTri packed{};
                storeVec4(packed.v0, triangle.v0);
                storeVec4(packed.v1, triangle.v1);
                storeVec4(packed.v2, triangle.v2);
                glm::vec3 normal = faceNormal(triangle);
                glm::vec2 uv0(0.0f);
                glm::vec2 uv1(0.0f);
                glm::vec2 uv2(0.0f);
                if (geometry.normals.size() >= (i + 1) * 3) {
                    normal = geometry.normals[i * 3];
                    storeVec4(packed.n0, geometry.normals[i * 3]);
                    storeVec4(packed.n1, geometry.normals[i * 3 + 1]);
                    storeVec4(packed.n2, geometry.normals[i * 3 + 2]);
                } else {
                    storeVec4(packed.n0, normal);
                    storeVec4(packed.n1, normal);
                    storeVec4(packed.n2, normal);
                }
                if (geometry.texcoords.size() >= (i + 1) * 3) {
                    uv0 = geometry.texcoords[i * 3];
                    uv1 = geometry.texcoords[i * 3 + 1];
                    uv2 = geometry.texcoords[i * 3 + 2];
                }
                storeVec4(packed.uv0, glm::vec3(uv0, 0.0f));
                storeVec4(packed.uv1, glm::vec3(uv1, 0.0f));
                storeVec4(packed.uv2, glm::vec3(uv2, 0.0f));
                tris.push_back(packed);
            }
            for (const BvhNode& node : geometry.bvh) {
                blas.push_back(packNode(node));
            }
        }

        std::vector<GPUNode> tlas;
        tlas.reserve(scene.tlas.size());
        for (const BvhNode& node : scene.tlas) {
            tlas.push_back(packNode(node));
        }

        std::vector<GPUInstance> instances(scene.instances.size());
        for (std::size_t i = 0; i < scene.instances.size(); ++i) {
            const Instance& instance = scene.instances[i];
            GPUInstance packed{};
            storeMat(packed.inv, instance.invModel);
            storeMat(packed.normal, instance.normalMatrix);
            packed.triOffset = triOffset[static_cast<std::size_t>(instance.geometry)];
            packed.nodeOffset = nodeOffset[static_cast<std::size_t>(instance.geometry)];
            packed.material = static_cast<std::uint32_t>(instance.material);
            instances[i] = packed;
        }

        std::vector<float> texels;
        std::vector<GPUTexture> textures;
        auto appendImage = [&](const Image& source) {
            GPUTexture info{};
            info.width = source.width;
            info.height = source.height;
            info.offset = static_cast<std::int32_t>(texels.size());
            texels.insert(texels.end(), source.rgb.begin(), source.rgb.end());
            textures.push_back(info);
            return static_cast<int>(textures.size()) - 1;
        };
        appendImage(scene.environment);
        std::vector<int> albedoIndex(scene.materials.size(), -1);
        std::vector<int> emissiveIndex(scene.materials.size(), -1);
        for (std::size_t i = 0; i < scene.materials.size(); ++i) {
            if (scene.materials[i].albedoTexture.width > 0) {
                albedoIndex[i] = appendImage(scene.materials[i].albedoTexture);
            }
            if (scene.materials[i].emissiveTexture.width > 0) {
                emissiveIndex[i] = appendImage(scene.materials[i].emissiveTexture);
            }
        }

        std::vector<GPUMaterial> materials(scene.materials.size());
        for (std::size_t i = 0; i < scene.materials.size(); ++i) {
            const Material& material = scene.materials[i];
            GPUMaterial packed{};
            storeVec4(packed.albedo, material.albedo);
            storeVec4(packed.emissive, material.emissive);
            storeVec4(packed.f0, material.f0);
            packed.metalness = material.metalness;
            packed.roughness = material.roughness;
            packed.albedoTex = albedoIndex[i];
            packed.emissiveTex = emissiveIndex[i];
            materials[i] = packed;
        }

        GPUUniforms uniforms{};
        uniforms.width = static_cast<std::uint32_t>(image.width);
        uniforms.height = static_cast<std::uint32_t>(image.height);
        uniforms.samples = static_cast<std::uint32_t>(samples < 1 ? 1 : samples);
        uniforms.bounces = static_cast<std::uint32_t>(bounces < 1 ? 1 : bounces);
        storeVec4(uniforms.camPos, scene.camera.position);
        storeVec4(uniforms.camTarget, scene.camera.target);
        storeVec4(uniforms.camUp, scene.camera.up);
        uniforms.fov = scene.camera.fieldOfViewDegrees;
        uniforms.heatmap = heatmap ? 1u : 0u;
        uniforms.seed = 1031u;

        id<MTLBuffer> uniformBuffer = newBuffer(device, &uniforms, sizeof(uniforms));
        id<MTLBuffer> imageBuffer = newBuffer(device, nullptr, image.rgb.size() * sizeof(float));
        id<MTLBuffer> triBuffer = newBuffer(device, tris.data(), tris.size() * sizeof(GPUTri));
        id<MTLBuffer> blasBuffer = newBuffer(device, blas.data(), blas.size() * sizeof(GPUNode));
        id<MTLBuffer> tlasBuffer = newBuffer(device, tlas.data(), tlas.size() * sizeof(GPUNode));
        id<MTLBuffer> instanceBuffer = newBuffer(device, instances.data(), instances.size() * sizeof(GPUInstance));
        id<MTLBuffer> materialBuffer = newBuffer(device, materials.data(), materials.size() * sizeof(GPUMaterial));
        id<MTLBuffer> textureBuffer = newBuffer(device, textures.data(), textures.size() * sizeof(GPUTexture));
        id<MTLBuffer> texelBuffer = newBuffer(device, texels.data(), texels.size() * sizeof(float));

        id<MTLCommandBuffer> commandBuffer = [queue commandBuffer];
        id<MTLComputeCommandEncoder> encoder = [commandBuffer computeCommandEncoder];
        [encoder setComputePipelineState:pipeline];
        [encoder setBuffer:uniformBuffer offset:0 atIndex:0];
        [encoder setBuffer:imageBuffer offset:0 atIndex:1];
        [encoder setBuffer:triBuffer offset:0 atIndex:2];
        [encoder setBuffer:blasBuffer offset:0 atIndex:3];
        [encoder setBuffer:tlasBuffer offset:0 atIndex:4];
        [encoder setBuffer:instanceBuffer offset:0 atIndex:5];
        [encoder setBuffer:materialBuffer offset:0 atIndex:6];
        [encoder setBuffer:textureBuffer offset:0 atIndex:7];
        [encoder setBuffer:texelBuffer offset:0 atIndex:8];
        const NSUInteger width = static_cast<NSUInteger>(image.width);
        const NSUInteger height = static_cast<NSUInteger>(image.height);
        const NSUInteger group = 8;
        MTLSize threads = MTLSizeMake(group, group, 1);
        MTLSize groups = MTLSizeMake((width + group - 1) / group, (height + group - 1) / group, 1);
        [encoder dispatchThreadgroups:groups threadsPerThreadgroup:threads];
        [encoder endEncoding];
        [commandBuffer commit];
        [commandBuffer waitUntilCompleted];
        if (commandBuffer.status != MTLCommandBufferStatusCompleted) {
            std::cerr << "Metal command buffer failed\n";
            return false;
        }
        std::memcpy(image.rgb.data(), imageBuffer.contents, image.rgb.size() * sizeof(float));
        return true;
    }
}
