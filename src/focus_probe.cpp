#include "scene.hpp"

#include <iostream>

int main() {
    const Scene scene = makePreset(0);
    glm::vec3 right(0.0f);
    glm::vec3 up(0.0f);
    glm::vec3 forward(0.0f);
    cameraBasis(scene.camera, right, up, forward);
    const int width = 375;
    const int height = 200;
    std::cout << "camera " << scene.camera.position.x << " " << scene.camera.position.y << " " << scene.camera.position.z << "\n";
    std::cout << "forward " << forward.x << " " << forward.y << " " << forward.z << "\n";
    float nearest = 1.0e9f;
    float farthest = 0.0f;
    int nearX = 0;
    int nearY = 0;
    int farX = 0;
    int farY = 0;
    int nearMaterial = -1;
    int farMaterial = -1;
    for (int y = 0; y < height; ++y) {
        for (int x = 0; x < width; ++x) {
            Ray ray = primaryRay(scene.camera, static_cast<float>(width), static_cast<float>(height), static_cast<float>(x), static_cast<float>(y));
            Hit hit;
            std::uint32_t tests = 0;
            const int instance = intersectScene(ray, scene, hit, tests);
            if (instance < 0) {
                continue;
            }
            const float depth = glm::dot(ray.origin + ray.direction * ray.t - scene.camera.position, forward);
            const int material = scene.instances[static_cast<std::size_t>(instance)].material;
            if (depth < nearest) {
                nearest = depth;
                nearX = x * 4;
                nearY = y * 4;
                nearMaterial = material;
            }
            if (depth > farthest) {
                farthest = depth;
                farX = x * 4;
                farY = y * 4;
                farMaterial = material;
            }
        }
    }
    std::cout << "near " << nearX << " " << nearY << " depth " << nearest << " material " << nearMaterial << "\n";
    std::cout << "far " << farX << " " << farY << " depth " << farthest << " material " << farMaterial << "\n";
    for (int y = 0; y < height; y += 8) {
        for (int x = 0; x < width; x += 4) {
            Ray ray = primaryRay(scene.camera, static_cast<float>(width), static_cast<float>(height), static_cast<float>(x), static_cast<float>(y));
            Hit hit;
            std::uint32_t tests = 0;
            const int instance = intersectScene(ray, scene, hit, tests);
            if (instance < 0) {
                std::cout << ".";
                continue;
            }
            const float depth = glm::dot(ray.origin + ray.direction * ray.t - scene.camera.position, forward);
            const int material = scene.instances[static_cast<std::size_t>(instance)].material;
            std::cout << material << ":" << static_cast<int>(depth) << " ";
        }
        std::cout << "\n";
    }
    return 0;
}
