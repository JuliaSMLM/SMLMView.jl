```@meta
CurrentModule = SMLMView
```

# Track viewer

[`trackview`](@ref) shows a single-molecule tracking result in one interactive window: on the
left the tracks through time, a 3D box of x, y and frame with the raw movie as a faint gray
cloud, and on the right the camera image of one frame with a ring around every position found
in it. It is the viewer behind RJTrack and SoftLinkTrack results.

![The track viewer on a simulated movie, following one track that lies on three molecules in turn](assets/trackview.png)

*A simulated movie. The track being followed is yellow in both views; the line under the slider
says that it changes from one true molecule to another twice.*

## Reading the window

- **The two views** have the same orientation: x to the right, y up in the image and away from
  the viewer in 3D. The outlined plane in the 3D view is the camera image of the frame shown on
  the right.
- **A ring** in the image is a position of a track in this frame, drawn about the size of a spot
  so that the spot stays visible; with several model steps per frame it is at their mean. The thin line behind it is the track's path over the last 15
  frames. A bright spot without a ring is one where nothing was found.
- **The frame**: move with the slider, `Play`, the space bar or the arrow keys.
- **Following one track**: click its ring in the image or its line in the 3D view. It turns
  yellow in both views, the others fade, and a line of text says in which frames it exists. A
  track picked in 3D that is not in the current frame moves the frame to the nearest one it is
  in. Click an empty place in the image, or press `Esc`, to stop.
- **Zoom** the image with the scroll wheel or by dragging a box; the 3D view is cropped to the
  same region. In 3D, drag to turn the box, scroll to zoom and drag with the right button to
  move it; it stays as you left it when the frame changes.
- **3D view controls**: only the frames near the current one, or all of them; the raw camera
  data off, faint or full, which is the opacity the scene gives; the image plane; the links the
  tracker considered and did not use; `Top view`; `Reset all`, which restores everything, zoom
  and frame included.
- **The track in the data**: the line for a followed track gives its id, the one in `track_ids`.
- The key at the bottom lists the marks on the screen.

### Two sets of tracks

A scene can hold a second set, in `ground_truth_tracks`; `Show` switches both views between the
two. What the window calls them depends on what the scene says about the second set.

**The true tracks**, for example of a simulation: the scene pairs found tracks with true ones in
`trajectory_color_matches`. Only then does the window speak of true, missed and false.

- **Positions in this frame.** A magenta cross marks a true molecule with no found position
  within the matching gate (`trajectory_color_match_gate`). A found position answers one
  molecule, so of two molecules that share one, the farther is marked. The text above the image
  gives the counts. Only positions inside the field count: a molecule just outside it can light
  up the edge of the image without a mark.
- **Pairs of whole tracks.** Tracks open in the colors the scene gives them. With `Color` set to
  `by match`, a paired track is blue, a found track without a partner is orange, and a true track
  without one is magenta. The color belongs to the whole track, so it does not change from frame
  to frame.
- **An orange ring is not always a wrong position.** A tracker that breaks one true track in two,
  or switches from one molecule to another, leaves an unpaired track that lies on true molecules
  all the same. The line under the title counts how many of the unpaired found tracks do so in
  at least half of their positions, and the text of a followed
  track names the true tracks it lies on, with the frames spent on each.

**Any other set**, such as the result of another tracker: both sets go by their `display_name`,
shortened on the buttons, and nothing is called true, missed or false. When the scene has
`matched_other_ids`, `Color` offers the pairs here too.

The input is a plain `Dict{String,Any}` of arrays and scalars, the *scene*. Nothing in the
viewer depends on the tracker that produced it; an exporter in the tracking package writes
the scene (for example with `jldsave(path; scene)`), and the caller loads it and passes the
Dict. `trackview` takes the Dict, not a path, so SMLMView carries no file-format dependency.

```julia
using SMLMView, JLD2
scene = load("scene.jld2", "scene")
view = trackview(scene)                # served in a Ship of Tools REPL, else standalone HTML
view = trackview(scene; output=:html, html="scene.html")     # a still picture
```

A small hand-written scene in the schema ships with the package, for trying the viewer and
as the reference example of every key:

```@example trackview
using SMLMView
scene = SMLMView.TrackViewer.example_scene(; truth=true, links=true, dimers=true)
sort(collect(keys(scene)))
```

```julia
view = trackview(SMLMView.TrackViewer.example_scene(); output=:html)
```

## Scene schema `"trackview/1"`

### The promise: canonical types and ranges

Each key below has a canonical type (the type in its row) and a range. The viewer promises:

- A scene that matches the canonical types and ranges builds and passes its control
  self-test.
- `validate_scene` rejects, with one `ArgumentError` naming each offending key, any scene it
  cannot convert into those types and ranges.
- Values are converted, not just checked: for example Float64 positions become Float32,
  an `UnitRange` of frames becomes a `Vector{Int}`, a vector of named tuples with
  `truth_id` and `estimate_id` becomes a vector of `(truth_id::Int, estimate_id::Int)`.
  `validate_scene` returns the converted scene as a new `Dict` (the input is never changed;
  arrays that already have the canonical type are reused), and `trackview` builds from it.
- A builder error after validation is a bug, not something the viewer reports as a
  scene error.

Ranges, besides "floating-point values are finite": `pixel_size` in [1e-4, 1e3] μm;
intensities, track colors, link weights `w`, `raw_quantile` and
`raw_normalization_quantile` in [0, 1]; `nx`, `ny`, `sub_steps` at least 1; ids, frames and
counts representable as `Int`; `track_ids` unique within a set; `raw_alpha_min` and
`raw_alpha_max` in [0, 1] and `raw_alpha_gamma` > 0. Three further rules tie the numbers
to the scene:

- **Positions (rule P).** The scene's box is `[0, X] x [0, Y] x [0.5, T + 0.5]` with
  `X = nx*pixel_size`, `Y = ny*pixel_size` and `T = length(source_frames)`. Every position
  must have its z in `[0.5, T + 0.5]` and its x and y in the box grown by its own size: x in
  `[-X, 2X]`, y in `[-Y, 2Y]`; the bounds are converted to Float32 like the values, so a position
  exactly on a bound is accepted. This covers `track_x/y/z` and `dimer_x/y/z` in both track sets, the
  link ends `x0` to `z1`, and the three columns of `raw_xyz`.
- **Frames (rule F).** `sub_steps * T` is at most 10^6, and every `track_fine_frames` and
  `dimer_fine_frames` value (both sets) lies in `[1, kT]` with `k = sub_steps`. Frames count from
  1 at the first image given. The camera's own numbers go in `source_frames` only: for camera
  frames 51 to 150 and `sub_steps = 1`, `source_frames` is `51:150` and the track frames run
  from 1 to 100. The camera's numbers can also fit inside the movie (51 to 95 here):
  `trackview` warns when no track is there before movie frame `first(source_frames)`.
- **Colors (rule C).** With `trajectory_color_matches` present, a matched found track has
  exactly the `track_colors` row of its truth track, and the found `track_colors` rows are
  unique. (The control self-test checks the same two things.)

Finiteness and ranges apply after conversion to the canonical type: a Float64 that
underflows to Float32 zero is zero, and one that overflows to Float32 infinity is not
finite. Every array in the converted scene is exactly its canonical `Array` type and
one-based (an `OffsetArray`, a view or a range is copied). The canonical `String` is valid
UTF-8: every text key (`title`, `state_source`, `raw_render_mode`, `raw_intensity_unit`,
`track_labels`, `track_label_prefix`, `track_id_description`, `display_name`,
`dimer_labels`, and `schema`) is rejected otherwise, because Makie's text layout cannot draw
it. The promise covers zooming the 2D frame to regions of at least 1e-4 of the box per axis
(x span at least `1e-4 X`, y span at least `1e-4 Y`); a narrower zoom exceeds the Float32
resolution WGLMakie draws in, and is a stated non-goal, like sizes.

### Required keys

| key | type | meaning |
|---|---|---|
| `nx`, `ny` | `Int` | camera size in pixels |
| `pixel_size` | `Float64` | pixel size in μm, in [1e-4, 1e3] |
| `sub_steps` | `Int` | model steps per source frame; `1` when `z` is the frame |
| `source_frames` | `Vector{Int}` | the source frame numbers, non-empty, for example `collect(1:T)` |
| `state_source` | `String` | what the shown tracks are, for example `"map"` (not shown on the screen; put it in `display_name` to show it) |
| `raw_xyz` | `Matrix{Float32}`, `(nx*ny*T, 3)` | voxel centers (x, y, frame), see the conventions |
| `raw_scaled_intensity` | `Vector{Float32}`, length `nx*ny*T` | voxel intensity scaled to `[0, 1]` (finite), same order as `raw_xyz` |
| `track_x`, `track_y`, `track_z` | `Vector{Vector{Float32}}` | one vector per track: position in μm and z in frames |
| `track_fine_frames` | `Vector{Vector{Int}}` | the (fine) frame of each track point; a jump `> 1` is drawn as a dashed gap segment |
| `track_colors` | `Matrix{Float32}`, `(n_tracks, 3)` | RGB, every value in `[0, 1]`; drawn a little lighter, and a very dark one lighter still, to show on black |

`T = length(source_frames)`. The voxels are dense: `raw_xyz` and `raw_scaled_intensity` hold
every pixel of every frame (`nx*ny*T` rows), in both `raw_render_mode` values. The older sparse
thresholded form (only the brightest voxels) is outside the schema, because the 2D frame
inspector reshapes the voxels into an `nx` x `ny` x `T` stack (the original builder could show
sparse scenes only in 3D, without the inspector).

How the key describes the raw camera data depends on the optional `raw_render_mode`:

- `"all_voxels"` needs `raw_normalization_quantile` (`Float64` in [0, 1], for example
  `0.999`) and `raw_normalization_high` (`Float64`, the intensity at that quantile);
- anything else, and the default `"thresholded"`, needs `raw_threshold` (`Float64`, the
  intensity threshold) and `raw_quantile` (`Float64` in [0, 1], the quantile it cuts at).

### Optional keys

| key | type | meaning |
|---|---|---|
| `schema` | `String` | `"trackview/1"`, see the declaration rule |
| `title` | `String` | title of the window (default `"Tracks over raw camera data"`) |
| `raw_render_mode` | `String` | `"all_voxels"` or `"thresholded"` (the default), see above |
| `track_ids` | `Vector{Int}` | id of each track, one per track (default `1:n_tracks`; the default is used everywhere, including `trajectory_color_matches`) |
| `track_labels` | `Vector{String}` | label of each track (default prefix + index) |
| `track_label_prefix` | `String` | label prefix, default `"T"` |
| `track_id_description` | `String` | what `track_ids` are, shown with the id of a followed track (default `"trajectory id"`) |
| `display_name` | `String` | name of this track set, shown under the title and, for a set that is not the truth, wherever the set is named (default `"first set"`, `"second set"`) |
| `matched_other_ids` | `Vector{Int}`, one per track | per track, the id of its match in the other set, `0` for none; used for the pairs when there is no `trajectory_color_matches` |
| `raw_intensity_unit` | `String` | unit in the key, default `"photons"` |
| `raw_alpha_min`, `raw_alpha_max` | `Float32` | voxel opacity range, each in `[0, 1]` (defaults `0.0005`, `0.06`); the `faint` setting draws 0.4 of it |
| `raw_alpha_gamma` | `Float32` | voxel opacity gamma, `> 0` (default `1.15`) |
| `ground_truth_tracks` | `Dict{String,Any}` | a second track set, the truth or any other, see below |
| `trajectory_color_matches` | `Vector{@NamedTuple{truth_id::Int, estimate_id::Int}}` | shared colors for matched tracks, see below |
| `trajectory_color_match_gate` | `Float64` | matching gate in μm; required with `trajectory_color_matches` |
| `links` | `Dict{String,Any}` | link probabilities, see below |
| `dimer_x`, `dimer_y`, `dimer_z` | `Vector{Vector{Float32}}` | dimer episodes, see below |
| `dimer_fine_frames` | `Vector{Vector{Int}}` | dimer episodes, see below |
| `dimer_labels` | `Vector{String}` | dimer episodes, see below |
| `dimer_track_indices`, `dimer_track_ids` | `Matrix{Int}` | `n_episodes x 2`, dimer episodes, see below |

### Coordinate conventions

Every number the viewer reads must be finite, and the ranges above are enforced. All
positions are in μm; `z` is the frame (with `sub_steps = k`, the fine frame is the model
step, `track_fine_frames` holds it and `z = (step - 0.5)/k + 0.5`).

- A voxel at image row `r`, column `c` and frame `f` is at
  `x = (c - 0.5) * pixel_size`, `y = (ny - r + 0.5) * pixel_size`, `z = f`: image row 1 is at
  the top, the MATLAB / image convention.
- `raw_scaled_intensity` is in the order of `CartesianIndices` of `images[row, col, frame]`
  (row fastest), the same order as the rows of `raw_xyz`.
- Track `y` is flipped the same way: `track_y = ny * pixel_size - y`, where `y` is measured
  with image row 1 covering `[0, pixel_size]`. A track point at `x`, `y` lies over the voxels
  of the pixel that contains it.

### Traps

- **Orientation.** The voxel formula draws image row 1 at the top (`y = (ny - r + 0.5) *
  pixel_size`), and `track_y = ny * pixel_size - y_tracker` flips the tracker's `y` the same
  way. This assumes the tracker's own `y` increases with the image row index (row 1 covers
  `y_tracker in [0, pixel_size]`). Check your simulator's or tracker's image orientation
  against a track's `y` before trusting the overlay: a single transposition makes the
  tracks miss the blobs.
- **Positions outside the image.** x and y are measured from the corner of the images given. When
  the movie is a crop of the camera chip, subtract the crop's corner from the positions.
  `trackview` warns when track positions lie outside the image, and validation rejects those
  farther out than the image's own size. With the frame inspector (the default) segments are
  clipped to the box the 3D view shows; without the inspector nothing is clipped, so
  a position outside the box is drawn outside it. Drop such positions in the exporter.
- **Conventions are not checked.** `validate_scene` checks types, ranges, shapes, alignment,
  ids and the color rules, not conventions: the voxel formula, `track_z` against the fine
  frames, ids across the two sets (`matched_other_ids`), the dimer track pairs and the frame
  order along a track. A scene that breaks a convention is drawn as given.
- **Sizes are unbounded.** The number of voxels, tracks, links and the length of strings are
  not limited by the schema (a stated non-goal); memory and the browser bound them.
- **Size.** The standalone HTML grows with the voxel count: about 27 MB for 64x64x100 and
  63 MB for 96x96x120. The browser draws every voxel as a translucent cube.
- **One page at a time.** A live view is on one browser page; see
  [Opening a live view again](@ref).

### The second track set

`ground_truth_tracks` is a Dict with the same track keys (`track_x`, `track_y`, `track_z`,
`track_fine_frames`, `track_colors`, and the optional `track_ids`, `track_labels`,
`track_label_prefix`, `display_name`, `matched_other_ids`). It turns on the `Show`
control and the counts. The scene itself is the found set. The set is shown as the truth only
when the scene has `trajectory_color_matches`, whose `truth_id` names it so.

### Color matches

`trajectory_color_matches` is a vector of objects with integer `truth_id` and `estimate_id`
fields (named tuples; extra fields are dropped), together with
`trajectory_color_match_gate` (`Float64`, the matching gate in μm, shown
under the title). It requires `ground_truth_tracks`; `truth_id` is a `ground_truth_tracks` track id
and `estimate_id` a found track id. Matched tracks must carry the same color in both sets;
the viewer opens in these colors.

### Links

`links` is a Dict of equal-length vectors of alternative linkings, in the same coordinates
as the tracks:

```
"links" => Dict(
    "x0", "y0", "z0", "x1", "y1", "z1" => Vector{Float32},  # segment ends (y flipped like tracks)
    "w"      => Vector{Float32},                            # link probability, in [0, 1]
    "on_map" => Vector{Bool})                               # link used by the MAP readout
```

One violet segment is drawn per link with `on_map = false` (MAP links lie on the track
segments, which are already drawn), for the found set only, clipped to what the 3D view shows, with
the `Unused links` control to hide them.

### Dimers

Optional dimer episodes, drawn as a gold path with a label. A set that has any `dimer_*` key
needs `dimer_x`, `dimer_y`, `dimer_z` (`Vector{Vector{Float32}}`, one non-empty vector per
episode, same convention as tracks), `dimer_fine_frames` (`Vector{Vector{Int}}`) and
`dimer_labels` (`Vector{String}`), aligned per episode. When there is at least one episode,
`dimer_track_indices` and `dimer_track_ids` (`n_episodes x 2` `Matrix{Int}`) are required
too. Dimers may be given for the found set and inside `ground_truth_tracks`. The key names
dimers only when the scene has `dimer_*` keys.

### The declaration rule

A scene declares its schema with `"schema" => "trackview/1"`. A scene without the key is read
as `"trackview/1"`, with one `@info` per session suggesting the exporter add the key. The
absence of the key is the only fallback: a key that is present must be a string equal to a
supported version, so `nothing`, a `Symbol` or another version is an error naming the
supported versions; `validate_scene` lists it together with any other problems in its one
`ArgumentError`. A new version of the schema will get a new number;
`"trackview/1"` scenes keep working. One rule became stricter after version 0.1.1: tracks,
dimers and links that go on before the first image or after the last are refused (rules P and
F). Leave those positions out when the scene is written.

[`SMLMView.TrackViewer.validate_scene`](@ref) checks the declaration, every key the viewer
reads with its type, shape and range, and the optional parts before anything is built, and
throws one `ArgumentError` listing every problem. A scene it accepts builds and passes the
control self-test. `trackview` calls it first.

The public, non-exported names of the `SMLMView.TrackViewer` module are `example_scene`,
`validate_scene` and `scene_schema`; they are declared `public` on Julia 1.11 and later.

## Link opacity and width

The default mapping is violet with opacity equal to the link weight `w` and width 2. Both are
call-site choices, with no release needed:

```julia
trackview(scene)                                            # alpha = w
trackview(scene; link_alpha = w -> max(w, 0.15))            # a floor
trackview(scene; link_alpha = sqrt)
trackview(scene; link_alpha = _ -> 1, link_width = w -> 0.5 + 3w)   # width carries w
```

`link_alpha` is a function of `w`, its result clamped to `[0, 1]` (a non-finite result is an
`ArgumentError` naming the weight). `link_width` is a number or
a function of `w` giving a per-segment width; a negative or non-finite width throws an
`ArgumentError` (for the function form it names the weight). The control self-test checks the
drawn colors (`links_alpha`) and widths (`links_width`) against the chosen mapping.

## Size of the window

With `:server` the view takes the size of the browser window, whatever `size` is. The controls need a width of about 1180
pixels; in a narrower window the ones at the right are cut off.

A live view (`:serve`, `:server`) opens its 3D view on the 10 frames either side of the current
one, with a control for the whole movie. The saved page of `:html` and the figure of `:none`
show the whole movie, because nobody can switch a saved picture. `frame_window` sets the number
of frames for any of them, and `frame_window=nothing` the whole movie; a movie of at most
`2frame_window + 1` frames is always shown whole.

## Output routes

`output` selects where the view goes; the figure is always built fresh and its control
self-test runs first (a failed check throws before anything is served or written, except for
`output=:none`).

| `output` | result |
|---|---|
| `:auto` | `:serve` when `Main.ShipToolsRepl` is defined, else `:html` |
| `:serve` | `Main.ShipToolsRepl.wglshow(figure; open)`; with `open=false` (the default) it is served and shown nowhere until a frontend opens `view.url`, see [Seeing a served view](@ref) |
| `:server` | a Bonito server on `127.0.0.1:port` (`port` in 1:65535; the next free port when it is taken, and `view.url` names the port used), for a standalone script; prints the URL; `wait(view)` keeps the process serving, `close(view)` stops it |
| `:html` | a still picture of the opening view, as standalone HTML at `html`: the controls need Julia, so nothing in the file can be operated, and the page says so. It is scaled to the browser window; by default `trackview.html` in a fresh `trackview_*` folder under the temp directory, which persists after Julia exits |
| `:none` | build and self-test only; the returned `TrackView` carries `health` |

```julia
view = trackview(scene; output=:server, port=9384)   # in a script
wait(view)
```

### Seeing a served view

In a Ship of Tools REPL, `trackview(scene)` serves the figure (`output=:serve`). With the
default `open=false` it is shown nowhere: the view exists at `view.url` (also printed), but
nothing appears on any frontend until one opens that URL. There are two ways to see it:

- `trackview(scene; open=true)` opens it on the attached frontend. Use it only when exactly
  one frontend is attached: a view is on one page at a time.
- Keep `open=false` and open the URL on one chosen frontend from a shell:
  `sot-fe open-url <url> --fe <handle>`.

```julia
view = trackview(scene)                # served; nothing appears yet
view.url                               # then: sot-fe open-url <url> --fe <handle>
view = trackview(scene; open=true)     # shown on the one attached frontend
```

The result is a [`TrackView`](@ref). Its stable fields are `figure`, `axis`, `health` (the
control self-test result), `schema`, `url`, `html`, `versions` and `server`; `controls` is
internal state that may change in any release. `trackview(scene; output=:none).health` is the
supported way to run the control self-test without serving. The figure is built inside
`with_theme(theme_dark())`, so the session's theme is not changed.

### Opening a live view again

The address of a live view (`:serve`, `:server`) can be opened as often as you like, for as
long as Julia serves it. Each time the page shows the view as it is then: the frame, the
followed track, the zoom and the settings of the buttons. A movie that was playing is paused.

A view is on one page at a time. When you open the address in a second window the view moves
there; reload the first window to bring it back. With `:server` the first window says that the
view has moved, and fetching the address without a browser, for example with `curl` to see
whether it answers, leaves the open page alone. When the computer with the first window sleeps or
has lost its connection, the second window can take about ten seconds to show the view; on Julia
1.10 it can stay empty until the first computer is back. In Ship of Tools the first window keeps
its last picture, or stays dark when it was still loading, and such a fetch counts as a second
window.

## Reference

[`trackview`](@ref) and [`TrackView`](@ref) are in the [API Reference](api.md).

```@docs
SMLMView.TrackViewer.validate_scene
SMLMView.TrackViewer.scene_schema
SMLMView.TrackViewer.example_scene
```
