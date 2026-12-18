# metal-path-tracer

A path tracer for Apple Silicon. The host is C++17. Shading and intersection run in a Metal compute kernel. Each mesh has its own BVH, and instances share that mesh through a top-level BVH. The CPU renderer is the reference for intersection and shading.

## Build

The build needs the Xcode Metal tools and [GLM](https://github.com/g-truc/glm).

```
make
./PathTracer
```

The executable writes `output.bmp`. Sample geometry is read from a sibling `path-tracer` checkout:

- `path-tracer/models/bust-of-menelaus.stl`
- `path-tracer/models/viking-room/`
- `path-tracer/environment/evening_road_01_puresky_2k.hdr`

## Thin lens

`-L f,D,S,H,k` keeps the pinhole and adds a thin lens beside it. Lengths are millimetres. `k` is millimetres per scene unit. No `-L` is the pinhole. `-a` ignores `-L` and stays on the unjittered pinhole. Metal uses the same lens ray. The check is a knife edge, not a second evaluation of the formula: `make test` runs it, and the Metal generator reproduces that table.

```
v = f S / (S − f)
p = H / height
```

The measured diameter is `4 sqrt(variance)` of that edge. On `f=50, D=25, S=2000, H=24, k=10` the gated distances stay within a relative error of 0.02, and the in-focus width stays within 0.25 px.

`-A a,b,c,e,k` adds Seidel displacements in the film plane, in millimetres, default zero, CPU only. `make test-optics` also checks a three-line longitudinal color experiment and a scalar diffraction integral. The external residual is the third-order spherical term of the O'Shea and Bentley f/2.5 singlet, 1.1366 mm, against their exact marginal ray, 1.349656 mm. The difference is higher-order aberration, not agreement.

## Walk

The default Metal path keeps one owner per pixel. Generation, intersection, shading, and the linear sum are separate dispatches. Nodes are 32 bytes. The walker reads a 48-byte triangle and cannot see the 96-byte shading record. Compaction is the default schedule: on preset 1 it is faster than the dense split on all five paired runs (1.617 s versus 1.948 s). On preset 0 it costs 7%. Direction buckets were slower and are not the default. `-r hardware` uses the same hit record on this machine's Apple GPU family 10. Shared edges can choose the neighboring triangle. `./build/bench_trace` repeats the software variants.

## Presets

These frames are 1500×800, 100 samples, and 6 bounces. The heat maps are the same resolution with one unjittered primary ray. The maximum BVH test counts are 267, 600, and 123.

| Scene | Render | BVH heat map |
|---|---|---|
| 0. Three busts | ![Three busts](images/render_0.png) | ![Three busts BVH](images/bvh_0.png) |
| 1. Ten thousand instances | ![Scattered busts](images/render_1.png) | ![Scattered busts BVH](images/bvh_1.png) |
| 2. Textured room | ![Viking room](images/render_2.png) | ![Viking room BVH](images/bvh_2.png) |

| | Triangles per mesh | BLAS | TLAS | Total triangles | Max tests |
|---|---:|---:|---:|---:|---:|
| Scene 0 | 505,848 | 792,591 | 5 | 1,517,544 | 267 |
| Scene 1 | 505,848 | 792,591 | 19,819 | 5,058,480,000 | 600 |
| Scene 2 | 3,828 | 4,899 | 1 | 3,828 | 123 |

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

`-a` ignores `-s` and `-b`. The console prints the dimensions, sample count, bounce count, and thread count, then a progress line, then the output path.

## Credits

[Bust of Menelaus](https://www.myminifactory.com/object/3d-print-bust-of-menelaus-32197) by Scan The World.

[Viking room](https://sketchfab.com/3d-models/viking-room-a49f1b8e4f5c4ecf9e1fe7d81915ad38) by nigelgoh.

Environment map from [HDR Haven](https://hdri-haven.com/).
