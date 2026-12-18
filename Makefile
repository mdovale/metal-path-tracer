CXX := clang++
CXXFLAGS := -std=c++17 -O2 -Wall -Wextra -Wpedantic -Isrc

.PHONY: all test clean

all: tests/test_bmp

tests/test_bmp: tests/test_bmp.cpp src/image.cpp src/bmp.cpp src/image.hpp src/bmp.hpp
	$(CXX) $(CXXFLAGS) -o $@ tests/test_bmp.cpp src/image.cpp src/bmp.cpp

test: tests/test_bmp
	./tests/test_bmp

clean:
	rm -f tests/test_bmp
