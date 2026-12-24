# SMLMView

[![Stable](https://img.shields.io/badge/docs-stable-blue.svg)](https://JuliaSMLM.github.io/SMLMView.jl/stable/)
[![Dev](https://img.shields.io/badge/docs-dev-blue.svg)](https://JuliaSMLM.github.io/SMLMView.jl/dev/)
[![Build Status](https://github.com/JuliaSMLM/SMLMView.jl/actions/workflows/CI.yml/badge.svg?branch=main)](https://github.com/JuliaSMLM/SMLMView.jl/actions/workflows/CI.yml?query=branch%3Amain)
[![Coverage](https://codecov.io/gh/JuliaSMLM/SMLMView.jl/branch/main/graph/badge.svg)](https://codecov.io/gh/JuliaSMLM/SMLMView.jl)

WGLMakie-based interactive array viewer for N-dimensional microscopy data, inspired by DIPimage's `dipshow`.

![SMLMView Interface](docs/src/assets/smlmview_screenshot.png)

## Installation

```julia
using Pkg
Pkg.add("SMLMView")
```

## Quick Start

```julia
using SMLMView

# 2D or 3D grayscale
data = rand(256, 256, 10)
smlmview(data)

# Multi-channel composite (2-3 channels)
ch1, ch2, ch3 = rand(256,256,10), rand(256,256,10), rand(256,256,10)
smlmview((ch1, ch2, ch3); names=("DAPI", "GFP", "A647"))
```

## Track viewer

`trackview` shows a tracking result in one interactive window: the tracks through time in 3D
(x, y, frame) and the camera image of one frame with a ring around every position found in it.
Click a track in either view to follow it in both. When the true tracks are known, as in a
simulation, the window also shows which molecules were found and which were not.
The input is a plain scene `Dict` (schema `"trackview/1"`, see the documentation page):

```julia
using SMLMView
scene = SMLMView.TrackViewer.example_scene()    # a small hand-written scene
view = trackview(scene)                         # Ship of Tools REPL: served; else a still HTML page
view = trackview(scene; output=:server)         # live, in any Julia session: open view.url
view = trackview(scene; output=:html, html="scene.html")
```

## Features

- N-dimensional array viewing with slice navigation (`j`/`l` keys)
- Multi-channel RGB composite with CMY/RGB color presets
- Intensity mapping modes: linear, log, percentile clipping
- Global or per-slice contrast stretch
- Configurable keybindings via Preferences.jl
- Web-deployable via WGLMakie/Bonito
- Track viewer for tracking results (`trackview`)

## Keyboard Shortcuts

| Key | Action |
|-----|--------|
| `j` / `l` | Previous / next slice |
| `i` / `o` | Zoom in / out |
| `e` / `s` / `d` / `f` | Pan up / left / down / right |
| `c` | Cycle colormap |
| `m` | Cycle intensity mapping |
| `g` | Toggle global/slice stretch |
| `r` | Reset view |
| `1-9` + `1-9` | Change display dimensions (ND viewer) |
| `1` / `2` / `3` | Toggle channel visibility (composite viewer) |

## Documentation

- [Full Documentation](https://JuliaSMLM.github.io/SMLMView.jl/dev/) - Guides, examples and the API reference

## License

MIT License - see [LICENSE](LICENSE) file.
