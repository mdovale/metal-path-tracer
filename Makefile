GLM_PREFIX := $(shell brew --prefix glm)
CXX := clang++
CXXFLAGS := -std=c++17 -O2 -Wall -Wextra -Wpedantic -Isrc -Ivendor -I$(GLM_PREFIX)/include
OBJCXXFLAGS := $(CXXFLAGS) -fobjc-arc -framework Metal -framework Foundation

CORE := src/scene.cpp src/bvh.cpp src/load.cpp src/image.cpp src/triangle.cpp src/camera.cpp src/shade.cpp src/render.cpp
HDRS := src/bvh.hpp src/bmp.hpp src/brdf.hpp src/camera.hpp src/color.hpp src/image.hpp src/load.hpp src/metal_host.hpp src/rng.hpp src/scene.hpp src/shade.hpp src/tonemap.hpp src/triangle.hpp

.PHONY: all test clean

all: PathTracer tests/test_bmp tests/test_camera tests/test_shade tests/test_brdf tests/test_load tests/test_bvh tests/test_tonemap tests/test_scene

trace.metallib: shaders/trace.metal
	mkdir -p build
	xcrun -sdk macosx metal -c shaders/trace.metal -o build/trace.air
	xcrun -sdk macosx metallib build/trace.air -o trace.metallib

PathTracer: src/main.cpp src/metal_host.mm $(CORE) src/bmp.cpp $(HDRS) trace.metallib
	$(CXX) $(OBJCXXFLAGS) -o $@ src/main.cpp src/metal_host.mm $(CORE) src/bmp.cpp

tests/test_bmp: tests/test_bmp.cpp src/image.cpp src/bmp.cpp src/image.hpp src/bmp.hpp
	$(CXX) $(CXXFLAGS) -o $@ tests/test_bmp.cpp src/image.cpp src/bmp.cpp

tests/test_camera: tests/test_camera.cpp src/camera.cpp src/camera.hpp
	$(CXX) $(CXXFLAGS) -o $@ tests/test_camera.cpp src/camera.cpp

tests/test_shade: tests/test_shade.cpp src/triangle.cpp src/shade.cpp src/image.cpp src/bmp.cpp src/camera.cpp src/camera.hpp src/triangle.hpp
	$(CXX) $(CXXFLAGS) -o $@ tests/test_shade.cpp src/triangle.cpp src/shade.cpp src/image.cpp src/bmp.cpp src/camera.cpp

tests/test_brdf: tests/test_brdf.cpp src/triangle.cpp src/shade.cpp src/image.cpp src/bmp.cpp src/camera.cpp src/camera.hpp src/triangle.hpp
	$(CXX) $(CXXFLAGS) -o $@ tests/test_brdf.cpp src/triangle.cpp src/shade.cpp src/image.cpp src/bmp.cpp src/camera.cpp

tests/test_load: tests/test_load.cpp src/load.cpp src/image.cpp src/load.hpp src/image.hpp
	$(CXX) $(CXXFLAGS) -o $@ tests/test_load.cpp src/load.cpp src/image.cpp

tests/test_bvh: tests/test_bvh.cpp $(CORE) $(HDRS)
	$(CXX) $(CXXFLAGS) -o $@ tests/test_bvh.cpp $(CORE)

tests/test_scene: tests/test_scene.cpp $(CORE) $(HDRS)
	$(CXX) $(CXXFLAGS) -o $@ tests/test_scene.cpp $(CORE)

tests/test_tonemap: tests/test_tonemap.cpp src/triangle.cpp src/shade.cpp src/image.cpp src/camera.cpp src/camera.hpp src/triangle.hpp
	$(CXX) $(CXXFLAGS) -o $@ tests/test_tonemap.cpp src/triangle.cpp src/shade.cpp src/image.cpp src/camera.cpp

tests/test_lens: tests/test_lens.cpp tests/measure.cpp src/camera.cpp src/camera.hpp
	$(CXX) $(CXXFLAGS) -o $@ tests/test_lens.cpp tests/measure.cpp src/camera.cpp

test: tests/test_bmp tests/test_camera tests/test_shade tests/test_brdf tests/test_load tests/test_bvh tests/test_tonemap tests/test_scene tests/test_lens
	./tests/test_bmp
	./tests/test_camera
	./tests/test_shade
	./tests/test_brdf
	./tests/test_load
	./tests/test_bvh
	./tests/test_tonemap
	./tests/test_scene
	./tests/test_lens

clean:
	rm -f tests/test_bmp tests/test_camera tests/test_shade tests/test_brdf tests/test_load tests/test_bvh tests/test_tonemap tests/test_scene tests/test_lens PathTracer
