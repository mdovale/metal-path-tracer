#include <metal_stdlib>
using namespace metal;

constant float kMiss = 3.402823466e+38f;
constant float kPi = 3.14159265358979323846f;

struct Uniforms {
    uint width;
    uint height;
    uint samples;
    uint bounces;
    float4 camPos;
    float4 camTarget;
    float4 camUp;
    float fov;
    uint heatmap;
    uint seed;
    uint pad0;
};

struct Tri {
    float4 v0;
    float4 v1;
    float4 v2;
    float4 n0;
    float4 n1;
    float4 n2;
    float4 uv0;
    float4 uv1;
    float4 uv2;
};

struct Node {
    float4 bmin;
    float4 bmax;
    uint leftFirst;
    uint count;
    uint pad0;
    uint pad1;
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

struct Ray {
    float3 origin;
    float3 direction;
    float3 invDirection;
    float t;
};

struct Hit {
    float2 bary;
    int index;
    int instance;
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

float3 rayDirection(float2 resolution, float fovDegrees, float2 frag) {
    float2 xy = frag - 0.5 * resolution;
    float z = (0.5 * resolution.y) / tan(0.5 * fovDegrees * kPi / 180.0);
    return normalize(float3(xy, -z));
}

float3x3 viewMatrix(float3 camera, float3 at, float3 up) {
    float3 forward = normalize(at - camera);
    float3 right = normalize(cross(forward, up));
    float3 camUp = cross(right, forward);
    return float3x3(right, camUp, -forward);
}

Ray primaryRay(constant Uniforms& u, float2 frag) {
    float3 local = rayDirection(float2(u.width, u.height), u.fov, frag);
    float3 direction = normalize(viewMatrix(u.camPos.xyz, u.camTarget.xyz, u.camUp.xyz) * local);
    Ray ray;
    ray.origin = u.camPos.xyz;
    ray.direction = direction;
    ray.invDirection = 1.0 / direction;
    ray.t = kMiss;
    return ray;
}

float intersectTri(thread Ray& ray, Tri tri, thread float2& bary) {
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

void intersectBvh(thread Ray& ray,
                  device Node* nodes,
                  uint nodeOffset,
                  device Tri* tris,
                  uint triOffset,
                  thread Hit& hit,
                  thread uint& tests) {
    Node node = nodes[nodeOffset];
    uint stack[32];
    uint stackIndex = 0;
    while (true) {
        if (node.count > 0u) {
            for (uint i = 0u; i < node.count; ++i) {
                uint index = node.leftFirst + i;
                float2 bary = float2(0.0);
                float distance = intersectTri(ray, tris[triOffset + index], bary);
                if (distance < ray.t) {
                    ray.t = distance;
                    hit.bary = bary;
                    hit.index = int(index);
                }
            }
            if (stackIndex == 0u) {
                break;
            }
            node = nodes[nodeOffset + stack[--stackIndex]];
            continue;
        }
        uint first = node.leftFirst;
        uint second = first + 1u;
        float distFirst = slab(ray, nodes[nodeOffset + first].bmin.xyz, nodes[nodeOffset + first].bmax.xyz);
        float distSecond = slab(ray, nodes[nodeOffset + second].bmin.xyz, nodes[nodeOffset + second].bmax.xyz);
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
            node = nodes[nodeOffset + stack[--stackIndex]];
            continue;
        }
        node = nodes[nodeOffset + first];
        tests += 1u;
        if (distSecond != kMiss) {
            tests += 1u;
            stack[stackIndex++] = second;
        }
    }
}

int intersectScene(thread Ray& ray,
                   device Node* tlas,
                   device GPUInstance* instances,
                   device Node* blas,
                   device Tri* tris,
                   thread Hit& hit,
                   thread uint& tests) {
    Node node = tlas[0];
    uint stack[32];
    uint stackIndex = 0;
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
                intersectBvh(local, blas, inst.nodeOffset, tris, inst.triOffset, hit, tests);
                ray.t = local.t;
                if (ray.t < closest) {
                    closest = ray.t;
                    instanceIndex = int(index);
                    hit.instance = instanceIndex;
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
        float distFirst = slab(ray, tlas[first].bmin.xyz, tlas[first].bmax.xyz);
        float distSecond = slab(ray, tlas[second].bmin.xyz, tlas[second].bmax.xyz);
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

float3 traceRadiance(Ray ray,
                     constant Uniforms& u,
                     device Node* tlas,
                     device GPUInstance* instances,
                     device Node* blas,
                     device Tri* tris,
                     device GPUMaterial* materials,
                     device GPUTexture* textures,
                     device float* texels,
                     thread uint& rng) {
    float3 throughput = float3(1.0);
    uint bounceCount = u.bounces;
    for (uint bounce = 0u; bounce < bounceCount; ++bounce) {
        Hit hit;
        hit.index = -1;
        hit.instance = -1;
        uint tests = 0u;
        int instanceIndex = intersectScene(ray, tlas, instances, blas, tris, hit, tests);
        if (instanceIndex < 0) {
            throughput *= environmentRadiance(texels, textures[0], ray.direction);
            break;
        }
        GPUInstance inst = instances[instanceIndex];
        Tri tri = tris[inst.triOffset + uint(hit.index)];
        float3 point = ray.origin + ray.direction * ray.t;
        float weight = 1.0 - (hit.bary.x + hit.bary.y);
        float3 normal = weight * tri.n0.xyz + hit.bary.x * tri.n1.xyz + hit.bary.y * tri.n2.xyz;
        float4x4 normalMatrix = float4x4(inst.n0, inst.n1, inst.n2, inst.n3);
        normal = normalize((normalMatrix * float4(normal, 0.0)).xyz);
        if (dot(ray.direction, normal) > 0.0) {
            normal = -normal;
        }
        float2 uv = weight * tri.uv0.xy + hit.bary.x * tri.uv1.xy + hit.bary.y * tri.uv2.xy;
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
        ray.origin = point + 1e-4 * normal;
        ray.direction = sampleDir;
        ray.invDirection = 1.0 / sampleDir;
        ray.t = kMiss;
    }
    return throughput;
}

kernel void renderPixels(uint2 tid [[thread_position_in_grid]],
                         constant Uniforms& uniforms [[buffer(0)]],
                         device float* image [[buffer(1)]],
                         device Tri* tris [[buffer(2)]],
                         device Node* blas [[buffer(3)]],
                         device Node* tlas [[buffer(4)]],
                         device GPUInstance* instances [[buffer(5)]],
                         device GPUMaterial* materials [[buffer(6)]],
                         device GPUTexture* textures [[buffer(7)]],
                         device float* texels [[buffer(8)]]) {
    if (tid.x >= uniforms.width || tid.y >= uniforms.height) {
        return;
    }
    uint index = tid.y * uniforms.width + tid.x;
    if (uniforms.heatmap != 0u) {
        Ray ray = primaryRay(uniforms, float2(tid.x, tid.y));
        Hit hit;
        uint tests = 0u;
        intersectScene(ray, tlas, instances, blas, tris, hit, tests);
        float count = float(tests);
        image[index * 3u + 0u] = count;
        image[index * 3u + 1u] = count;
        image[index * 3u + 2u] = count;
        return;
    }
    uint rng = uniforms.seed + index;
    float3 color = float3(0.0);
    uint sampleCount = max(uniforms.samples, 1u);
    for (uint sample = 0u; sample < sampleCount; ++sample) {
        float2 frag = float2(tid.x, tid.y);
        if (sampleCount > 1u) {
            float2 jitter = randomVec2(rng);
            frag += 0.5 * (2.0 * jitter - 1.0);
        }
        Ray ray = primaryRay(uniforms, frag);
        color += traceRadiance(ray, uniforms, tlas, instances, blas, tris, materials, textures, texels, rng);
    }
    color = tonemapColor(color / float(sampleCount));
    image[index * 3u + 0u] = color.x;
    image[index * 3u + 1u] = color.y;
    image[index * 3u + 2u] = color.z;
}
