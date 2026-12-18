#include "bvh.hpp"

#include <algorithm>
#include <cfloat>
#include <cmath>
#include <cstdint>

namespace {

constexpr std::uint32_t kBinCount = 64;
constexpr int kStackSize = 32;

float parentCost(const BvhNode& node) {
    const glm::vec3 dim = node.box.max - node.box.min;
    const float area = 2.0f * (dim.x * dim.y + dim.y * dim.z + dim.z * dim.x);
    return static_cast<float>(node.count) * area;
}

void updateBounds(BvhNode& node, const std::vector<BuildPrim>& prims, const std::vector<std::uint32_t>& indices) {
    node.box.min = glm::vec3(FLT_MAX);
    node.box.max = glm::vec3(-FLT_MAX);
    for (std::uint32_t i = 0; i < node.count; ++i) {
        const BuildPrim& prim = prims[indices[node.leftFirst + i]];
        node.box.min = glm::min(node.box.min, prim.bmin);
        node.box.max = glm::max(node.box.max, prim.bmax);
    }
}

float bestSplit(const BvhNode& node,
                const std::vector<BuildPrim>& prims,
                const std::vector<std::uint32_t>& indices,
                std::uint32_t& axisOut,
                float& positionOut) {
    float bestCost = FLT_MAX;
    for (std::uint32_t axis = 0; axis < 3u; ++axis) {
        float boundsMin = FLT_MAX;
        float boundsMax = -FLT_MAX;
        for (std::uint32_t i = 0; i < node.count; ++i) {
            const float centroid = prims[indices[node.leftFirst + i]].centroid[axis];
            boundsMin = std::min(boundsMin, centroid);
            boundsMax = std::max(boundsMax, centroid);
        }
        if (boundsMin == boundsMax) {
            continue;
        }

        struct Bin {
            Aabb bounds;
            std::uint32_t count = 0;
        };
        Bin bins[kBinCount];
        const float scale = static_cast<float>(kBinCount) / (boundsMax - boundsMin);
        for (std::uint32_t i = 0; i < node.count; ++i) {
            const BuildPrim& prim = prims[indices[node.leftFirst + i]];
            const float coord = prim.centroid[axis];
            const std::uint32_t bin = static_cast<std::uint32_t>(
                std::min(static_cast<float>(kBinCount) - 1.0f, std::floor((coord - boundsMin) * scale)));
            bins[bin].count += 1u;
            bins[bin].bounds.grow(prim.bmin);
            bins[bin].bounds.grow(prim.bmax);
        }

        float leftArea[kBinCount - 1];
        float rightArea[kBinCount - 1];
        std::uint32_t leftCount[kBinCount - 1];
        std::uint32_t rightCount[kBinCount - 1];
        Aabb leftBox;
        Aabb rightBox;
        std::uint32_t leftSum = 0;
        std::uint32_t rightSum = 0;
        for (int i = 0; i < static_cast<int>(kBinCount) - 1; ++i) {
            leftSum += bins[i].count;
            leftCount[i] = leftSum;
            leftBox.grow(bins[i].bounds);
            leftArea[i] = leftBox.area();

            const int rightBin = static_cast<int>(kBinCount) - 1 - i;
            rightSum += bins[rightBin].count;
            rightCount[static_cast<int>(kBinCount) - 2 - i] = rightSum;
            rightBox.grow(bins[rightBin].bounds);
            rightArea[static_cast<int>(kBinCount) - 2 - i] = rightBox.area();
        }

        const float slab = (boundsMax - boundsMin) / static_cast<float>(kBinCount);
        for (std::uint32_t i = 0; i < kBinCount - 1u; ++i) {
            const float cost = 2.0f * static_cast<float>(leftCount[i]) * leftArea[i] +
                               static_cast<float>(rightCount[i]) * rightArea[i];
            if (cost < bestCost) {
                positionOut = boundsMin + slab * static_cast<float>(i + 1u);
                axisOut = axis;
                bestCost = cost;
            }
        }
    }
    return bestCost;
}

void subdivide(std::vector<BvhNode>& nodes,
               const std::vector<BuildPrim>& prims,
               std::vector<std::uint32_t>& indices,
               std::uint32_t nodeIndex,
               std::uint32_t& nodesUsed) {
    BvhNode& node = nodes[nodeIndex];
    std::uint32_t axis = 0;
    float position = 0.0f;
    const float splitCost = bestSplit(node, prims, indices, axis, position);
    if (splitCost >= parentCost(node)) {
        return;
    }

    std::uint32_t i = node.leftFirst;
    std::uint32_t j = i + node.count - 1u;
    while (j < UINT32_MAX && i <= j) {
        if (prims[indices[i]].centroid[axis] < position) {
            ++i;
        } else {
            std::swap(indices[i], indices[j]);
            --j;
        }
    }

    const std::uint32_t leftCount = i - node.leftFirst;
    if (leftCount == 0u || leftCount == node.count) {
        return;
    }

    const std::uint32_t parentFirst = node.leftFirst;
    const std::uint32_t parentCount = node.count;
    const std::uint32_t leftIndex = nodesUsed++;
    const std::uint32_t rightIndex = nodesUsed++;
    nodes[leftIndex].leftFirst = parentFirst;
    nodes[leftIndex].count = leftCount;
    nodes[rightIndex].leftFirst = i;
    nodes[rightIndex].count = parentCount - leftCount;
    node.leftFirst = leftIndex;
    node.count = 0;
    updateBounds(nodes[leftIndex], prims, indices);
    updateBounds(nodes[rightIndex], prims, indices);
    subdivide(nodes, prims, indices, leftIndex, nodesUsed);
    subdivide(nodes, prims, indices, rightIndex, nodesUsed);
}

float slabDistance(const Ray& ray, const Aabb& box) {
    const glm::vec3 t1 = (box.min - ray.origin) * ray.invDirection;
    const glm::vec3 t2 = (box.max - ray.origin) * ray.invDirection;
    const float tmin = std::max(std::max(std::min(t1.x, t2.x), std::min(t1.y, t2.y)), std::min(t1.z, t2.z));
    const float tmax = std::min(std::min(std::max(t1.x, t2.x), std::max(t1.y, t2.y)), std::max(t1.z, t2.z));
    if (tmax >= tmin && tmin < ray.t && tmax > 0.0f) {
        return tmin;
    }
    return FLT_MAX;
}

}  // namespace

void Aabb::grow(const glm::vec3& point) {
    min = glm::min(min, point);
    max = glm::max(max, point);
}

void Aabb::grow(const Aabb& other) {
    min = glm::min(min, other.min);
    max = glm::max(max, other.max);
}

float Aabb::area() const {
    const glm::vec3 dim = max - min;
    return 2.0f * (dim.x * dim.y + dim.y * dim.z + dim.z * dim.x);
}

BvhBuild buildBvh(const std::vector<BuildPrim>& prims) {
    BvhBuild built;
    if (prims.empty()) {
        return built;
    }
    built.nodes.assign(prims.size() * 2u - 1u, BvhNode{});
    built.order.resize(prims.size());
    for (std::uint32_t i = 0; i < built.order.size(); ++i) {
        built.order[i] = i;
    }
    std::uint32_t nodesUsed = 1;
    built.nodes[0].leftFirst = 0;
    built.nodes[0].count = static_cast<std::uint32_t>(prims.size());
    updateBounds(built.nodes[0], prims, built.order);
    subdivide(built.nodes, prims, built.order, 0, nodesUsed);
    built.nodes.resize(nodesUsed);
    return built;
}

void intersectBvh(Ray& ray, const BvhNode* nodes, const Triangle* triangles, Hit& hit, std::uint32_t& tests) {
    BvhNode node = nodes[0];
    std::uint32_t stack[kStackSize];
    std::uint8_t stackIndex = 0;
    while (true) {
        if (node.count > 0u) {
            for (std::uint32_t i = 0; i < node.count; ++i) {
                const std::uint32_t index = node.leftFirst + i;
                glm::vec2 bary(0.0f);
                const float distance = intersectTriangle(ray, triangles[index], bary);
                if (distance < ray.t) {
                    ray.t = distance;
                    hit.barycentric = bary;
                    hit.index = static_cast<int>(index);
                }
            }
            if (stackIndex == 0u) {
                break;
            }
            node = nodes[stack[--stackIndex]];
            continue;
        }

        std::uint32_t first = node.leftFirst;
        std::uint32_t second = first + 1u;
        float distFirst = slabDistance(ray, nodes[first].box);
        float distSecond = slabDistance(ray, nodes[second].box);
        if (distFirst > distSecond) {
            std::swap(distFirst, distSecond);
            std::swap(first, second);
        }
        if (distFirst == FLT_MAX) {
            if (stackIndex == 0u) {
                break;
            }
            node = nodes[stack[--stackIndex]];
            continue;
        }
        node = nodes[first];
        tests += 1u;
        if (distSecond != FLT_MAX) {
            tests += 1u;
            stack[stackIndex++] = second;
        }
    }
}
