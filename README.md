# metal-path-tracer

A path tracer for Apple Silicon. The host is C++17. Shading and intersection run in a Metal compute kernel. Each mesh has its own BVH, and instances share that mesh through a top-level BVH. The CPU renderer is the reference for intersection and shading.

## Build

The build needs the Xcode Metal tools and [GLM](https://github.com/g-truc/glm).

```
make
./PathTracer
```

`./PathTracer` with no flags is the software Metal pinhole. `./PathTracer -d 1` is the CPU pinhole. The executable writes `output.bmp`. Sample geometry is read from a sibling `path-tracer` checkout:

- `path-tracer/models/bust-of-menelaus.stl`
- `path-tracer/models/viking-room/`
- `path-tracer/environment/evening_road_01_puresky_2k.hdr`

## A lens changes the picture

The question in these three frames is where the focus sits. Same pose, same exposure, 1500×800, 100 samples, 6 bounces, preset 0. The pinhole is the 45° camera. Each lens view uses the same 50 mm focal length and 25 mm aperture, and sets the sensor height to `2 v tan(22.5°)` so the framing matches that pinhole. That is matched framing, not a fixed sensor racked through focus. Scene distances are scaled by `k = 6.695636` mm per scene unit, chosen so the white bust's nearest hit is 1000 mm away. The gold curl is then 1583.17 mm away. The predicted blur on the other detail is 8.89 px in both directions.

| Pinhole | Focus at 1000 mm | Focus at 1583.17 mm |
|---|---|---|
| ![Pinhole view of three busts, both the white shoulder and the gold curl sharp](images/study/pinhole.png) | ![Thin lens focused at 1000 mm, white shoulder sharp and gold curl soft](images/study/near.png) | ![Thin lens focused at 1583 mm, gold curl sharp and white shoulder soft](images/study/far.png) |
| ![Crop of the white bust's near contour, pinhole](images/study/pinhole-near.png) | ![Same near contour, focused](images/study/near-near.png) | ![Same near contour, 8.89 px out of focus](images/study/far-near.png) |
| ![Crop of the farther gold curl, pinhole](images/study/pinhole-far.png) | ![Same curl, 8.89 px out of focus](images/study/near-far.png) | ![Same curl, focused](images/study/far-far.png) |

The near crop is the rectangle (700, 528, 160, 160) and the far crop is (308, 216, 160, 160), bottom-left origin. A small CPU proof of the same pose at 180×96, 4 samples and 2 bounces, is the same three arguments with `-d 1 -t 8`.

```
./PathTracer -d 0 -p 0 -w 1500 -h 800 -s 100 -b 6
./PathTracer -d 0 -p 0 -w 1500 -h 800 -s 100 -b 6 -L 50,25,1000,43.601428,6.695636
./PathTracer -d 0 -p 0 -w 1500 -h 800 -s 100 -b 6 -L 50,25,1583.1698,42.772197,6.695636
```

## One pixel keeps its owner

A pixel owns a path. The queue may move that path to another lane. The shade and the hit still use the pixel index, not the lane index.

On the 257×129 textured room, the center pixel is index 16576. Its first sample starts from RNG `452833565`, hits instance 0 primitive 1336 at `t = 1.86042`, and leaves RNG `2088255171`. The second bounce hits primitive 861 at `t = 0.2098` and stops on that hit: the last bounce does not look up the environment. The next sample draws its pixel jitter from the RNG that bounce left behind. A miss, such as pixel 8288 on its second bounce, multiplies by the environment and does not draw those two random numbers.

Compaction writes a list of pixel ids after shading. Reversing that list does not change the finished pixels, because throughput, the RNG, and the ray stay in the pixel's slot.

`make test-metal` prints the witness and checks the synthetic scene: two geometries, a scaled instance, a nearer occluder, a miss, and a shared edge. The software walker replaces a hit only when the new distance is strictly smaller, so the shared edge keeps the earlier triangle.

## Was the split faster?

`Render time` starts after the scene is built and stops before the BMP write. It includes Metal setup, packing, upload, dispatch, completion, and readback. It is not kernel time. Times below are medians of five fresh processes on an Apple M5 Ultra (64 GPU cores, Metal 4), macOS 27.2.1, Apple clang 21, Metal tools 32023.928, MacOSX SDK 27.3, `-O2`, low power mode off. The original fused control is commit `4f5cb3c`. Later rows are `make bench` and `./build/bench_trace <variant> -w 1500 -h 800 -s 100 -b 6 -p <0|1>`.

| Variant | Preset 0 | Preset 1 |
|---|---:|---:|
| Original fused (`4f5cb3c`) | 0.2969 s (MAD 0.0052) | 2.0565 s (MAD 0.0086) |
| Packed fused | 0.2726 s (MAD 0.0031) | 2.0467 s (MAD 0.0014) |
| Dense split | 0.3331 s (MAD 0.0035) | 1.9478 s (MAD 0.0019) |
| Compact, the default | 0.3573 s (MAD 0.0011) | 1.6170 s (MAD 0.0042) |

Packing the node to 32 bytes and splitting the triangle into a 48-byte intersection record and a 96-byte shading record did not shrink the triangle buffers. It changed which bytes the walk reads. Against the packed fused kernel the dense split is slower on preset 0 (0.3331 / 0.2726) and slightly faster on preset 1 (2.0467 / 1.9478).

One sample at 1500×800 shows why a queue was worth testing. Preset 0's primary bounce has 368,464 hits and 831,536 misses; by the last bounce 16,879 rays remain. Preset 1 keeps 843,381 of 1,200,000 primaries and still has 168,198 rays on the last bounce. A 100-sample frame launches 120,000,000 primaries. The miss fraction is not a claim about occupancy.

Compaction won the paired comparison with the dense split. On preset 1 it was faster on all five adjacent pairs, and the median gap 0.331 s is larger than the sum of the MADs. On preset 0 it costs 7.3%, inside the 10% allowance. Against the original fused binary it is a 20% regression on preset 0 and a 1.27× speedup on preset 1. Eight direction-sign buckets were slower than compaction on both presets (0.452 s and 1.725 s) and are not the default.

At 1500×800 the live buffers are 140 MB for the fused kernel (one dispatch), 234 MB and 1,902 dispatches for the dense split, and 243 MB and 5,902 dispatches for compaction. Bucket sort used 253 MB and 28,402 dispatches. The 5,058,480,000 figure in the preset table is instances times triangles in one mesh. The acceleration structure stores one copy of that mesh.

The lens workload is not the pinhole table. With the target in focus (`S = 2000`, `H = 42.483442`, `k = 9.794042` on preset 0 and `k = 3.880570` on preset 1) a sample still starts 1,200,000 primaries. Primary hits on one sample are 368,452 and 843,955, against 368,464 and 843,381 for the pinhole sample, so the hit rate barely moved. Compact medians are 0.3539 s (MAD 0.0016) and 1.6641 s (MAD 0.0002). Dense medians are 0.3370 s (MAD 0.0022) and 2.0048 s (MAD 0.0027). Compaction again wins all five preset 1 pairs. The generator's cost is not separable from that unchanged hit rate.

Hardware ray tracing is a separate comparison. It uses the same generation, compaction, shade, and resolve, and only the intersect stage changes. `supportsRaytracing` is true on this Apple M5 Ultra, GPU family Apple 10. Apple GPU families 9 and later provide dedicated ray-tracing hardware, so this is not only a software implementation of the API. Structure build is inside `Render time`. The preset BVHs on the software side are built before the timer, for both runs.

| | Preset 0 | Preset 1 |
|---|---:|---:|
| Software compact | 0.3555 s (MAD 0.0006) | 1.6131 s (MAD 0.0016) |
| Hardware | 0.1939 s (MAD 0.0008) | 0.3548 s (MAD 0.0033) |

Those are five alternating pairs. Preset 2 at the same settings, one process each, was 0.5695 s software and 0.2303 s hardware. On a 160×96 grid of unjittered primaries, 45 of 15,360 rays disagreed on triangle id, none disagreed on hit versus miss, and the worst `t` error among agreeing hits was `7.5e-6`. The disagreements are neighboring triangles on shared edges. The software walker keeps the earlier triangle when distances are equal; the hardware intersector does not. Interior fixtures, including a scaled instance, matched within `1e-5`.

![Preset 0 difference, absolute channel error amplified by 8](images/study/diff0.png)

![Preset 2 difference, absolute channel error amplified by 8](images/study/diff2.png)

On the 8-bit frame, preset 0's mean absolute channel error is 0.0068 and the maximum is 48. Preset 2's mean is 0.310 and the maximum is 207, on textured edges where a neighboring triangle carries a different color. The gain on both difference images is 8.

## Was the blur the blur we predicted?

The lens is geometric. For focal length `f`, aperture `D`, focus `S`, sensor height `H`, and `k` millimetres per scene unit:

```
v = f S / (S - f)
p = H / height
q = (D/2) sqrt(u) (cos 2πw, sin 2πw)
```

The ray starts at the pupil and aims at the focus-plane point of the film coordinate. `-a` ignores `-L` and stays on the unjittered pinhole. No flag is the pinhole.

The knife edge is a black/white half plane, sampled by the production ray, with no film curve and no tonemap. The diameter is `4 sqrt(variance)` of the edge spread. That estimator is for an ideal disk. The fixture is `f=50, D=25, S=2000, H=24, k=10` on a 3600×2400 sensor (`p = 0.010` mm/px).

![Predicted diameter as a line, measurements as markers. Gray markers are the in-focus point and the 0.65 px point, which are excluded from the 2% test. The lower strip is the signed residual at ±0.01 px.](images/study/edge.png)

| Distance mm | Predicted px | Measured px | Signed error px |
|---:|---:|---:|---:|
| 1000 | 64.103 | 64.104 | +0.0011 |
| 1250 | 38.462 | 38.461 | −0.0004 |
| 1600 | 16.026 | 16.026 | +0.0005 |
| 1980 | 0.648 | 0.650 | excluded, below 2 px |
| 2000 | 0 | 0.125 | in focus, limit 0.25 |
| 2500 | 12.821 | 12.821 | +0.0008 |
| 4000 | 32.051 | 32.051 | −0.0003 |

The worst gated relative error is `6.1e-5`. Repeating that row at twice the pupil density and half the scan step moved the diameter by `0.006%`. Halving `D` at 1000 mm halved the diameter. The Metal generator, fed the same pupil grid and reduced with the same estimator, reproduces the measured column, including the in-focus width of 0.125 px.

Seidel coefficients are film-plane millimetres, default zero, and CPU only (`-A a,b,c,e,k` with `-L`). With `A = 0.16` the spot RMS radius is 8.00 px and the centroid stays on the ideal point. With `B = 0.16` the RMS radii are 6.53 px and 13.06 px at field 0.5 and 1, and the centroid is `B h / p` (8 px and 16 px). Rotating the field rotates the centroid. Astigmatism spreads along the field, field curvature makes a round spot, and distortion moves the point without spreading it. Zeroing the five coefficients returns the knife edge above.

Three wavelengths share the 550 nm sensor: 450 nm at 49.9 mm, 550 nm at 50.0 mm, 650 nm at 50.2 mm. On the focused edge the measured widths are 5.139, 0.125, and 10.216 px, against 5.138, 0, and 10.216. Red is wider than blue. Equal focal lengths collapse the three profiles. This is longitudinal color in a three-line experiment, not a spectrum measured from the textures.

![Radial diffraction cut. Markers are the numerical intensity, normalized by the peak. The vertical line is the predicted first-dark radius, 1.376 µm.](images/study/diffraction.png)

For `λ = 550` nm at the finite conjugate, `N_eff = v/D` and the first dark radius is `1.22 λ N_eff = 1.376 µm`. The numerical integral, with no Airy function in the measured branch, puts that minimum at 1.385 µm on both axes. Halving the spacing and doubling the pupil grid moves it to 1.379 µm. Halving the aperture doubles it to 2.768 µm. The geometric in-focus diameter on this fixture is 0.125 px, and the pixel pitch is 10 µm, so the rendered image does not sample the ring. The geometric diameter and the diffraction radius are not added together.

One external check is held out of the fit. O'Shea and Bentley, SPIE, DOI `10.1117/3.100004.ch6`, Table 6.3, give the third-order transverse spherical aberration of their f/2.5 singlet as 1.1366 mm at full aperture. The exact marginal ray error they read from the transverse plot is 1.349656 mm. The residual is `1.1366 − 1.349656 = −0.213 mm`. The book attributes the gap to fifth-order and higher spherical aberration. The third-order model does not agree with that ray, and this page does not call the gap a measurement of a lens in this repository.

`make test` runs the CPU checks, including the knife edge. `make test-optics` prints the spot, spectral, diffraction, and external lines and writes `build/optics/`.

## Presets

These frames are 1500×800, 100 samples, and 6 bounces. The heat maps are the same resolution with one unjittered primary ray. The maximum BVH test counts are 267, 600, and 123.

| Scene | Render | BVH heat map |
|---|---|---|
| 0. Three busts | ![Three busts](images/render_0.png) | ![Three busts BVH](images/bvh_0.png) |
| 1. Ten thousand instances | ![Scattered busts](images/render_1.png) | ![Scattered busts BVH](images/bvh_1.png) |
| 2. Textured room | ![Viking room](images/render_2.png) | ![Viking room BVH](images/bvh_2.png) |

| | Triangles per mesh | BLAS | TLAS | Instanced triangles | Max tests |
|---|---:|---:|---:|---:|---:|
| Scene 0 | 505,848 | 792,591 | 5 | 1,517,544 | 267 |
| Scene 1 | 505,848 | 792,591 | 19,819 | 5,058,480,000 | 600 |
| Scene 2 | 3,828 | 4,899 | 1 | 3,828 | 123 |

The instanced-triangle column is the mesh size times the instance count. Scene 1 stores one mesh.

## Options

```
./PathTracer -d 0 -w 1500 -h 800 -s 100 -b 6 -p 0
```

| Flag | Default | Meaning |
|---|---|---|
| `-d` | 0 | 0 renders with Metal. 1 renders on the CPU. |
| `-w`, `-h` | 750, 400 | Image size. |
| `-s` | 32 | Samples per pixel. |
| `-b` | 6 | Maximum bounces. |
| `-t` | 10 | CPU workers. Ignored for Metal, which reports one thread. |
| `-p` | 0 | Preset scene, from 0 to 2. |
| `-a` | off | BVH heat map. Forces one sample, one bounce, and no pixel jitter. |
| `-L` | off | `f,D,S,H,k`. Thin lens in millimetres, then millimetres per scene unit. |
| `-A` | off | `a,b,c,e,k`. Seidel coefficients in millimetres. Requires `-L`. CPU only. |
| `-r` | software | `software` or `hardware`. Hardware requires Metal and rejects `-a`. |

`-a` ignores `-s`, `-b`, and `-L`. The console prints the dimensions, sample count, bounce count, and thread count, then the output path.

## Credits

[Bust of Menelaus](https://www.myminifactory.com/object/3d-print-bust-of-menelaus-32197) by Scan The World.

[Viking room](https://sketchfab.com/3d-models/viking-room-a49f1b8e4f5c4ecf9e1fe7d81915ad38) by nigelgoh.

Environment map from [HDR Haven](https://hdri-haven.com/).
