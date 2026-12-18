#include <metal_stdlib>
#include <metal_raytracing>
using namespace metal;
using namespace raytracing;

constant float kMiss = 3.402823466e+38f;
constant float kPi = 3.14159265358979323846f;
constant uint kScan = 256u;
constant uint kIdle = 0u;
constant uint kActive = 1u;
constant uint kPending = 2u;

struct CameraParams {
    float4 camPos;
    float4 camTarget;
    float4 camUp;
    float fov;
    float lensF;
    float lensD;
    float lensS;
    float lensH;
    float lensK;
    float seidelA;
    float seidelB;
    float seidelC;
    float seidelE;
    float seidelK;
    float sensorV;
    uint width;
    uint height;
    uint sampleCount;
    uint lensOn;
    uint heatmap;
    uint bounces;
};

struct StageParams {
    uint width;
    uint height;
    uint pixelCount;
    uint bounce;
    uint bounceCount;
    uint sampleCount;
    uint heatmap;
    uint lensOn;
    uint queued;
    uint countFinish;
};

struct Node {
    packed_float3 bmin;
    uint leftFirst;
    packed_float3 bmax;
    uint count;
};

struct ITri {
    float4 v0;
    float4 v1;
    float4 v2;
};

struct STri {
    float4 n0;
    float4 n1;
    float4 n2;
    float4 uv0;
    float4 uv1;
    float4 uv2;
};

struct GPUInstance {
    float4 inv0;
    float4 inv1;
    float4 inv2;
    float4 inv3;
    float4 n0;
    float4 n1;
    float4 n2;
    float4 n3;
    uint triOffset;
    uint nodeOffset;
    uint material;
    uint pad0;
};

struct GPUMaterial {
    float4 albedo;
    float4 emissive;
    float4 f0;
    float metalness;
    float roughness;
    int albedoTex;
    int emissiveTex;
};

struct GPUTexture {
    int width;
    int height;
    int offset;
    int pad0;
};

struct RayRec {
    packed_float3 origin;
    packed_float3 direction;
};

struct HitRec {
    float t;
    float u;
    float v;
    int primitive;
    int instance;
};

struct Path {
    uint rng;
    uint state;
    packed_float3 throughput;
    packed_float3 sum;
};

struct Ray {
    float3 origin;
    float3 direction;
    float3 invDirection;
    float t;
};

struct Witness {
    uint pixel;
    uint sample;
    uint bounce;
    uint rngBefore;
    uint rngAfter;
    float originX, originY, originZ;
    float directionX, directionY, directionZ;
    int hit;
    int instance;
    int primitive;
    float t;
    float u;
    float v;
    float throughputX, throughputY, throughputZ;
    uint exitReason;
    float sumX, sumY, sumZ;
};

uint pcgHash(thread uint& rng) {
    rng = rng * 747796405u + 2891336453u;
    uint state = rng;
    uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

float randomFloat(thread uint& rng) {
    return float(pcgHash(rng)) * (1.0 / 4294967296.0);
}

float2 randomVec2(thread uint& rng) {
    float y = randomFloat(rng);
    float x = randomFloat(rng);
    return float2(x, y);
}

void basis(float3 camera, float3 target, float3 up, thread float3& right, thread float3& camUp, thread float3& forward) {
    forward = normalize(target - camera);
    right = normalize(cross(forward, up));
    camUp = cross(right, forward);
}

Ray primaryRay(constant CameraParams& camera, float2 frag) {
    float3 right, camUp, forward;
    basis(camera.camPos.xyz, camera.camTarget.xyz, camera.camUp.xyz, right, camUp, forward);
    float2 resolution = float2(camera.width, camera.height);
    float2 xy = frag - 0.5 * resolution;
    float z = (0.5 * resolution.y) / tan(0.5 * camera.fov * kPi / 180.0);
    float3 local = normalize(float3(xy, -z));
    float3 direction = normalize(float3x3(right, camUp, -forward) * local);
    Ray ray;
    ray.origin = camera.camPos.xyz;
    ray.direction = direction;
    ray.invDirection = 1.0 / direction;
    ray.t = kMiss;
    return ray;
}

Ray lensRay(constant CameraParams& camera, float2 frag, float2 pupilXi) {
    float3 right, camUp, forward;
    basis(camera.camPos.xyz, camera.camTarget.xyz, camera.camUp.xyz, right, camUp, forward);
    float sensor = camera.sensorV > 0.0 ? camera.sensorV : camera.lensF * camera.lensS / (camera.lensS - camera.lensF);
    float pitch = camera.lensH / float(camera.height);
    float2 film = (frag - 0.5 * float2(camera.width, camera.height)) * pitch;
    float theta = 2.0 * kPi * pupilXi.y;
    float pupilRadius = 0.5 * camera.lensD * sqrt(pupilXi.x);
    float2 pupil = pupilRadius * float2(cos(theta), sin(theta));
    float2 a = pupil / (0.5 * camera.lensD);
    float2 h = film / (0.5 * camera.lensH);
    float r2 = dot(a, a);
    float g = dot(h, a);
    float m = dot(h, h);
    float2 delta = camera.seidelA * r2 * a + camera.seidelB * (h * r2 + 2.0 * g * a) + camera.seidelC * g * h +
                   camera.seidelE * m * a + camera.seidelK * m * h;
    film += delta;
    float2 slope = film / sensor + pupil * (1.0 / sensor - 1.0 / camera.lensF);
    Ray ray;
    ray.origin = camera.camPos.xyz + (pupil.x * right + pupil.y * camUp) / camera.lensK;
    ray.direction = normalize(forward + slope.x * right + slope.y * camUp);
    ray.invDirection = 1.0 / ray.direction;
    ray.t = kMiss;
    return ray;
}

HitRec missHit() {
    HitRec hit;
    hit.t = kMiss;
    hit.u = 0.0;
    hit.v = 0.0;
    hit.primitive = -1;
    hit.instance = -1;
    return hit;
}

float intersectTri(thread Ray& ray, ITri tri, thread float2& bary) {
    float3 edge1 = tri.v1.xyz - tri.v0.xyz;
    float3 edge2 = tri.v2.xyz - tri.v0.xyz;
    float3 h = cross(ray.direction, edge2);
    float det = dot(edge1, h);
    if (det > -1e-4 && det < 1e-4) {
        return kMiss;
    }
    float invDet = 1.0 / det;
    float3 s = ray.origin - tri.v0.xyz;
    float u = invDet * dot(s, h);
    if (u < 0.0 || u > 1.0) {
        return kMiss;
    }
    float3 q = cross(s, edge1);
    float v = invDet * dot(ray.direction, q);
    if (v < 0.0 || u + v > 1.0) {
        return kMiss;
    }
    float t = invDet * dot(edge2, q);
    if (t > 0.0) {
        bary = float2(u, v);
        return t;
    }
    return kMiss;
}

float slab(Ray ray, float3 bmin, float3 bmax) {
    float3 t1 = (bmin - ray.origin) * ray.invDirection;
    float3 t2 = (bmax - ray.origin) * ray.invDirection;
    float tmin = max(max(min(t1.x, t2.x), min(t1.y, t2.y)), min(t1.z, t2.z));
    float tmax = min(min(max(t1.x, t2.x), max(t1.y, t2.y)), max(t1.z, t2.z));
    if (tmax >= tmin && tmin < ray.t && tmax > 0.0) {
        return tmin;
    }
    return kMiss;
}

void flagOverflow(device atomic_uint* overflow) {
    atomic_store_explicit(overflow, 1u, memory_order_relaxed);
}

bool intersectBvh(thread Ray& ray,
                  device Node* nodes,
                  uint nodeOffset,
                  device ITri* tris,
                  uint triOffset,
                  thread HitRec& hit,
                  thread uint& tests,
                  device atomic_uint* overflow) {
    Node node = nodes[nodeOffset];
    uint stack[32];
    uint stackIndex = 0u;
    while (true) {
        if (node.count > 0u) {
            for (uint i = 0u; i < node.count; ++i) {
                uint index = node.leftFirst + i;
                float2 bary = float2(0.0);
                float distance = intersectTri(ray, tris[triOffset + index], bary);
                if (distance < ray.t) {
                    ray.t = distance;
                    hit.u = bary.x;
                    hit.v = bary.y;
                    hit.primitive = int(index);
                    hit.t = distance;
                }
            }
            if (stackIndex == 0u) {
                return true;
            }
            node = nodes[nodeOffset + stack[--stackIndex]];
            continue;
        }
        uint first = node.leftFirst;
        uint second = first + 1u;
        float distFirst = slab(ray, float3(nodes[nodeOffset + first].bmin), float3(nodes[nodeOffset + first].bmax));
        float distSecond = slab(ray, float3(nodes[nodeOffset + second].bmin), float3(nodes[nodeOffset + second].bmax));
        if (distFirst > distSecond) {
            float tmpD = distFirst;
            distFirst = distSecond;
            distSecond = tmpD;
            uint tmpI = first;
            first = second;
            second = tmpI;
        }
        if (distFirst == kMiss) {
            if (stackIndex == 0u) {
                return true;
            }
            node = nodes[nodeOffset + stack[--stackIndex]];
            continue;
        }
        node = nodes[nodeOffset + first];
        tests += 1u;
        if (distSecond != kMiss) {
            if (stackIndex >= 32u) {
                flagOverflow(overflow);
                return false;
            }
            tests += 1u;
            stack[stackIndex++] = second;
        }
    }
}

int intersectScene(thread Ray& ray,
                   device Node* tlas,
                   device GPUInstance* instances,
                   device Node* blas,
                   device ITri* tris,
                   thread HitRec& hit,
                   thread uint& tests,
                   device atomic_uint* overflow) {
    Node node = tlas[0];
    uint stack[32];
    uint stackIndex = 0u;
    int instanceIndex = -1;
    float closest = kMiss;
    while (true) {
        if (node.count > 0u) {
            for (uint i = 0u; i < node.count; ++i) {
                uint index = node.leftFirst + i;
                GPUInstance inst = instances[index];
                float4x4 inv = float4x4(inst.inv0, inst.inv1, inst.inv2, inst.inv3);
                Ray local = ray;
                local.origin = (inv * float4(ray.origin, 1.0)).xyz;
                local.direction = (inv * float4(ray.direction, 0.0)).xyz;
                local.invDirection = 1.0 / local.direction;
                if (!intersectBvh(local, blas, inst.nodeOffset, tris, inst.triOffset, hit, tests, overflow)) {
                    return instanceIndex;
                }
                ray.t = local.t;
                if (ray.t < closest) {
                    closest = ray.t;
                    instanceIndex = int(index);
                    hit.instance = instanceIndex;
                    hit.t = ray.t;
                }
            }
            if (stackIndex == 0u) {
                break;
            }
            node = tlas[stack[--stackIndex]];
            continue;
        }
        uint first = node.leftFirst;
        uint second = first + 1u;
        float distFirst = slab(ray, float3(tlas[first].bmin), float3(tlas[first].bmax));
        float distSecond = slab(ray, float3(tlas[second].bmin), float3(tlas[second].bmax));
        if (distFirst > distSecond) {
            float tmpD = distFirst;
            distFirst = distSecond;
            distSecond = tmpD;
            uint tmpI = first;
            first = second;
            second = tmpI;
        }
        if (distFirst == kMiss) {
            if (stackIndex == 0u) {
                break;
            }
            node = tlas[stack[--stackIndex]];
            continue;
        }
        node = tlas[first];
        tests += 1u;
        if (distSecond != kMiss) {
            if (stackIndex >= 32u) {
                flagOverflow(overflow);
                return instanceIndex;
            }
            tests += 1u;
            stack[stackIndex++] = second;
        }
    }
    return instanceIndex;
}

float3 sampleTexture(device float* texels, GPUTexture tex, float2 uv) {
    if (tex.width <= 0 || tex.height <= 0) {
        return float3(0.0);
    }
    uv = fract(uv);
    int x = int(uv.x * float(tex.width));
    int y = int(uv.y * float(tex.height));
    if (x < 0 || y < 0 || x >= tex.width || y >= tex.height) {
        return float3(0.0);
    }
    int index = tex.offset + (y * tex.width + x) * 3;
    return float3(texels[index], texels[index + 1], texels[index + 2]);
}

float3 rotateY(float3 direction, float angle) {
    float halfAngle = angle * 0.5;
    float4 q = float4(0.0, sin(halfAngle), 0.0, cos(halfAngle));
    float3 axis = q.xyz;
    return 2.0 * cross(axis, direction * q.w + cross(axis, direction)) + direction;
}

float3 environmentRadiance(device float* texels, GPUTexture env, float3 direction) {
    if (env.width <= 0) {
        return float3(0.0);
    }
    float3 rotated = normalize(rotateY(direction, -kPi));
    float uCoord = float(env.width) * (atan2(rotated.z, rotated.x) * (1.0 / (2.0 * kPi)) + 0.5);
    float vCoord = float(env.height) * acos(rotated.y) * (1.0 / kPi);
    uint u = uint(uCoord);
    uint v = uint(vCoord);
    uint index = u + v * uint(env.width);
    uint last = uint(env.width * env.height) - 1u;
    if (index > last) {
        index = last;
    }
    int texel = env.offset + int(index) * 3;
    return float3(texels[texel], texels[texel + 1], texels[texel + 2]);
}

float3 pixarBasisSample(float3 local, float3 normal) {
    float sign_ = normal.z >= 0.0 ? 1.0 : -1.0;
    float a = -1.0 / (sign_ + normal.z);
    float b = normal.x * normal.y * a;
    float3 tangent = float3(1.0 + sign_ * normal.x * normal.x * a, sign_ * b, -sign_ * normal.x);
    float3 bitangent = float3(b, sign_ + normal.y * normal.y * a, -normal.y);
    tangent = normalize(tangent);
    bitangent = normalize(bitangent);
    return normalize(tangent * local.x + bitangent * local.y + normal * local.z);
}

float3 sampleCosine(float2 xi, float3 normal) {
    float cosTheta = sqrt(1.0 - xi.x);
    float sinTheta = sqrt(1.0 - cosTheta * cosTheta);
    float phi = xi.y * 2.0 * kPi;
    float3 local = normalize(float3(cos(phi) * sinTheta, sin(phi) * sinTheta, cosTheta));
    return pixarBasisSample(local, normal);
}

float3 sampleGgx(float2 xi, float3 normal, float alpha) {
    float cosTheta = sqrt((1.0 - xi.x) / (1.0 + (alpha * alpha - 1.0) * xi.x));
    float sinTheta = sqrt(1.0 - cosTheta * cosTheta);
    float phi = xi.y * 2.0 * kPi;
    float3 local = normalize(float3(cos(phi) * sinTheta, sin(phi) * sinTheta, cosTheta));
    return pixarBasisSample(local, normal);
}

float clampedDot(float3 a, float3 b) {
    return max(dot(a, b), 1e-5);
}

float3 tonemapColor(float3 color) {
    float3 edge0 = float3(-0.75);
    float3 edge1 = float3(1.45);
    float3 t = saturate((color - edge0) / (edge1 - edge0));
    float3 graded = color * (t * t * (3.0 - 2.0 * t));
    float3 x = 0.275 * graded;
    float3 mapped = clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), 0.0, 1.0);
    return pow(mapped, float3(1.0 / 2.2));
}

uint shadeHit(thread Ray& ray,
              thread HitRec& hit,
              thread float3& throughput,
              thread uint& rng,
              uint bounce,
              uint bounceCount,
              device GPUInstance* instances,
              device ITri* itris,
              device STri* stris,
              device GPUMaterial* materials,
              device GPUTexture* textures,
              device float* texels) {
    if (hit.instance < 0) {
        throughput *= environmentRadiance(texels, textures[0], ray.direction);
        return 1u;
    }
    GPUInstance inst = instances[hit.instance];
    uint triIndex = inst.triOffset + uint(hit.primitive);
    STri shade = stris[triIndex];
    float3 point = ray.origin + ray.direction * ray.t;
    float weight = 1.0 - (hit.u + hit.v);
    float3 normal = weight * shade.n0.xyz + hit.u * shade.n1.xyz + hit.v * shade.n2.xyz;
    float4x4 normalMatrix = float4x4(inst.n0, inst.n1, inst.n2, inst.n3);
    normal = normalize((normalMatrix * float4(normal, 0.0)).xyz);
    if (dot(ray.direction, normal) > 0.0) {
        normal = -normal;
    }
    float2 uv = weight * shade.uv0.xy + hit.u * shade.uv1.xy + hit.v * shade.uv2.xy;
    GPUMaterial material = materials[inst.material];
    float3 albedo = material.albedo.xyz;
    float3 emissive = material.emissive.xyz;
    if (material.albedoTex >= 0) {
        albedo *= sampleTexture(texels, textures[material.albedoTex], uv);
    }
    if (material.emissiveTex >= 0) {
        emissive *= sampleTexture(texels, textures[material.emissiveTex], uv);
    }
    float3 view = -ray.direction;
    float2 xi = randomVec2(rng);
    float3 sampleDir;
    float3 lobe;
    if (material.metalness == 0.0) {
        sampleDir = sampleCosine(xi, normal);
        lobe = albedo;
    } else {
        float3 halfv = sampleGgx(xi, normal, material.roughness);
        sampleDir = normalize(reflect(-view, halfv));
        float nDotL = clampedDot(normal, sampleDir);
        float nDotV = clampedDot(normal, view);
        float nDotH = clampedDot(normal, halfv);
        float vDotH = clampedDot(view, halfv);
        float3 f0 = mix(material.f0.xyz, albedo, material.metalness);
        float3 fresnel = f0 + (1.0 - f0) * pow(1.0 - vDotH, 5.0);
        float k = material.roughness * 0.5;
        float g = (nDotV / (nDotV * (1.0 - k) + k)) * (nDotL / (nDotL * (1.0 - k) + k));
        lobe = (fresnel * g * vDotH) / (nDotV * nDotH);
    }
    throughput *= lobe + emissive;
    if (bounce + 1u >= bounceCount) {
        return 2u;
    }
    ray.origin = point + 1e-4 * normal;
    ray.direction = sampleDir;
    ray.invDirection = 1.0 / sampleDir;
    ray.t = kMiss;
    return 0u;
}

Ray loadRay(RayRec stored) {
    Ray ray;
    ray.origin = float3(stored.origin);
    ray.direction = float3(stored.direction);
    ray.invDirection = 1.0 / ray.direction;
    ray.t = kMiss;
    return ray;
}

void storeRay(Ray ray, device RayRec& stored) {
    stored.origin = packed_float3(ray.origin);
    stored.direction = packed_float3(ray.direction);
}

uint pixelOf(uint tid, constant StageParams& stage, device uint* ids, device uint* count) {
    if (stage.queued != 0u) {
        if (tid >= *count) {
            return 0xffffffffu;
        }
        return ids[tid];
    }
    if (tid >= stage.pixelCount) {
        return 0xffffffffu;
    }
    return tid;
}

kernel void renderPixels(uint2 tid [[thread_position_in_grid]],
                         constant CameraParams& camera [[buffer(0)]],
                         device float* image [[buffer(1)]],
                         device ITri* itris [[buffer(2)]],
                         device STri* stris [[buffer(3)]],
                         device Node* blas [[buffer(4)]],
                         device Node* tlas [[buffer(5)]],
                         device GPUInstance* instances [[buffer(6)]],
                         device GPUMaterial* materials [[buffer(7)]],
                         device GPUTexture* textures [[buffer(8)]],
                         device float* texels [[buffer(9)]],
                         device atomic_uint* overflow [[buffer(10)]]) {
    if (tid.x >= camera.width || tid.y >= camera.height) {
        return;
    }
    uint index = tid.y * camera.width + tid.x;
    if (camera.heatmap != 0u) {
        Ray ray = primaryRay(camera, float2(tid.x, tid.y));
        HitRec hit = missHit();
        uint tests = 0u;
        intersectScene(ray, tlas, instances, blas, itris, hit, tests, overflow);
        float count = float(tests);
        image[index * 3u + 0u] = count;
        image[index * 3u + 1u] = count;
        image[index * 3u + 2u] = count;
        return;
    }
    uint rng = 1031u + index;
    float3 color = float3(0.0);
    uint sampleCount = max(camera.sampleCount, 1u);
    for (uint sample = 0u; sample < sampleCount; ++sample) {
        float2 frag = float2(tid.x, tid.y);
        if (sampleCount > 1u) {
            float2 jitter = randomVec2(rng);
            frag += 0.5 * (2.0 * jitter - 1.0);
        }
        Ray ray;
        if (camera.lensOn != 0u) {
            float2 pupil = randomVec2(rng);
            ray = lensRay(camera, frag, pupil);
        } else {
            ray = primaryRay(camera, frag);
        }
        float3 throughput = float3(1.0);
        uint bounceCount = max(camera.bounces, 1u);
        for (uint bounce = 0u; bounce < bounceCount; ++bounce) {
            ray.invDirection = 1.0 / ray.direction;
            ray.t = kMiss;
            HitRec hit = missHit();
            uint tests = 0u;
            intersectScene(ray, tlas, instances, blas, itris, hit, tests, overflow);
            uint reason = shadeHit(ray, hit, throughput, rng, bounce, bounceCount, instances, itris, stris, materials, textures, texels);
            if (reason != 0u) {
                break;
            }
        }
        color += throughput;
    }
    color = tonemapColor(color / float(sampleCount));
    image[index * 3u + 0u] = color.x;
    image[index * 3u + 1u] = color.y;
    image[index * 3u + 2u] = color.z;
}

kernel void initPaths(uint tid [[thread_position_in_grid]],
                      device Path* paths [[buffer(0)]],
                      constant StageParams& stage [[buffer(1)]]) {
    if (tid >= stage.pixelCount) {
        return;
    }
    paths[tid].rng = 1031u + tid;
    paths[tid].state = kIdle;
    paths[tid].throughput = packed_float3(0.0);
    paths[tid].sum = packed_float3(0.0);
}

kernel void generateRays(uint tid [[thread_position_in_grid]],
                         device Path* paths [[buffer(0)]],
                         device RayRec* rays [[buffer(1)]],
                         constant CameraParams& camera [[buffer(2)]],
                         constant StageParams& stage [[buffer(3)]]) {
    if (tid >= stage.pixelCount) {
        return;
    }
    uint x = tid % stage.width;
    uint y = tid / stage.width;
    uint rng = paths[tid].rng;
    float2 frag = float2(x, y);
    if (stage.heatmap == 0u && stage.sampleCount > 1u) {
        float2 jitter = randomVec2(rng);
        frag += 0.5 * (2.0 * jitter - 1.0);
    }
    Ray ray;
    if (stage.heatmap == 0u && stage.lensOn != 0u) {
        float2 pupil = randomVec2(rng);
        ray = lensRay(camera, frag, pupil);
    } else {
        ray = primaryRay(camera, frag);
    }
    paths[tid].rng = rng;
    paths[tid].throughput = packed_float3(1.0);
    paths[tid].state = kActive;
    storeRay(ray, rays[tid]);
}

kernel void intersectSoftware(uint tid [[thread_position_in_grid]],
                              device Path* paths [[buffer(0)]],
                              device RayRec* rays [[buffer(1)]],
                              device HitRec* hits [[buffer(2)]],
                              device uint* testCounts [[buffer(3)]],
                              device uint* ids [[buffer(4)]],
                              device uint* count [[buffer(5)]],
                              device Node* blas [[buffer(6)]],
                              device Node* tlas [[buffer(7)]],
                              device GPUInstance* instances [[buffer(8)]],
                              device ITri* itris [[buffer(9)]],
                              device atomic_uint* overflow [[buffer(10)]],
                              constant StageParams& stage [[buffer(11)]]) {
    uint pixel = pixelOf(tid, stage, ids, count);
    if (pixel == 0xffffffffu || paths[pixel].state != kActive) {
        return;
    }
    Ray ray = loadRay(rays[pixel]);
    HitRec hit = missHit();
    uint tests = 0u;
    intersectScene(ray, tlas, instances, blas, itris, hit, tests, overflow);
    hits[pixel] = hit;
    if (stage.heatmap != 0u) {
        testCounts[pixel] = tests;
    }
}

kernel void shadePaths(uint tid [[thread_position_in_grid]],
                       device Path* paths [[buffer(0)]],
                       device RayRec* rays [[buffer(1)]],
                       device HitRec* hits [[buffer(2)]],
                       device uint* ids [[buffer(3)]],
                       device uint* count [[buffer(4)]],
                       device GPUInstance* instances [[buffer(5)]],
                       device ITri* itris [[buffer(6)]],
                       device STri* stris [[buffer(7)]],
                       device GPUMaterial* materials [[buffer(8)]],
                       device GPUTexture* textures [[buffer(9)]],
                       device float* texels [[buffer(10)]],
                       constant StageParams& stage [[buffer(11)]]) {
    uint pixel = pixelOf(tid, stage, ids, count);
    if (pixel == 0xffffffffu || paths[pixel].state != kActive) {
        return;
    }
    Ray ray = loadRay(rays[pixel]);
    HitRec hit = hits[pixel];
    float3 throughput = float3(paths[pixel].throughput);
    uint rng = paths[pixel].rng;
    ray.t = hit.instance < 0 ? kMiss : hit.t;
    uint reason = shadeHit(ray, hit, throughput, rng, stage.bounce, stage.bounceCount, instances, itris, stris, materials, textures, texels);
    paths[pixel].rng = rng;
    paths[pixel].throughput = packed_float3(throughput);
    if (reason == 0u) {
        storeRay(ray, rays[pixel]);
        paths[pixel].state = kActive;
    } else {
        paths[pixel].state = kPending;
    }
}

kernel void finishPaths(uint tid [[thread_position_in_grid]],
                        device Path* paths [[buffer(0)]],
                        device uint* ids [[buffer(1)]],
                        device uint* count [[buffer(2)]],
                        device atomic_uint* completions [[buffer(3)]],
                        constant StageParams& stage [[buffer(4)]]) {
    uint pixel = pixelOf(tid, stage, ids, count);
    if (pixel == 0xffffffffu || paths[pixel].state != kPending) {
        return;
    }
    float3 sum = float3(paths[pixel].sum) + float3(paths[pixel].throughput);
    paths[pixel].sum = packed_float3(sum);
    paths[pixel].state = kIdle;
    if (stage.countFinish != 0u) {
        atomic_fetch_add_explicit(completions, 1u, memory_order_relaxed);
    }
}

kernel void resolveImage(uint tid [[thread_position_in_grid]],
                         device Path* paths [[buffer(0)]],
                         device float* image [[buffer(1)]],
                         constant StageParams& stage [[buffer(2)]]) {
    if (tid >= stage.pixelCount) {
        return;
    }
    float3 color = float3(paths[tid].sum) / float(max(stage.sampleCount, 1u));
    color = tonemapColor(color);
    image[tid * 3u + 0u] = color.x;
    image[tid * 3u + 1u] = color.y;
    image[tid * 3u + 2u] = color.z;
}

kernel void writeCounts(uint tid [[thread_position_in_grid]],
                        device uint* testCounts [[buffer(0)]],
                        device float* image [[buffer(1)]],
                        constant StageParams& stage [[buffer(2)]]) {
    if (tid >= stage.pixelCount) {
        return;
    }
    float count = float(testCounts[tid]);
    image[tid * 3u + 0u] = count;
    image[tid * 3u + 1u] = count;
    image[tid * 3u + 2u] = count;
}

kernel void activeFlags(uint tid [[thread_position_in_grid]],
                        device Path* paths [[buffer(0)]],
                        device uint* flags [[buffer(1)]],
                        constant StageParams& stage [[buffer(2)]]) {
    if (tid >= stage.pixelCount) {
        return;
    }
    flags[tid] = paths[tid].state == kActive ? 1u : 0u;
}

kernel void scanBlock(uint tid [[thread_position_in_grid]],
                      uint lane [[thread_index_in_threadgroup]],
                      uint tgid [[threadgroup_position_in_grid]],
                      device uint* values [[buffer(0)]],
                      device uint* exclusive [[buffer(1)]],
                      device uint* blockSums [[buffer(2)]],
                      constant StageParams& stage [[buffer(3)]]) {
    threadgroup uint sharedMem[256];
    uint n = stage.pixelCount;
    uint value = tid < n ? values[tid] : 0u;
    sharedMem[lane] = value;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint offset = 1u; offset < kScan; offset <<= 1u) {
        uint add = 0u;
        if (lane >= offset) {
            add = sharedMem[lane - offset];
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (lane >= offset) {
            sharedMem[lane] += add;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (lane == kScan - 1u) {
        blockSums[tgid] = sharedMem[lane];
    }
    if (tid < n) {
        exclusive[tid] = sharedMem[lane] - value;
    }
}

kernel void addBlockPrefix(uint tid [[thread_position_in_grid]],
                           device uint* exclusive [[buffer(0)]],
                           device uint* parent [[buffer(1)]],
                           constant StageParams& stage [[buffer(2)]]) {
    if (tid >= stage.pixelCount) {
        return;
    }
    exclusive[tid] += parent[tid >> 8u];
}

kernel void writeCount(device uint* exclusive [[buffer(0)]],
                       device uint* values [[buffer(1)]],
                       device uint* count [[buffer(2)]],
                       constant StageParams& stage [[buffer(3)]]) {
    uint n = stage.pixelCount;
    if (n == 0u) {
        *count = 0u;
        return;
    }
    *count = exclusive[n - 1u] + values[n - 1u];
}

kernel void scatterIds(uint tid [[thread_position_in_grid]],
                       device uint* flags [[buffer(0)]],
                       device uint* exclusive [[buffer(1)]],
                       device uint* ids [[buffer(2)]],
                       constant StageParams& stage [[buffer(3)]]) {
    if (tid >= stage.pixelCount || flags[tid] == 0u) {
        return;
    }
    ids[exclusive[tid]] = tid;
}

kernel void classifyKeys(uint tid [[thread_position_in_grid]],
                         device Path* paths [[buffer(0)]],
                         device RayRec* rays [[buffer(1)]],
                         device uint* keys [[buffer(2)]],
                         constant StageParams& stage [[buffer(3)]]) {
    if (tid >= stage.pixelCount) {
        return;
    }
    if (paths[tid].state != kActive) {
        keys[tid] = 8u;
        return;
    }
    float3 direction = float3(rays[tid].direction);
    uint key = (direction.x < 0.0f ? 1u : 0u) | (direction.y < 0.0f ? 2u : 0u) | (direction.z < 0.0f ? 4u : 0u);
    keys[tid] = key;
}

kernel void bucketRanks(uint tid [[thread_position_in_grid]],
                        uint lane [[thread_index_in_threadgroup]],
                        uint tgid [[threadgroup_position_in_grid]],
                        device uint* keys [[buffer(0)]],
                        device uint* ranks [[buffer(1)]],
                        device uint* blockHist [[buffer(2)]],
                        constant StageParams& stage [[buffer(3)]]) {
    threadgroup uint sharedMem[256];
    uint myKey = 8u;
    if (tid < stage.pixelCount) {
        myKey = keys[tid];
    }
    uint myRank = 0u;
    for (uint bucket = 0u; bucket < 8u; ++bucket) {
        sharedMem[lane] = myKey == bucket ? 1u : 0u;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint offset = 1u; offset < kScan; offset <<= 1u) {
            uint add = 0u;
            if (lane >= offset) {
                add = sharedMem[lane - offset];
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
            if (lane >= offset) {
                sharedMem[lane] += add;
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
        }
        if (myKey == bucket) {
            myRank = sharedMem[lane] - 1u;
        }
        if (lane == kScan - 1u) {
            blockHist[tgid * 8u + bucket] = sharedMem[lane];
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (tid < stage.pixelCount) {
        ranks[tid] = myRank;
    }
}

kernel void gatherColumn(uint tid [[thread_position_in_grid]],
                         device uint* blockHist [[buffer(0)]],
                         device uint* column [[buffer(1)]],
                         constant StageParams& stage [[buffer(2)]]) {
    if (tid >= stage.pixelCount) {
        return;
    }
    column[tid] = blockHist[tid * 8u + stage.bounce];
}

kernel void storePrefix(uint tid [[thread_position_in_grid]],
                        device uint* exclusive [[buffer(0)]],
                        device uint* prefix [[buffer(1)]],
                        constant StageParams& stage [[buffer(2)]]) {
    if (tid >= stage.pixelCount) {
        return;
    }
    prefix[stage.bounce * stage.width + tid] = exclusive[tid];
}

kernel void bucketTotals(device uint* column [[buffer(0)]],
                         device uint* exclusive [[buffer(1)]],
                         device uint* totals [[buffer(2)]],
                         constant StageParams& stage [[buffer(3)]]) {
    uint n = stage.pixelCount;
    if (n == 0u) {
        totals[stage.bounce] = 0u;
        return;
    }
    totals[stage.bounce] = exclusive[n - 1u] + column[n - 1u];
}

kernel void scatterBuckets(uint tid [[thread_position_in_grid]],
                           device uint* keys [[buffer(0)]],
                           device uint* ranks [[buffer(1)]],
                           device uint* prefix [[buffer(2)]],
                           device uint* bucketBase [[buffer(3)]],
                           device uint* ids [[buffer(4)]],
                           constant StageParams& stage [[buffer(5)]]) {
    if (tid >= stage.pixelCount) {
        return;
    }
    uint key = keys[tid];
    if (key >= 8u) {
        return;
    }
    uint block = tid >> 8u;
    uint blocks = (stage.pixelCount + kScan - 1u) >> 8u;
    uint pos = bucketBase[key] + prefix[key * blocks + block] + ranks[tid];
    ids[pos] = tid;
}

kernel void reverseIds(uint tid [[thread_position_in_grid]],
                       device uint* ids [[buffer(0)]],
                       device uint* count [[buffer(1)]]) {
    uint n = *count;
    if (tid >= n / 2u) {
        return;
    }
    uint other = n - 1u - tid;
    uint tmp = ids[tid];
    ids[tid] = ids[other];
    ids[other] = tmp;
}

kernel void intersectExplicit(uint tid [[thread_position_in_grid]],
                              device RayRec* rays [[buffer(0)]],
                              device HitRec* hits [[buffer(1)]],
                              device Node* blas [[buffer(2)]],
                              device Node* tlas [[buffer(3)]],
                              device GPUInstance* instances [[buffer(4)]],
                              device ITri* itris [[buffer(5)]],
                              device atomic_uint* overflow [[buffer(6)]],
                              constant StageParams& stage [[buffer(7)]]) {
    if (tid >= stage.pixelCount) {
        return;
    }
    Ray ray = loadRay(rays[tid]);
    HitRec hit = missHit();
    uint tests = 0u;
    intersectScene(ray, tlas, instances, blas, itris, hit, tests, overflow);
    hits[tid] = hit;
}

HitRec hardwareHit(float3 origin, float3 direction, instance_acceleration_structure accel) {
    intersector<instancing, triangle_data, world_space_data> intersector;
    intersector.assume_geometry_type(geometry_type::triangle);
    intersector.force_opacity(forced_opacity::opaque);
    intersector.accept_any_intersection(false);
    ray query(origin, direction, 0.0f, kMiss);
    intersection_result<instancing, triangle_data, world_space_data> intersection = intersector.intersect(query, accel);
    HitRec hit = missHit();
    if (intersection.type == intersection_type::triangle) {
        hit.t = intersection.distance;
        hit.u = intersection.triangle_barycentric_coord.x;
        hit.v = intersection.triangle_barycentric_coord.y;
        hit.primitive = int(intersection.primitive_id);
        hit.instance = int(intersection.instance_id);
    }
    return hit;
}

kernel void intersectHardware(uint tid [[thread_position_in_grid]],
                              device Path* paths [[buffer(0)]],
                              device RayRec* rays [[buffer(1)]],
                              device HitRec* hits [[buffer(2)]],
                              device uint* ids [[buffer(3)]],
                              device uint* count [[buffer(4)]],
                              constant StageParams& stage [[buffer(5)]],
                              instance_acceleration_structure accel [[buffer(6)]]) {
    uint pixel = pixelOf(tid, stage, ids, count);
    if (pixel == 0xffffffffu || paths[pixel].state != kActive) {
        return;
    }
    Ray ray = loadRay(rays[pixel]);
    hits[pixel] = hardwareHit(ray.origin, ray.direction, accel);
}

kernel void intersectHardwareExplicit(uint tid [[thread_position_in_grid]],
                                      device RayRec* rays [[buffer(0)]],
                                      device HitRec* hits [[buffer(1)]],
                                      constant StageParams& stage [[buffer(2)]],
                                      instance_acceleration_structure accel [[buffer(3)]]) {
    if (tid >= stage.pixelCount) {
        return;
    }
    Ray ray = loadRay(rays[tid]);
    hits[tid] = hardwareHit(ray.origin, ray.direction, accel);
}

kernel void captureWitness(uint tid [[thread_position_in_grid]],
                           device uint* pixels [[buffer(0)]],
                           device Witness* events [[buffer(1)]],
                           device uint* counts [[buffer(2)]],
                           constant CameraParams& camera [[buffer(3)]],
                           constant StageParams& stage [[buffer(4)]],
                           device ITri* itris [[buffer(5)]],
                           device STri* stris [[buffer(6)]],
                           device Node* blas [[buffer(7)]],
                           device Node* tlas [[buffer(8)]],
                           device GPUInstance* instances [[buffer(9)]],
                           device GPUMaterial* materials [[buffer(10)]],
                           device GPUTexture* textures [[buffer(11)]],
                           device float* texels [[buffer(12)]],
                           device atomic_uint* overflow [[buffer(13)]]) {
    if (tid >= stage.pixelCount) {
        return;
    }
    uint pixel = pixels[tid];
    uint x = pixel % camera.width;
    uint y = pixel / camera.width;
    uint rng = 1031u + pixel;
    float3 sum = float3(0.0);
    uint written = 0u;
    uint sampleCount = max(stage.sampleCount, 1u);
    uint bounceCount = max(stage.bounceCount, 1u);
    uint capacity = sampleCount * bounceCount;
    for (uint sample = 0u; sample < sampleCount; ++sample) {
        float2 frag = float2(x, y);
        if (sampleCount > 1u) {
            float2 jitter = randomVec2(rng);
            frag += 0.5 * (2.0 * jitter - 1.0);
        }
        Ray ray;
        if (stage.lensOn != 0u) {
            float2 pupil = randomVec2(rng);
            ray = lensRay(camera, frag, pupil);
        } else {
            ray = primaryRay(camera, frag);
        }
        float3 throughput = float3(1.0);
        for (uint bounce = 0u; bounce < bounceCount; ++bounce) {
            uint rngBefore = rng;
            ray.invDirection = 1.0 / ray.direction;
            ray.t = kMiss;
            HitRec hit = missHit();
            uint tests = 0u;
            intersectScene(ray, tlas, instances, blas, itris, hit, tests, overflow);
            float3 origin = ray.origin;
            float3 direction = ray.direction;
            uint reason = shadeHit(ray, hit, throughput, rng, bounce, bounceCount, instances, itris, stris, materials, textures, texels);
            if (reason != 0u) {
                sum += throughput;
            }
            if (written < capacity) {
                Witness event;
                event.pixel = pixel;
                event.sample = sample;
                event.bounce = bounce;
                event.rngBefore = rngBefore;
                event.rngAfter = rng;
                event.originX = origin.x;
                event.originY = origin.y;
                event.originZ = origin.z;
                event.directionX = direction.x;
                event.directionY = direction.y;
                event.directionZ = direction.z;
                event.hit = hit.instance >= 0 ? 1 : 0;
                event.instance = hit.instance;
                event.primitive = hit.primitive;
                event.t = hit.t;
                event.u = hit.u;
                event.v = hit.v;
                event.throughputX = throughput.x;
                event.throughputY = throughput.y;
                event.throughputZ = throughput.z;
                event.exitReason = reason;
                event.sumX = sum.x;
                event.sumY = sum.y;
                event.sumZ = sum.z;
                events[tid * capacity + written] = event;
                written += 1u;
            }
            if (reason != 0u) {
                break;
            }
        }
    }
    counts[tid] = written;
}

kernel void reportLayout(device uint* out [[buffer(0)]]) {
    out[0] = uint(sizeof(Node));
    out[1] = uint(sizeof(ITri));
    out[2] = uint(sizeof(STri));
    out[3] = uint(sizeof(RayRec));
    out[4] = uint(sizeof(HitRec));
    out[5] = uint(sizeof(Path));
    out[6] = uint(sizeof(Witness));
    out[7] = uint(sizeof(GPUInstance));
}

kernel void echoNode(device Node* nodes [[buffer(0)]], device uint* out [[buffer(1)]]) { out[0] = nodes[1].count; }
kernel void echoITri(device ITri* tris [[buffer(0)]], device float* out [[buffer(1)]]) { out[0] = tris[1].v2.w; }
kernel void echoSTri(device STri* tris [[buffer(0)]], device float* out [[buffer(1)]]) { out[0] = tris[1].uv2.w; }
kernel void echoRay(device RayRec* rays [[buffer(0)]], device float* out [[buffer(1)]]) { out[0] = rays[1].direction.z; }
kernel void echoHit(device HitRec* hits [[buffer(0)]], device int* out [[buffer(1)]]) { out[0] = hits[1].instance; }

kernel void generateExplicit(uint tid [[thread_position_in_grid]],
                             device float* frags [[buffer(0)]],
                             device RayRec* rays [[buffer(1)]],
                             constant CameraParams& camera [[buffer(2)]],
                             constant StageParams& stage [[buffer(3)]]) {
    if (tid >= stage.pixelCount) {
        return;
    }
    float2 frag = float2(frags[tid * 4u], frags[tid * 4u + 1u]);
    float2 pupil = float2(frags[tid * 4u + 2u], frags[tid * 4u + 3u]);
    Ray ray = stage.lensOn != 0u ? lensRay(camera, frag, pupil) : primaryRay(camera, frag);
    storeRay(ray, rays[tid]);
}
