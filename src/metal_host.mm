#include "metal_host.hpp"

#include "gpu_types.hpp"
#include "triangle.hpp"

#include <Metal/Metal.h>
#include <Foundation/Foundation.h>

#include <glm/gtc/matrix_inverse.hpp>

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <iostream>
#include <string>
#include <vector>

namespace {

struct PackedScene {
    std::vector<GPUIntersectTri> intersect;
    std::vector<GPUShadeTri> shade;
    std::vector<GPUNode> blas;
    std::vector<GPUNode> tlas;
    std::vector<GPUInstance> instances;
    std::vector<GPUMaterial> materials;
    std::vector<GPUTexture> textures;
    std::vector<float> texels;
    std::vector<std::uint32_t> geometryOfInstance;
    std::vector<glm::mat4> modelOfInstance;
};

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
    packed.bmin[0] = node.box.min.x;
    packed.bmin[1] = node.box.min.y;
    packed.bmin[2] = node.box.min.z;
    packed.leftFirst = node.leftFirst;
    packed.bmax[0] = node.box.max.x;
    packed.bmax[1] = node.box.max.y;
    packed.bmax[2] = node.box.max.z;
    packed.count = node.count;
    return packed;
}

PackedScene packScene(const Scene& scene) {
    PackedScene packed;
    std::vector<std::uint32_t> triOffset(scene.geometries.size());
    std::vector<std::uint32_t> nodeOffset(scene.geometries.size());
    for (std::size_t geometryIndex = 0; geometryIndex < scene.geometries.size(); ++geometryIndex) {
        const Geometry& geometry = scene.geometries[geometryIndex];
        triOffset[geometryIndex] = static_cast<std::uint32_t>(packed.intersect.size());
        nodeOffset[geometryIndex] = static_cast<std::uint32_t>(packed.blas.size());
        for (std::size_t i = 0; i < geometry.triangles.size(); ++i) {
            const Triangle& triangle = geometry.triangles[i];
            GPUIntersectTri positions{};
            storeVec4(positions.v0, triangle.v0);
            storeVec4(positions.v1, triangle.v1);
            storeVec4(positions.v2, triangle.v2);
            packed.intersect.push_back(positions);

            GPUShadeTri attributes{};
            glm::vec3 normal = faceNormal(triangle);
            glm::vec2 uv0(0.0f);
            glm::vec2 uv1(0.0f);
            glm::vec2 uv2(0.0f);
            if (geometry.normals.size() >= (i + 1) * 3) {
                storeVec4(attributes.n0, geometry.normals[i * 3]);
                storeVec4(attributes.n1, geometry.normals[i * 3 + 1]);
                storeVec4(attributes.n2, geometry.normals[i * 3 + 2]);
            } else {
                storeVec4(attributes.n0, normal);
                storeVec4(attributes.n1, normal);
                storeVec4(attributes.n2, normal);
            }
            if (geometry.texcoords.size() >= (i + 1) * 3) {
                uv0 = geometry.texcoords[i * 3];
                uv1 = geometry.texcoords[i * 3 + 1];
                uv2 = geometry.texcoords[i * 3 + 2];
            }
            storeVec4(attributes.uv0, glm::vec3(uv0, 0.0f));
            storeVec4(attributes.uv1, glm::vec3(uv1, 0.0f));
            storeVec4(attributes.uv2, glm::vec3(uv2, 0.0f));
            packed.shade.push_back(attributes);
        }
        for (const BvhNode& node : geometry.bvh) {
            packed.blas.push_back(packNode(node));
        }
    }
    for (const BvhNode& node : scene.tlas) {
        packed.tlas.push_back(packNode(node));
    }
    packed.instances.resize(scene.instances.size());
    packed.geometryOfInstance.resize(scene.instances.size());
    packed.modelOfInstance.resize(scene.instances.size());
    for (std::size_t i = 0; i < scene.instances.size(); ++i) {
        const Instance& instance = scene.instances[i];
        GPUInstance gpu{};
        storeMat(gpu.inv, instance.invModel);
        storeMat(gpu.normal, instance.normalMatrix);
        gpu.triOffset = triOffset[static_cast<std::size_t>(instance.geometry)];
        gpu.nodeOffset = nodeOffset[static_cast<std::size_t>(instance.geometry)];
        gpu.material = static_cast<std::uint32_t>(instance.material);
        packed.instances[i] = gpu;
        packed.geometryOfInstance[i] = static_cast<std::uint32_t>(instance.geometry);
        packed.modelOfInstance[i] = glm::inverse(instance.invModel);
    }

    auto appendImage = [&](const Image& source) {
        GPUTexture info{};
        info.width = source.width;
        info.height = source.height;
        info.offset = static_cast<std::int32_t>(packed.texels.size());
        packed.texels.insert(packed.texels.end(), source.rgb.begin(), source.rgb.end());
        packed.textures.push_back(info);
        return static_cast<int>(packed.textures.size()) - 1;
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
    packed.materials.resize(scene.materials.size());
    for (std::size_t i = 0; i < scene.materials.size(); ++i) {
        const Material& material = scene.materials[i];
        GPUMaterial gpu{};
        storeVec4(gpu.albedo, material.albedo);
        storeVec4(gpu.emissive, material.emissive);
        storeVec4(gpu.f0, material.f0);
        gpu.metalness = material.metalness;
        gpu.roughness = material.roughness;
        gpu.albedoTex = albedoIndex[i];
        gpu.emissiveTex = emissiveIndex[i];
        packed.materials[i] = gpu;
    }
    return packed;
}

id<MTLBuffer> newBuffer(id<MTLDevice> device, const void* data, std::size_t bytes, std::uint64_t& live) {
    const std::size_t length = bytes == 0 ? 16 : bytes;
    id<MTLBuffer> buffer = [device newBufferWithLength:length options:MTLResourceStorageModeShared];
    if (buffer == nil) {
        return nil;
    }
    if (bytes > 0 && data != nullptr) {
        std::memcpy(buffer.contents, data, bytes);
    }
    live += buffer.length;
    return buffer;
}

GPUCamera makeCamera(const Scene& scene, const TraceRequest& request, int width, int height) {
    GPUCamera camera{};
    storeVec4(camera.camPos, scene.camera.position);
    storeVec4(camera.camTarget, scene.camera.target);
    storeVec4(camera.camUp, scene.camera.up);
    camera.fov = scene.camera.fieldOfViewDegrees;
    camera.width = static_cast<std::uint32_t>(width);
    camera.height = static_cast<std::uint32_t>(height);
    camera.sampleCount = static_cast<std::uint32_t>(request.samples < 1 ? 1 : request.samples);
    camera.bounces = static_cast<std::uint32_t>(request.bounces < 1 ? 1 : request.bounces);
    camera.heatmap = request.heatmap ? 1u : 0u;
    const bool lens = request.lens != nullptr && request.lens->enabled && !request.heatmap;
    camera.lensOn = lens ? 1u : 0u;
    if (request.lens != nullptr) {
        camera.lensF = request.lens->focalLengthMm;
        camera.lensD = request.lens->diameterMm;
        camera.lensS = request.lens->focusMm;
        camera.lensH = request.lens->sensorHeightMm;
        camera.lensK = request.lens->mmPerSceneUnit;
        camera.seidelA = request.lens->sphericalMm;
        camera.seidelB = request.lens->comaMm;
        camera.seidelC = request.lens->astigmatismMm;
        camera.seidelE = request.lens->fieldCurvatureMm;
        camera.seidelK = request.lens->distortionMm;
        camera.sensorV = request.lens->sensorDistanceMm;
    }
    return camera;
}

id<MTLComputePipelineState> makePipeline(id<MTLDevice> device, id<MTLLibrary> library, NSString* name, NSError** error) {
    id<MTLFunction> function = [library newFunctionWithName:name];
    if (function == nil) {
        std::cerr << "Missing " << name.UTF8String << " kernel\n";
        return nil;
    }
    return [device newComputePipelineStateWithFunction:function error:error];
}

void dispatchGrid(id<MTLComputeCommandEncoder> encoder, id<MTLComputePipelineState> pipeline, std::uint32_t n, std::uint32_t group) {
    [encoder setComputePipelineState:pipeline];
    const std::uint32_t groups = n == 0 ? 1u : (n + group - 1u) / group;
    [encoder dispatchThreadgroups:MTLSizeMake(groups, 1, 1) threadsPerThreadgroup:MTLSizeMake(group, 1, 1)];
}

struct HardwareScene {
    id<MTLAccelerationStructure> instances = nil;
    NSArray<id<MTLAccelerationStructure>>* bottoms = nil;
    NSArray<id<MTLBuffer>>* vertices = nil;
};

bool buildHardware(id<MTLDevice> device, id<MTLCommandQueue> queue, const Scene& scene, const PackedScene& packed, HardwareScene& hardware, std::uint64_t& live) {
    NSMutableArray<id<MTLAccelerationStructure>>* bottoms = [NSMutableArray array];
    NSMutableArray<id<MTLBuffer>>* vertices = [NSMutableArray array];
    NSMutableArray<id<MTLBuffer>>* scratch = [NSMutableArray array];
    id<MTLCommandBuffer> command = [queue commandBuffer];
    id<MTLAccelerationStructureCommandEncoder> encoder = [command accelerationStructureCommandEncoder];
    if (encoder == nil) {
        std::cerr << "Metal acceleration structure encoder is unavailable\n";
        return false;
    }
    std::uint32_t base = 0;
    for (const Geometry& geometry : scene.geometries) {
        const std::uint32_t count = static_cast<std::uint32_t>(geometry.triangles.size());
        id<MTLBuffer> vertexBuffer = [device newBufferWithLength:std::max<std::size_t>(count * 3u * sizeof(float) * 3u, 16) options:MTLResourceStorageModeShared];
        if (vertexBuffer == nil) {
            std::cerr << "Metal vertex buffer allocation failed\n";
            return false;
        }
        live += vertexBuffer.length;
        auto* coords = static_cast<float*>(vertexBuffer.contents);
        for (std::uint32_t triangle = 0; triangle < count; ++triangle) {
            const GPUIntersectTri& source = packed.intersect[base + triangle];
            for (int vertex = 0; vertex < 3; ++vertex) {
                const float* value = vertex == 0 ? source.v0 : vertex == 1 ? source.v1 : source.v2;
                coords[(triangle * 3 + vertex) * 3 + 0] = value[0];
                coords[(triangle * 3 + vertex) * 3 + 1] = value[1];
                coords[(triangle * 3 + vertex) * 3 + 2] = value[2];
            }
        }
        base += count;
        MTLAccelerationStructureTriangleGeometryDescriptor* geometryDesc = [MTLAccelerationStructureTriangleGeometryDescriptor descriptor];
        geometryDesc.vertexBuffer = vertexBuffer;
        geometryDesc.vertexFormat = MTLAttributeFormatFloat3;
        geometryDesc.vertexStride = sizeof(float) * 3;
        geometryDesc.triangleCount = count;
        geometryDesc.opaque = YES;
        geometryDesc.allowDuplicateIntersectionFunctionInvocation = NO;
        MTLPrimitiveAccelerationStructureDescriptor* primitive = [MTLPrimitiveAccelerationStructureDescriptor descriptor];
        primitive.geometryDescriptors = @[geometryDesc];
        MTLAccelerationStructureSizes sizes = [device accelerationStructureSizesWithDescriptor:primitive];
        id<MTLAccelerationStructure> structure = [device newAccelerationStructureWithSize:sizes.accelerationStructureSize];
        id<MTLBuffer> scratchBuffer = [device newBufferWithLength:std::max<NSUInteger>(sizes.buildScratchBufferSize, 16) options:MTLResourceStorageModePrivate];
        if (structure == nil || scratchBuffer == nil) {
            std::cerr << "Metal acceleration structure allocation failed\n";
            return false;
        }
        live += sizes.accelerationStructureSize + scratchBuffer.length;
        [encoder buildAccelerationStructure:structure descriptor:primitive scratchBuffer:scratchBuffer scratchBufferOffset:0];
        [bottoms addObject:structure];
        [vertices addObject:vertexBuffer];
        [scratch addObject:scratchBuffer];
    }

    std::vector<MTLAccelerationStructureInstanceDescriptor> descriptors(packed.instances.size());
    for (std::size_t i = 0; i < packed.instances.size(); ++i) {
        MTLAccelerationStructureInstanceDescriptor descriptor{};
        const glm::mat4& model = packed.modelOfInstance[i];
        for (int column = 0; column < 4; ++column) {
            descriptor.transformationMatrix.columns[column] = MTLPackedFloat3Make(model[column].x, model[column].y, model[column].z);
        }
        descriptor.options = MTLAccelerationStructureInstanceOptionDisableTriangleCulling | MTLAccelerationStructureInstanceOptionOpaque;
        descriptor.mask = 0xffffffffu;
        descriptor.intersectionFunctionTableOffset = 0;
        descriptor.accelerationStructureIndex = packed.geometryOfInstance[i];
        descriptors[i] = descriptor;
    }
    id<MTLBuffer> descriptorBuffer = newBuffer(device, descriptors.data(), descriptors.size() * sizeof(MTLAccelerationStructureInstanceDescriptor), live);
    MTLInstanceAccelerationStructureDescriptor* instanceDesc = [MTLInstanceAccelerationStructureDescriptor descriptor];
    instanceDesc.instancedAccelerationStructures = bottoms;
    instanceDesc.instanceCount = descriptors.size();
    instanceDesc.instanceDescriptorBuffer = descriptorBuffer;
    instanceDesc.instanceDescriptorStride = sizeof(MTLAccelerationStructureInstanceDescriptor);
    instanceDesc.instanceDescriptorType = MTLAccelerationStructureInstanceDescriptorTypeDefault;
    MTLAccelerationStructureSizes sizes = [device accelerationStructureSizesWithDescriptor:instanceDesc];
    id<MTLAccelerationStructure> structure = [device newAccelerationStructureWithSize:sizes.accelerationStructureSize];
    id<MTLBuffer> scratchBuffer = [device newBufferWithLength:std::max<NSUInteger>(sizes.buildScratchBufferSize, 16) options:MTLResourceStorageModePrivate];
    if (descriptorBuffer == nil || structure == nil || scratchBuffer == nil) {
        std::cerr << "Metal instance acceleration structure allocation failed\n";
        return false;
    }
    live += sizes.accelerationStructureSize + scratchBuffer.length;
    [encoder buildAccelerationStructure:structure descriptor:instanceDesc scratchBuffer:scratchBuffer scratchBufferOffset:0];
    [encoder endEncoding];
    [command commit];
    [command waitUntilCompleted];
    if (command.status != MTLCommandBufferStatusCompleted) {
        std::cerr << "Metal acceleration structure build failed\n";
        return false;
    }
    hardware.instances = structure;
    hardware.bottoms = bottoms;
    hardware.vertices = vertices;
    return true;
}

void bindHardware(id<MTLComputeCommandEncoder> encoder, const HardwareScene& hardware) {
    for (id<MTLAccelerationStructure> bottom in hardware.bottoms) {
        [encoder useResource:bottom usage:MTLResourceUsageRead];
    }
    for (id<MTLBuffer> vertex in hardware.vertices) {
        [encoder useResource:vertex usage:MTLResourceUsageRead];
    }
}

struct ScanBuffers {
    id<MTLBuffer> flags = nil;
    id<MTLBuffer> exclusive = nil;
    id<MTLBuffer> sums0 = nil;
    id<MTLBuffer> excl1 = nil;
    id<MTLBuffer> sums1 = nil;
    id<MTLBuffer> excl2 = nil;
    id<MTLBuffer> sums2 = nil;
    id<MTLBuffer> keys = nil;
    id<MTLBuffer> ranks = nil;
    id<MTLBuffer> blockHist = nil;
    id<MTLBuffer> column = nil;
    id<MTLBuffer> prefix = nil;
    id<MTLBuffer> totals = nil;
    id<MTLBuffer> totalExclusive = nil;
    std::uint32_t blocks0 = 0;
};

void encodeScan(id<MTLComputeCommandEncoder> encoder,
                id<MTLComputePipelineState> scanPipe,
                id<MTLComputePipelineState> addPipe,
                const ScanBuffers& scan,
                id<MTLBuffer> values,
                id<MTLBuffer> exclusive,
                std::uint32_t n,
                int& dispatches) {
    struct Level {
        id<MTLBuffer> values;
        id<MTLBuffer> exclusive;
        id<MTLBuffer> sums;
        std::uint32_t n;
        std::uint32_t blocks;
    };
    Level levels[3];
    int count = 0;
    id<MTLBuffer> valueBuffers[3] = {values, scan.sums0, scan.sums1};
    id<MTLBuffer> exclusiveBuffers[3] = {exclusive, scan.excl1, scan.excl2};
    id<MTLBuffer> sumBuffers[3] = {scan.sums0, scan.sums1, scan.sums2};
    std::uint32_t length = n;
    while (count < 3) {
        Level level;
        level.values = valueBuffers[count];
        level.exclusive = exclusiveBuffers[count];
        level.sums = sumBuffers[count];
        level.n = length;
        level.blocks = (length + 255u) / 256u;
        levels[count++] = level;
        if (level.blocks <= 1u) {
            break;
        }
        length = level.blocks;
    }
    for (int level = 0; level < count; ++level) {
        GPUStage stage{};
        stage.pixelCount = levels[level].n;
        [encoder setComputePipelineState:scanPipe];
        [encoder setBuffer:levels[level].values offset:0 atIndex:0];
        [encoder setBuffer:levels[level].exclusive offset:0 atIndex:1];
        [encoder setBuffer:levels[level].sums offset:0 atIndex:2];
        [encoder setBytes:&stage length:sizeof(stage) atIndex:3];
        const std::uint32_t groups = std::max(levels[level].blocks, 1u);
        [encoder dispatchThreadgroups:MTLSizeMake(groups, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        ++dispatches;
    }
    for (int level = count - 2; level >= 0; --level) {
        GPUStage stage{};
        stage.pixelCount = levels[level].n;
        [encoder setComputePipelineState:addPipe];
        [encoder setBuffer:levels[level].exclusive offset:0 atIndex:0];
        [encoder setBuffer:levels[level + 1].exclusive offset:0 atIndex:1];
        [encoder setBytes:&stage length:sizeof(stage) atIndex:2];
        dispatchGrid(encoder, addPipe, levels[level].n, 64);
        ++dispatches;
    }
}

}  // namespace

TraceSchedule productionSchedule() { return TraceSchedule::Compact; }

bool metalHardwareNote(std::string& note, std::string& error) {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    if (device == nil) {
        error = "No Metal device";
        return false;
    }
    int family = 0;
    for (int index = 1; index <= 11; ++index) {
        if ([device supportsFamily:static_cast<MTLGPUFamily>(MTLGPUFamilyApple1 + index - 1)]) {
            family = index;
        }
    }
    const bool supported = device.supportsRaytracing;
    note = std::string(device.name.UTF8String) + ", GPU family Apple" + std::to_string(family) +
           ", supportsRaytracing " + (supported ? "yes" : "no");
    if (!supported) {
        error = "Hardware ray tracing is unavailable on this Metal device";
        return false;
    }
    if (family < 9) {
        note += ". This GPU family does not establish dedicated ray-tracing hardware";
    } else {
        note += ". Apple GPU families 9 and later provide dedicated ray-tracing hardware";
    }
    return true;
}

bool renderMetal(const Scene& scene, Image& image, int samples, int bounces, bool heatmap) {
    TraceRequest request;
    request.samples = samples;
    request.bounces = bounces;
    request.heatmap = heatmap;
    request.schedule = productionSchedule();
    return renderMetal(scene, image, request, nullptr, nullptr, nullptr);
}

bool renderMetal(const Scene& scene,
                 Image& image,
                 const TraceRequest& request,
                 PackedBytes* bytes,
                 std::vector<BounceProfile>* profile,
                 std::uint32_t* completions) {
    @autoreleasepool {
        if (image.width <= 0 || image.height <= 0) {
            std::cerr << "Image size must be positive\n";
            return false;
        }
        const std::uint64_t pixelCount64 = static_cast<std::uint64_t>(image.width) * static_cast<std::uint64_t>(image.height);
        if (pixelCount64 == 0 || pixelCount64 > 16000000ull || image.rgb.size() != pixelCount64 * 3ull) {
            std::cerr << "Image allocation exceeds the ray-state budget\n";
            return false;
        }
        if (request.schedule == TraceSchedule::Fused && request.backend == TraceBackend::Hardware) {
            std::cerr << "The fused benchmark stays on the software walker\n";
            return false;
        }
        if (scene.geometries.empty() || scene.tlas.empty()) {
            std::cerr << "Scene has no acceleration structure\n";
            return false;
        }

        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        if (device == nil) {
            std::cerr << "No Metal device\n";
            return false;
        }
        NSError* error = nil;
        NSURL* url = [NSURL fileURLWithPath:@"trace.metallib"];
        id<MTLLibrary> library = [device newLibraryWithURL:url error:&error];
        if (library == nil) {
            std::cerr << "Metal library: " << (error != nil ? error.localizedDescription.UTF8String : "missing") << "\n";
            return false;
        }
        id<MTLCommandQueue> queue = [device newCommandQueue];
        const PackedScene packed = packScene(scene);
        const std::uint32_t pixels = static_cast<std::uint32_t>(pixelCount64);
        const int samples = request.samples < 1 ? 1 : request.samples;
        const int bounces = request.bounces < 1 ? 1 : request.bounces;
        std::uint64_t live = 0;
        int dispatches = 0;

        auto pipeline = [&](NSString* name) {
            id<MTLComputePipelineState> state = makePipeline(device, library, name, &error);
            if (state == nil) {
                std::cerr << "Metal pipeline: " << (error != nil ? error.localizedDescription.UTF8String : "failed") << "\n";
            }
            return state;
        };

        HardwareScene hardware;
        if (request.backend == TraceBackend::Hardware) {
            if (!device.supportsRaytracing) {
                std::cerr << "Hardware ray tracing is unavailable on this Metal device\n";
                return false;
            }
            if (!buildHardware(device, queue, scene, packed, hardware, live)) {
                return false;
            }
        }

        id<MTLBuffer> intersectBuffer = newBuffer(device, packed.intersect.data(), packed.intersect.size() * sizeof(GPUIntersectTri), live);
        id<MTLBuffer> shadeBuffer = newBuffer(device, packed.shade.data(), packed.shade.size() * sizeof(GPUShadeTri), live);
        id<MTLBuffer> blasBuffer = newBuffer(device, packed.blas.data(), packed.blas.size() * sizeof(GPUNode), live);
        id<MTLBuffer> tlasBuffer = newBuffer(device, packed.tlas.data(), packed.tlas.size() * sizeof(GPUNode), live);
        id<MTLBuffer> instanceBuffer = newBuffer(device, packed.instances.data(), packed.instances.size() * sizeof(GPUInstance), live);
        id<MTLBuffer> materialBuffer = newBuffer(device, packed.materials.data(), packed.materials.size() * sizeof(GPUMaterial), live);
        id<MTLBuffer> textureBuffer = newBuffer(device, packed.textures.data(), packed.textures.size() * sizeof(GPUTexture), live);
        id<MTLBuffer> texelBuffer = newBuffer(device, packed.texels.data(), packed.texels.size() * sizeof(float), live);
        id<MTLBuffer> imageBuffer = newBuffer(device, nullptr, image.rgb.size() * sizeof(float), live);
        id<MTLBuffer> overflowBuffer = newBuffer(device, nullptr, sizeof(std::uint32_t), live);
        if (intersectBuffer == nil || shadeBuffer == nil || blasBuffer == nil || tlasBuffer == nil || instanceBuffer == nil ||
            materialBuffer == nil || textureBuffer == nil || texelBuffer == nil || imageBuffer == nil || overflowBuffer == nil) {
            std::cerr << "Metal buffer allocation failed\n";
            return false;
        }
        std::memset(overflowBuffer.contents, 0, sizeof(std::uint32_t));

        const bool split = request.schedule != TraceSchedule::Fused;
        const bool queued = request.schedule == TraceSchedule::Compact || request.schedule == TraceSchedule::Bucket;
        const std::uint32_t blocks0 = (pixels + 255u) / 256u;
        const std::uint32_t blocks1 = std::max(1u, (blocks0 + 255u) / 256u);
        id<MTLBuffer> pathBuffer = nil;
        id<MTLBuffer> rayBuffer = nil;
        id<MTLBuffer> hitBuffer = nil;
        id<MTLBuffer> idBuffer = nil;
        id<MTLBuffer> countBuffer = nil;
        id<MTLBuffer> testBuffer = nil;
        id<MTLBuffer> completionBuffer = nil;
        ScanBuffers scan;
        if (split) {
            pathBuffer = newBuffer(device, nullptr, pixels * sizeof(GPUPath), live);
            rayBuffer = newBuffer(device, nullptr, pixels * sizeof(GPURayRec), live);
            hitBuffer = newBuffer(device, nullptr, pixels * sizeof(GPUHitRec), live);
            idBuffer = newBuffer(device, nullptr, pixels * sizeof(std::uint32_t), live);
            countBuffer = newBuffer(device, nullptr, sizeof(std::uint32_t), live);
            testBuffer = newBuffer(device, nullptr, (request.heatmap || profile != nullptr ? pixels : 1) * sizeof(std::uint32_t), live);
            completionBuffer = newBuffer(device, nullptr, sizeof(std::uint32_t), live);
            if (pathBuffer == nil || rayBuffer == nil || hitBuffer == nil || idBuffer == nil || countBuffer == nil || testBuffer == nil || completionBuffer == nil) {
                std::cerr << "Metal path allocation failed\n";
                return false;
            }
            std::memset(completionBuffer.contents, 0, sizeof(std::uint32_t));
            std::memset(countBuffer.contents, 0, sizeof(std::uint32_t));
        }
        if (queued) {
            scan.blocks0 = blocks0;
            scan.flags = newBuffer(device, nullptr, pixels * sizeof(std::uint32_t), live);
            scan.exclusive = newBuffer(device, nullptr, pixels * sizeof(std::uint32_t), live);
            scan.sums0 = newBuffer(device, nullptr, std::max(blocks0, 1u) * sizeof(std::uint32_t), live);
            scan.excl1 = newBuffer(device, nullptr, std::max(blocks0, 1u) * sizeof(std::uint32_t), live);
            scan.sums1 = newBuffer(device, nullptr, blocks1 * sizeof(std::uint32_t), live);
            scan.excl2 = newBuffer(device, nullptr, blocks1 * sizeof(std::uint32_t), live);
            scan.sums2 = newBuffer(device, nullptr, sizeof(std::uint32_t), live);
            if (request.schedule == TraceSchedule::Bucket) {
                scan.keys = newBuffer(device, nullptr, pixels * sizeof(std::uint32_t), live);
                scan.ranks = newBuffer(device, nullptr, pixels * sizeof(std::uint32_t), live);
                scan.blockHist = newBuffer(device, nullptr, blocks0 * 8u * sizeof(std::uint32_t), live);
                scan.column = newBuffer(device, nullptr, std::max(blocks0, 1u) * sizeof(std::uint32_t), live);
                scan.prefix = newBuffer(device, nullptr, blocks0 * 8u * sizeof(std::uint32_t), live);
                scan.totals = newBuffer(device, nullptr, 8u * sizeof(std::uint32_t), live);
                scan.totalExclusive = newBuffer(device, nullptr, 8u * sizeof(std::uint32_t), live);
            }
            if (scan.flags == nil || scan.exclusive == nil || scan.sums0 == nil || scan.excl1 == nil || scan.sums1 == nil || scan.excl2 == nil) {
                std::cerr << "Metal queue allocation failed\n";
                return false;
            }
        }

        id<MTLComputePipelineState> fusedPipe = nil;
        id<MTLComputePipelineState> initPipe = nil;
        id<MTLComputePipelineState> generatePipe = nil;
        id<MTLComputePipelineState> intersectPipe = nil;
        id<MTLComputePipelineState> shadePipe = nil;
        id<MTLComputePipelineState> finishPipe = nil;
        id<MTLComputePipelineState> resolvePipe = nil;
        id<MTLComputePipelineState> countPipe = nil;
        id<MTLComputePipelineState> flagPipe = nil;
        id<MTLComputePipelineState> scanPipe = nil;
        id<MTLComputePipelineState> addPipe = nil;
        id<MTLComputePipelineState> writeCountPipe = nil;
        id<MTLComputePipelineState> scatterPipe = nil;
        id<MTLComputePipelineState> keyPipe = nil;
        id<MTLComputePipelineState> rankPipe = nil;
        id<MTLComputePipelineState> gatherPipe = nil;
        id<MTLComputePipelineState> storePipe = nil;
        id<MTLComputePipelineState> totalPipe = nil;
        id<MTLComputePipelineState> bucketScatterPipe = nil;
        id<MTLComputePipelineState> reversePipe = nil;
        if (!split) {
            fusedPipe = pipeline(@"renderPixels");
        } else {
            initPipe = pipeline(@"initPaths");
            generatePipe = pipeline(@"generateRays");
            intersectPipe = pipeline(request.backend == TraceBackend::Hardware ? @"intersectHardware" : @"intersectSoftware");
            shadePipe = pipeline(@"shadePaths");
            finishPipe = pipeline(@"finishPaths");
            resolvePipe = pipeline(@"resolveImage");
            countPipe = pipeline(@"writeCounts");
            if (queued) {
                flagPipe = pipeline(@"activeFlags");
                scanPipe = pipeline(@"scanBlock");
                addPipe = pipeline(@"addBlockPrefix");
                writeCountPipe = pipeline(@"writeCount");
                scatterPipe = pipeline(@"scatterIds");
                reversePipe = pipeline(@"reverseIds");
                if (request.schedule == TraceSchedule::Bucket) {
                    keyPipe = pipeline(@"classifyKeys");
                    rankPipe = pipeline(@"bucketRanks");
                    gatherPipe = pipeline(@"gatherColumn");
                    storePipe = pipeline(@"storePrefix");
                    totalPipe = pipeline(@"bucketTotals");
                    bucketScatterPipe = pipeline(@"scatterBuckets");
                }
            }
        }
        if ((!split && fusedPipe == nil) || (split && (initPipe == nil || generatePipe == nil || intersectPipe == nil || shadePipe == nil || finishPipe == nil || resolvePipe == nil))) {
            return false;
        }
        const GPUCamera camera = makeCamera(scene, request, image.width, image.height);
        std::vector<std::uint8_t> profileActive;
        std::vector<std::uint8_t> profileHit;
        if (profile != nullptr) {
            profileActive.assign(pixels, 0);
            profileHit.assign(pixels, 0);
            profile->assign(static_cast<std::size_t>(bounces), BounceProfile{});
        }
        NSMutableArray<id<MTLCommandBuffer>>* commands = [NSMutableArray array];
        id<MTLCommandBuffer> command = nil;
        id<MTLComputeCommandEncoder> encoder = nil;
        auto finishEncoder = [&]() {
            if (encoder != nil) {
                [encoder endEncoding];
                encoder = nil;
            }
        };
        auto commitCommand = [&]() {
            finishEncoder();
            if (command != nil) {
                [command commit];
                [commands addObject:command];
                command = nil;
            }
        };
        auto openEncoder = [&]() {
            if (command == nil) {
                command = [queue commandBuffer];
            }
            if (encoder == nil) {
                encoder = [command computeCommandEncoder];
            }
        };
        auto failed = [&]() {
            for (id<MTLCommandBuffer> item in commands) {
                [item waitUntilCompleted];
                if (item.status != MTLCommandBufferStatusCompleted) {
                    return true;
                }
            }
            return false;
        };

        if (!split) {
            openEncoder();
            [encoder setComputePipelineState:fusedPipe];
            [encoder setBytes:&camera length:sizeof(camera) atIndex:0];
            [encoder setBuffer:imageBuffer offset:0 atIndex:1];
            [encoder setBuffer:intersectBuffer offset:0 atIndex:2];
            [encoder setBuffer:shadeBuffer offset:0 atIndex:3];
            [encoder setBuffer:blasBuffer offset:0 atIndex:4];
            [encoder setBuffer:tlasBuffer offset:0 atIndex:5];
            [encoder setBuffer:instanceBuffer offset:0 atIndex:6];
            [encoder setBuffer:materialBuffer offset:0 atIndex:7];
            [encoder setBuffer:textureBuffer offset:0 atIndex:8];
            [encoder setBuffer:texelBuffer offset:0 atIndex:9];
            [encoder setBuffer:overflowBuffer offset:0 atIndex:10];
            const NSUInteger group = 8;
            [encoder dispatchThreadgroups:MTLSizeMake((image.width + group - 1) / group, (image.height + group - 1) / group, 1)
                    threadsPerThreadgroup:MTLSizeMake(group, group, 1)];
            ++dispatches;
            commitCommand();
        } else {
            GPUStage stage{};
            stage.width = static_cast<std::uint32_t>(image.width);
            stage.height = static_cast<std::uint32_t>(image.height);
            stage.pixelCount = pixels;
            stage.sampleCount = static_cast<std::uint32_t>(samples);
            stage.bounceCount = static_cast<std::uint32_t>(bounces);
            stage.lensOn = camera.lensOn;
            openEncoder();
            [encoder setComputePipelineState:initPipe];
            [encoder setBuffer:pathBuffer offset:0 atIndex:0];
            [encoder setBytes:&stage length:sizeof(stage) atIndex:1];
            dispatchGrid(encoder, initPipe, pixels, 64);
            ++dispatches;
            for (int sample = 0; sample < samples; ++sample) {
                stage.heatmap = request.heatmap ? 1u : 0u;
                stage.queued = 0;
                stage.bounce = 0;
                [encoder setComputePipelineState:generatePipe];
                [encoder setBuffer:pathBuffer offset:0 atIndex:0];
                [encoder setBuffer:rayBuffer offset:0 atIndex:1];
                [encoder setBytes:&camera length:sizeof(camera) atIndex:2];
                [encoder setBytes:&stage length:sizeof(stage) atIndex:3];
                dispatchGrid(encoder, generatePipe, pixels, 64);
                ++dispatches;
                for (int bounce = 0; bounce < bounces; ++bounce) {
                    stage.bounce = static_cast<std::uint32_t>(bounce);
                    stage.queued = queued && bounce > 0 ? 1u : 0u;
                    stage.heatmap = (request.heatmap || profile != nullptr) ? 1u : 0u;
                    stage.countFinish = 0;
                    [encoder setComputePipelineState:intersectPipe];
                    if (request.backend == TraceBackend::Hardware) {
                        [encoder setBuffer:pathBuffer offset:0 atIndex:0];
                        [encoder setBuffer:rayBuffer offset:0 atIndex:1];
                        [encoder setBuffer:hitBuffer offset:0 atIndex:2];
                        [encoder setBuffer:idBuffer offset:0 atIndex:3];
                        [encoder setBuffer:countBuffer offset:0 atIndex:4];
                        [encoder setBytes:&stage length:sizeof(stage) atIndex:5];
                        [encoder setAccelerationStructure:hardware.instances atBufferIndex:6];
                        bindHardware(encoder, hardware);
                    } else {
                        [encoder setBuffer:pathBuffer offset:0 atIndex:0];
                        [encoder setBuffer:rayBuffer offset:0 atIndex:1];
                        [encoder setBuffer:hitBuffer offset:0 atIndex:2];
                        [encoder setBuffer:testBuffer offset:0 atIndex:3];
                        [encoder setBuffer:idBuffer offset:0 atIndex:4];
                        [encoder setBuffer:countBuffer offset:0 atIndex:5];
                        [encoder setBuffer:blasBuffer offset:0 atIndex:6];
                        [encoder setBuffer:tlasBuffer offset:0 atIndex:7];
                        [encoder setBuffer:instanceBuffer offset:0 atIndex:8];
                        [encoder setBuffer:intersectBuffer offset:0 atIndex:9];
                        [encoder setBuffer:overflowBuffer offset:0 atIndex:10];
                        [encoder setBytes:&stage length:sizeof(stage) atIndex:11];
                    }
                    dispatchGrid(encoder, intersectPipe, pixels, 64);
                    ++dispatches;
                    if (request.heatmap) {
                        break;
                    }
                    if (profile != nullptr) {
                        commitCommand();
                        if (failed()) {
                            std::cerr << "Metal command buffer failed\n";
                            return false;
                        }
                        const auto* pathData = static_cast<const GPUPath*>(pathBuffer.contents);
                        const auto* hitData = static_cast<const GPUHitRec*>(hitBuffer.contents);
                        const auto* testData = static_cast<const std::uint32_t*>(testBuffer.contents);
                        BounceProfile& row = (*profile)[static_cast<std::size_t>(bounce)];
                        for (std::uint32_t pixel = 0; pixel < pixels; ++pixel) {
                            profileActive[pixel] = pathData[pixel].state == 1u ? 1u : 0u;
                            profileHit[pixel] = hitData[pixel].instance >= 0 ? 1u : 0u;
                            if (profileActive[pixel] == 0u) {
                                continue;
                            }
                            const std::uint32_t bin = std::min(testData[pixel], 1023u);
                            row.histogram[bin] += 1u;
                        }
                        openEncoder();
                    }
                    stage.heatmap = 0;
                    [encoder setComputePipelineState:shadePipe];
                    [encoder setBuffer:pathBuffer offset:0 atIndex:0];
                    [encoder setBuffer:rayBuffer offset:0 atIndex:1];
                    [encoder setBuffer:hitBuffer offset:0 atIndex:2];
                    [encoder setBuffer:idBuffer offset:0 atIndex:3];
                    [encoder setBuffer:countBuffer offset:0 atIndex:4];
                    [encoder setBuffer:instanceBuffer offset:0 atIndex:5];
                    [encoder setBuffer:intersectBuffer offset:0 atIndex:6];
                    [encoder setBuffer:shadeBuffer offset:0 atIndex:7];
                    [encoder setBuffer:materialBuffer offset:0 atIndex:8];
                    [encoder setBuffer:textureBuffer offset:0 atIndex:9];
                    [encoder setBuffer:texelBuffer offset:0 atIndex:10];
                    [encoder setBytes:&stage length:sizeof(stage) atIndex:11];
                    dispatchGrid(encoder, shadePipe, pixels, 64);
                    ++dispatches;
                    stage.countFinish = request.countCompletions ? 1u : 0u;
                    [encoder setComputePipelineState:finishPipe];
                    [encoder setBuffer:pathBuffer offset:0 atIndex:0];
                    [encoder setBuffer:idBuffer offset:0 atIndex:1];
                    [encoder setBuffer:countBuffer offset:0 atIndex:2];
                    [encoder setBuffer:completionBuffer offset:0 atIndex:3];
                    [encoder setBytes:&stage length:sizeof(stage) atIndex:4];
                    dispatchGrid(encoder, finishPipe, pixels, 64);
                    ++dispatches;
                    if (profile != nullptr) {
                        commitCommand();
                        if (failed()) {
                            std::cerr << "Metal command buffer failed\n";
                            return false;
                        }
                        const auto* pathData = static_cast<const GPUPath*>(pathBuffer.contents);
                        BounceProfile& row = (*profile)[static_cast<std::size_t>(bounce)];
                        for (std::uint32_t pixel = 0; pixel < pixels; ++pixel) {
                            if (profileActive[pixel] == 0u) {
                                continue;
                            }
                            row.incoming += 1u;
                            if (profileHit[pixel] == 0u) {
                                row.misses += 1u;
                            } else if (pathData[pixel].state == 1u) {
                                row.nextLive += 1u;
                            } else {
                                row.terminatingHits += 1u;
                            }
                        }
                        openEncoder();
                    }
                    if (queued && bounce + 1 < bounces) {
                        if (request.schedule == TraceSchedule::Compact) {
                            [encoder setComputePipelineState:flagPipe];
                            [encoder setBuffer:pathBuffer offset:0 atIndex:0];
                            [encoder setBuffer:scan.flags offset:0 atIndex:1];
                            [encoder setBytes:&stage length:sizeof(stage) atIndex:2];
                            dispatchGrid(encoder, flagPipe, pixels, 64);
                            ++dispatches;
                            encodeScan(encoder, scanPipe, addPipe, scan, scan.flags, scan.exclusive, pixels, dispatches);
                            [encoder setComputePipelineState:scatterPipe];
                            [encoder setBuffer:scan.flags offset:0 atIndex:0];
                            [encoder setBuffer:scan.exclusive offset:0 atIndex:1];
                            [encoder setBuffer:idBuffer offset:0 atIndex:2];
                            [encoder setBytes:&stage length:sizeof(stage) atIndex:3];
                            dispatchGrid(encoder, scatterPipe, pixels, 64);
                            ++dispatches;
                            [encoder setComputePipelineState:writeCountPipe];
                            [encoder setBuffer:scan.exclusive offset:0 atIndex:0];
                            [encoder setBuffer:scan.flags offset:0 atIndex:1];
                            [encoder setBuffer:countBuffer offset:0 atIndex:2];
                            [encoder setBytes:&stage length:sizeof(stage) atIndex:3];
                            [encoder dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
                            ++dispatches;
                        } else {
                            [encoder setComputePipelineState:keyPipe];
                            [encoder setBuffer:pathBuffer offset:0 atIndex:0];
                            [encoder setBuffer:rayBuffer offset:0 atIndex:1];
                            [encoder setBuffer:scan.keys offset:0 atIndex:2];
                            [encoder setBytes:&stage length:sizeof(stage) atIndex:3];
                            dispatchGrid(encoder, keyPipe, pixels, 64);
                            ++dispatches;
                            [encoder setComputePipelineState:rankPipe];
                            [encoder setBuffer:scan.keys offset:0 atIndex:0];
                            [encoder setBuffer:scan.ranks offset:0 atIndex:1];
                            [encoder setBuffer:scan.blockHist offset:0 atIndex:2];
                            [encoder setBytes:&stage length:sizeof(stage) atIndex:3];
                            [encoder dispatchThreadgroups:MTLSizeMake(blocks0, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                            ++dispatches;
                            for (std::uint32_t bucket = 0; bucket < 8u; ++bucket) {
                                GPUStage column = stage;
                                column.pixelCount = blocks0;
                                column.bounce = bucket;
                                column.width = blocks0;
                                [encoder setComputePipelineState:gatherPipe];
                                [encoder setBuffer:scan.blockHist offset:0 atIndex:0];
                                [encoder setBuffer:scan.column offset:0 atIndex:1];
                                [encoder setBytes:&column length:sizeof(column) atIndex:2];
                                dispatchGrid(encoder, gatherPipe, blocks0, 64);
                                ++dispatches;
                                encodeScan(encoder, scanPipe, addPipe, scan, scan.column, scan.exclusive, blocks0, dispatches);
                                [encoder setComputePipelineState:storePipe];
                                [encoder setBuffer:scan.exclusive offset:0 atIndex:0];
                                [encoder setBuffer:scan.prefix offset:0 atIndex:1];
                                [encoder setBytes:&column length:sizeof(column) atIndex:2];
                                dispatchGrid(encoder, storePipe, blocks0, 64);
                                ++dispatches;
                                [encoder setComputePipelineState:totalPipe];
                                [encoder setBuffer:scan.column offset:0 atIndex:0];
                                [encoder setBuffer:scan.exclusive offset:0 atIndex:1];
                                [encoder setBuffer:scan.totals offset:0 atIndex:2];
                                [encoder setBytes:&column length:sizeof(column) atIndex:3];
                                [encoder dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
                                ++dispatches;
                            }
                            GPUStage totals = stage;
                            totals.pixelCount = 8;
                            encodeScan(encoder, scanPipe, addPipe, scan, scan.totals, scan.totalExclusive, 8, dispatches);
                            [encoder setComputePipelineState:writeCountPipe];
                            [encoder setBuffer:scan.totalExclusive offset:0 atIndex:0];
                            [encoder setBuffer:scan.totals offset:0 atIndex:1];
                            [encoder setBuffer:countBuffer offset:0 atIndex:2];
                            [encoder setBytes:&totals length:sizeof(totals) atIndex:3];
                            [encoder dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
                            ++dispatches;
                            [encoder setComputePipelineState:bucketScatterPipe];
                            [encoder setBuffer:scan.keys offset:0 atIndex:0];
                            [encoder setBuffer:scan.ranks offset:0 atIndex:1];
                            [encoder setBuffer:scan.prefix offset:0 atIndex:2];
                            [encoder setBuffer:scan.totalExclusive offset:0 atIndex:3];
                            [encoder setBuffer:idBuffer offset:0 atIndex:4];
                            [encoder setBytes:&stage length:sizeof(stage) atIndex:5];
                            dispatchGrid(encoder, bucketScatterPipe, pixels, 64);
                            ++dispatches;
                        }
                        if (request.scrambleAfterBounce == bounce) {
                            [encoder setComputePipelineState:reversePipe];
                            [encoder setBuffer:idBuffer offset:0 atIndex:0];
                            [encoder setBuffer:countBuffer offset:0 atIndex:1];
                            [encoder dispatchThreadgroups:MTLSizeMake((pixels + 63u) / 64u, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
                            ++dispatches;
                        }
                    }
                }
                if (request.heatmap) {
                    break;
                }
                commitCommand();
                openEncoder();
            }
            if (request.heatmap) {
                stage.heatmap = 1;
                stage.queued = 0;
                [encoder setComputePipelineState:countPipe];
                [encoder setBuffer:testBuffer offset:0 atIndex:0];
                [encoder setBuffer:imageBuffer offset:0 atIndex:1];
                [encoder setBytes:&stage length:sizeof(stage) atIndex:2];
                dispatchGrid(encoder, countPipe, pixels, 64);
                ++dispatches;
            } else {
                stage.heatmap = 0;
                stage.queued = 0;
                stage.sampleCount = static_cast<std::uint32_t>(samples);
                [encoder setComputePipelineState:resolvePipe];
                [encoder setBuffer:pathBuffer offset:0 atIndex:0];
                [encoder setBuffer:imageBuffer offset:0 atIndex:1];
                [encoder setBytes:&stage length:sizeof(stage) atIndex:2];
                dispatchGrid(encoder, resolvePipe, pixels, 64);
                ++dispatches;
            }
            commitCommand();
        }

        if (failed()) {
            std::cerr << "Metal command buffer failed\n";
            return false;
        }
        if (*static_cast<std::uint32_t*>(overflowBuffer.contents) != 0u) {
            std::cerr << "BVH stack overflow\n";
            return false;
        }
        std::memcpy(image.rgb.data(), imageBuffer.contents, image.rgb.size() * sizeof(float));
        if (completions != nullptr && completionBuffer != nil) {
            *completions = *static_cast<std::uint32_t*>(completionBuffer.contents);
        }
        if (bytes != nullptr) {
            *bytes = PackedBytes{};
            bytes->nodes = (packed.blas.size() + packed.tlas.size()) * sizeof(GPUNode);
            bytes->intersectTris = packed.intersect.size() * sizeof(GPUIntersectTri);
            bytes->shadeTris = packed.shade.size() * sizeof(GPUShadeTri);
            bytes->instances = packed.instances.size() * sizeof(GPUInstance);
            bytes->materials = packed.materials.size() * sizeof(GPUMaterial);
            bytes->textures = packed.textures.size() * sizeof(GPUTexture);
            bytes->texels = packed.texels.size() * sizeof(float);
            bytes->paths = split ? pixels * sizeof(GPUPath) : 0;
            bytes->rays = split ? pixels * sizeof(GPURayRec) : 0;
            bytes->hits = split ? pixels * sizeof(GPUHitRec) : 0;
            bytes->image = image.rgb.size() * sizeof(float);
            bytes->scratch = live;
            bytes->total = live;
            bytes->dispatches = dispatches;
        }
        return true;
    }
}

namespace {

id<MTLLibrary> openLibrary(id<MTLDevice> device) {
    NSError* error = nil;
    id<MTLLibrary> library = [device newLibraryWithURL:[NSURL fileURLWithPath:@"trace.metallib"] error:&error];
    if (library == nil) {
        std::cerr << "Metal library: " << (error != nil ? error.localizedDescription.UTF8String : "missing") << "\n";
    }
    return library;
}

bool runCompute(id<MTLDevice> device, void (^encode)(id<MTLComputeCommandEncoder>)) {
    id<MTLCommandQueue> queue = [device newCommandQueue];
    id<MTLCommandBuffer> command = [queue commandBuffer];
    id<MTLComputeCommandEncoder> encoder = [command computeCommandEncoder];
    encode(encoder);
    [encoder endEncoding];
    [command commit];
    [command waitUntilCompleted];
    if (command.status != MTLCommandBufferStatusCompleted) {
        std::cerr << "Metal command buffer failed\n";
        return false;
    }
    return true;
}

}  // namespace

bool metalRoundTrip(std::string& error) {
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        id<MTLLibrary> library = openLibrary(device);
        if (library == nil) {
            error = "library";
            return false;
        }
        std::uint64_t live = 0;
        std::uint32_t sizes[8] = {};
        id<MTLBuffer> sizeBuffer = newBuffer(device, nullptr, sizeof(sizes), live);
        id<MTLComputePipelineState> layout = makePipeline(device, library, @"reportLayout", nullptr);
        if (layout == nil || !runCompute(device, ^(id<MTLComputeCommandEncoder> encoder) {
                [encoder setComputePipelineState:layout];
                [encoder setBuffer:sizeBuffer offset:0 atIndex:0];
                [encoder dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
            })) {
            error = "layout kernel";
            return false;
        }
        std::memcpy(sizes, sizeBuffer.contents, sizeof(sizes));
        const std::uint32_t expect[] = {sizeof(GPUNode), sizeof(GPUIntersectTri), sizeof(GPUShadeTri), sizeof(GPURayRec),
                                         sizeof(GPUHitRec), sizeof(GPUPath), sizeof(GPUWitness), sizeof(GPUInstance)};
        for (int i = 0; i < 8; ++i) {
            if (sizes[i] != expect[i]) {
                error = "sizeof mismatch at " + std::to_string(i) + " metal " + std::to_string(sizes[i]) + " host " + std::to_string(expect[i]);
                return false;
            }
        }
        GPUNode nodes[2] = {};
        nodes[1].count = 0xA1B2C3D4u;
        nodes[1].bmax[2] = 42.0f;
        GPUIntersectTri tris[2] = {};
        tris[1].v2[3] = 7.5f;
        GPUShadeTri shade[2] = {};
        shade[1].uv2[3] = -3.25f;
        GPURayRec rays[2] = {};
        rays[1].direction[2] = 9.0f;
        GPUHitRec hits[2] = {};
        hits[1].instance = -12345;
        id<MTLBuffer> nodeBuffer = newBuffer(device, nodes, sizeof(nodes), live);
        id<MTLBuffer> triBuffer = newBuffer(device, tris, sizeof(tris), live);
        id<MTLBuffer> shadeBuffer = newBuffer(device, shade, sizeof(shade), live);
        id<MTLBuffer> rayBuffer = newBuffer(device, rays, sizeof(rays), live);
        id<MTLBuffer> hitBuffer = newBuffer(device, hits, sizeof(hits), live);
        id<MTLBuffer> outU = newBuffer(device, nullptr, sizeof(std::uint32_t), live);
        id<MTLBuffer> outF = newBuffer(device, nullptr, sizeof(float), live);
        id<MTLBuffer> outI = newBuffer(device, nullptr, sizeof(std::int32_t), live);
        auto echo = [&](NSString* name, id<MTLBuffer> input, id<MTLBuffer> output) {
            id<MTLComputePipelineState> pipe = makePipeline(device, library, name, nullptr);
            return pipe != nil && runCompute(device, ^(id<MTLComputeCommandEncoder> encoder) {
                       [encoder setComputePipelineState:pipe];
                       [encoder setBuffer:input offset:0 atIndex:0];
                       [encoder setBuffer:output offset:0 atIndex:1];
                       [encoder dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
                   });
        };
        if (!echo(@"echoNode", nodeBuffer, outU) || *static_cast<std::uint32_t*>(outU.contents) != nodes[1].count) {
            error = "node sentinel";
            return false;
        }
        if (!echo(@"echoITri", triBuffer, outF) || *static_cast<float*>(outF.contents) != tris[1].v2[3]) {
            error = "intersection triangle sentinel";
            return false;
        }
        if (!echo(@"echoSTri", shadeBuffer, outF) || *static_cast<float*>(outF.contents) != shade[1].uv2[3]) {
            error = "shading triangle sentinel";
            return false;
        }
        if (!echo(@"echoRay", rayBuffer, outF) || *static_cast<float*>(outF.contents) != rays[1].direction[2]) {
            error = "ray sentinel";
            return false;
        }
        if (!echo(@"echoHit", hitBuffer, outI) || *static_cast<std::int32_t*>(outI.contents) != hits[1].instance) {
            error = "hit sentinel";
            return false;
        }
        return true;
    }
}

bool intersectRaysMetal(const Scene& scene, const std::vector<Ray>& rays, std::vector<MetalHit>& hits, bool hardware) {
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        id<MTLLibrary> library = openLibrary(device);
        if (library == nil || rays.empty()) {
            return false;
        }
        const PackedScene packed = packScene(scene);
        std::uint64_t live = 0;
        std::vector<GPURayRec> records(rays.size());
        for (std::size_t i = 0; i < rays.size(); ++i) {
            records[i].origin[0] = rays[i].origin.x;
            records[i].origin[1] = rays[i].origin.y;
            records[i].origin[2] = rays[i].origin.z;
            records[i].direction[0] = rays[i].direction.x;
            records[i].direction[1] = rays[i].direction.y;
            records[i].direction[2] = rays[i].direction.z;
        }
        id<MTLBuffer> rayBuffer = newBuffer(device, records.data(), records.size() * sizeof(GPURayRec), live);
        id<MTLBuffer> hitBuffer = newBuffer(device, nullptr, rays.size() * sizeof(GPUHitRec), live);
        id<MTLBuffer> overflow = newBuffer(device, nullptr, sizeof(std::uint32_t), live);
        std::memset(overflow.contents, 0, sizeof(std::uint32_t));
        GPUStage stage{};
        stage.pixelCount = static_cast<std::uint32_t>(rays.size());
        HardwareScene hw;
        id<MTLCommandQueue> queue = [device newCommandQueue];
        if (hardware) {
            if (!device.supportsRaytracing || !buildHardware(device, queue, scene, packed, hw, live)) {
                return false;
            }
        }
        id<MTLBuffer> intersectBuffer = newBuffer(device, packed.intersect.data(), packed.intersect.size() * sizeof(GPUIntersectTri), live);
        id<MTLBuffer> blasBuffer = newBuffer(device, packed.blas.data(), packed.blas.size() * sizeof(GPUNode), live);
        id<MTLBuffer> tlasBuffer = newBuffer(device, packed.tlas.data(), packed.tlas.size() * sizeof(GPUNode), live);
        id<MTLBuffer> instanceBuffer = newBuffer(device, packed.instances.data(), packed.instances.size() * sizeof(GPUInstance), live);
        NSString* kernel = hardware ? @"intersectHardwareExplicit" : @"intersectExplicit";
        id<MTLComputePipelineState> pipe = makePipeline(device, library, kernel, nullptr);
        if (pipe == nil) {
            return false;
        }
        id<MTLCommandBuffer> command = [queue commandBuffer];
        id<MTLComputeCommandEncoder> encoder = [command computeCommandEncoder];
        [encoder setComputePipelineState:pipe];
        if (hardware) {
            [encoder setBuffer:rayBuffer offset:0 atIndex:0];
            [encoder setBuffer:hitBuffer offset:0 atIndex:1];
            [encoder setBytes:&stage length:sizeof(stage) atIndex:2];
            [encoder setAccelerationStructure:hw.instances atBufferIndex:3];
            bindHardware(encoder, hw);
        } else {
            [encoder setBuffer:rayBuffer offset:0 atIndex:0];
            [encoder setBuffer:hitBuffer offset:0 atIndex:1];
            [encoder setBuffer:blasBuffer offset:0 atIndex:2];
            [encoder setBuffer:tlasBuffer offset:0 atIndex:3];
            [encoder setBuffer:instanceBuffer offset:0 atIndex:4];
            [encoder setBuffer:intersectBuffer offset:0 atIndex:5];
            [encoder setBuffer:overflow offset:0 atIndex:6];
            [encoder setBytes:&stage length:sizeof(stage) atIndex:7];
        }
        dispatchGrid(encoder, pipe, stage.pixelCount, 64);
        [encoder endEncoding];
        [command commit];
        [command waitUntilCompleted];
        if (command.status != MTLCommandBufferStatusCompleted || *static_cast<std::uint32_t*>(overflow.contents) != 0u) {
            return false;
        }
        const auto* data = static_cast<const GPUHitRec*>(hitBuffer.contents);
        hits.resize(rays.size());
        for (std::size_t i = 0; i < rays.size(); ++i) {
            hits[i].t = data[i].t;
            hits[i].u = data[i].u;
            hits[i].v = data[i].v;
            hits[i].primitive = data[i].primitive;
            hits[i].instance = data[i].instance;
            hits[i].hit = data[i].instance >= 0;
        }
        return true;
    }
}

bool captureWitness(const Scene& scene,
                    int width,
                    int height,
                    const std::vector<std::uint32_t>& pixels,
                    int samples,
                    int bounces,
                    const Lens* lens,
                    std::vector<WitnessEvent>& events) {
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        id<MTLLibrary> library = openLibrary(device);
        if (library == nil || pixels.empty()) {
            return false;
        }
        const PackedScene packed = packScene(scene);
        std::uint64_t live = 0;
        TraceRequest request;
        request.samples = samples;
        request.bounces = bounces;
        request.lens = lens;
        const GPUCamera camera = makeCamera(scene, request, width, height);
        GPUStage stage{};
        stage.width = static_cast<std::uint32_t>(width);
        stage.height = static_cast<std::uint32_t>(height);
        stage.pixelCount = static_cast<std::uint32_t>(pixels.size());
        stage.sampleCount = static_cast<std::uint32_t>(samples < 1 ? 1 : samples);
        stage.bounceCount = static_cast<std::uint32_t>(bounces < 1 ? 1 : bounces);
        stage.lensOn = camera.lensOn;
        const std::uint32_t capacity = stage.sampleCount * stage.bounceCount;
        id<MTLBuffer> pixelBuffer = newBuffer(device, pixels.data(), pixels.size() * sizeof(std::uint32_t), live);
        id<MTLBuffer> eventBuffer = newBuffer(device, nullptr, pixels.size() * capacity * sizeof(GPUWitness), live);
        id<MTLBuffer> countBuffer = newBuffer(device, nullptr, pixels.size() * sizeof(std::uint32_t), live);
        id<MTLBuffer> overflow = newBuffer(device, nullptr, sizeof(std::uint32_t), live);
        std::memset(overflow.contents, 0, sizeof(std::uint32_t));
        id<MTLBuffer> intersectBuffer = newBuffer(device, packed.intersect.data(), packed.intersect.size() * sizeof(GPUIntersectTri), live);
        id<MTLBuffer> shadeBuffer = newBuffer(device, packed.shade.data(), packed.shade.size() * sizeof(GPUShadeTri), live);
        id<MTLBuffer> blasBuffer = newBuffer(device, packed.blas.data(), packed.blas.size() * sizeof(GPUNode), live);
        id<MTLBuffer> tlasBuffer = newBuffer(device, packed.tlas.data(), packed.tlas.size() * sizeof(GPUNode), live);
        id<MTLBuffer> instanceBuffer = newBuffer(device, packed.instances.data(), packed.instances.size() * sizeof(GPUInstance), live);
        id<MTLBuffer> materialBuffer = newBuffer(device, packed.materials.data(), packed.materials.size() * sizeof(GPUMaterial), live);
        id<MTLBuffer> textureBuffer = newBuffer(device, packed.textures.data(), packed.textures.size() * sizeof(GPUTexture), live);
        id<MTLBuffer> texelBuffer = newBuffer(device, packed.texels.data(), packed.texels.size() * sizeof(float), live);
        id<MTLComputePipelineState> pipe = makePipeline(device, library, @"captureWitness", nullptr);
        if (pipe == nil) {
            return false;
        }
        if (!runCompute(device, ^(id<MTLComputeCommandEncoder> encoder) {
                [encoder setComputePipelineState:pipe];
                [encoder setBuffer:pixelBuffer offset:0 atIndex:0];
                [encoder setBuffer:eventBuffer offset:0 atIndex:1];
                [encoder setBuffer:countBuffer offset:0 atIndex:2];
                [encoder setBytes:&camera length:sizeof(camera) atIndex:3];
                [encoder setBytes:&stage length:sizeof(stage) atIndex:4];
                [encoder setBuffer:intersectBuffer offset:0 atIndex:5];
                [encoder setBuffer:shadeBuffer offset:0 atIndex:6];
                [encoder setBuffer:blasBuffer offset:0 atIndex:7];
                [encoder setBuffer:tlasBuffer offset:0 atIndex:8];
                [encoder setBuffer:instanceBuffer offset:0 atIndex:9];
                [encoder setBuffer:materialBuffer offset:0 atIndex:10];
                [encoder setBuffer:textureBuffer offset:0 atIndex:11];
                [encoder setBuffer:texelBuffer offset:0 atIndex:12];
                [encoder setBuffer:overflow offset:0 atIndex:13];
                dispatchGrid(encoder, pipe, stage.pixelCount, 64);
            })) {
            return false;
        }
        const auto* counts = static_cast<const std::uint32_t*>(countBuffer.contents);
        const auto* raw = static_cast<const GPUWitness*>(eventBuffer.contents);
        events.clear();
        for (std::size_t pixel = 0; pixel < pixels.size(); ++pixel) {
            for (std::uint32_t event = 0; event < counts[pixel]; ++event) {
                const GPUWitness& item = raw[pixel * capacity + event];
                WitnessEvent out;
                out.pixel = item.pixel;
                out.sample = item.sample;
                out.bounce = item.bounce;
                out.rngBefore = item.rngBefore;
                out.rngAfter = item.rngAfter;
                std::memcpy(out.origin, item.origin, sizeof(out.origin));
                std::memcpy(out.direction, item.direction, sizeof(out.direction));
                out.hit = item.hit;
                out.instance = item.instance;
                out.primitive = item.primitive;
                out.t = item.t;
                out.u = item.u;
                out.v = item.v;
                std::memcpy(out.throughput, item.throughput, sizeof(out.throughput));
                out.exitReason = item.exitReason;
                std::memcpy(out.sum, item.sum, sizeof(out.sum));
                events.push_back(out);
            }
        }
        return true;
    }
}

bool generateRaysMetal(const Scene& scene, int width, int height, const Lens* lens, const std::vector<float>& fragPupil, std::vector<Ray>& rays) {
    @autoreleasepool {
        if (fragPupil.size() % 4u != 0u) {
            return false;
        }
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        id<MTLLibrary> library = openLibrary(device);
        if (library == nil) {
            return false;
        }
        std::uint64_t live = 0;
        TraceRequest request;
        request.lens = lens;
        request.samples = 1;
        request.bounces = 1;
        const GPUCamera camera = makeCamera(scene, request, width, height);
        GPUStage stage{};
        stage.pixelCount = static_cast<std::uint32_t>(fragPupil.size() / 4u);
        stage.lensOn = camera.lensOn;
        stage.width = static_cast<std::uint32_t>(width);
        stage.height = static_cast<std::uint32_t>(height);
        id<MTLBuffer> fragBuffer = newBuffer(device, fragPupil.data(), fragPupil.size() * sizeof(float), live);
        id<MTLBuffer> rayBuffer = newBuffer(device, nullptr, stage.pixelCount * sizeof(GPURayRec), live);
        id<MTLComputePipelineState> pipe = makePipeline(device, library, @"generateExplicit", nullptr);
        if (pipe == nil || !runCompute(device, ^(id<MTLComputeCommandEncoder> encoder) {
                [encoder setComputePipelineState:pipe];
                [encoder setBuffer:fragBuffer offset:0 atIndex:0];
                [encoder setBuffer:rayBuffer offset:0 atIndex:1];
                [encoder setBytes:&camera length:sizeof(camera) atIndex:2];
                [encoder setBytes:&stage length:sizeof(stage) atIndex:3];
                dispatchGrid(encoder, pipe, stage.pixelCount, 64);
            })) {
            return false;
        }
        const auto* data = static_cast<const GPURayRec*>(rayBuffer.contents);
        rays.resize(stage.pixelCount);
        for (std::uint32_t i = 0; i < stage.pixelCount; ++i) {
            rays[i].origin = glm::vec3(data[i].origin[0], data[i].origin[1], data[i].origin[2]);
            rays[i].direction = glm::vec3(data[i].direction[0], data[i].direction[1], data[i].direction[2]);
        }
        return true;
    }
}
