# The public entry point: build, self-test, then serve or export.

"""
    TrackView

The result of [`trackview`](@ref).

Stable fields: `figure` and `axis` (the Makie `Figure` and `Axis3`), `health`
(`(; passed, checks, failures)` of the control self-test), `schema` (the scene's
schema version), `url` (where it is served, or `nothing`), `html` (the exported
file, or `nothing`), `versions` (Julia, WGLMakie and Bonito versions) and `server`
(the Ship of Tools `BrowserView` or the Bonito server behind `url`, or `nothing`).

`controls` is the builder's internal state (inspector, ROI, `self_test`, ...) and
may change in any release; do not rely on it. `trackview(scene; output=:none).health`
is the supported way to run the control self-test without serving.

`wait(view)` blocks while a `:server` view is served; `close(view)` stops it.
"""
struct TrackView
    figure::Makie.Figure
    axis::Makie.Axis3
    controls::NamedTuple
    health::NamedTuple
    schema::String
    url::Union{Nothing,String}
    html::Union{Nothing,String}
    versions::NamedTuple
    server::Any
end

function Base.show(io::IO, ::MIME"text/plain", view::TrackView)
    checks = view.health.checks
    println(io, "TrackView (", view.schema, ")")
    if view.health.passed
        println(io, "  control self-test: ", length(checks), " checks passed")
    else
        println(io, "  control self-test FAILED: ", join(view.health.failures, ", "))
    end
    isnothing(view.url) || println(io, "  url:  ", view.url)
    isnothing(view.html) || println(io, "  html: ", view.html)
    isnothing(view.url) && isnothing(view.html) && println(io, "  not served or exported")
    print(io, "  julia ", view.versions.julia, ", WGLMakie ", view.versions.wglmakie,
        ", Bonito ", view.versions.bonito)
end

Base.show(io::IO, view::TrackView) =
    print(io, "TrackView(", view.schema, ", ", length(view.health.checks), " checks)")

Base.wait(view::TrackView) = view.server isa Bonito.Server ? wait(view.server) : nothing

function Base.close(view::TrackView)
    inspector = view.controls.inspector
    isnothing(inspector) || inspector.stop()
    view.server isa Bonito.Server && close(view.server)
    nothing
end

# The Ship of Tools REPL module, or nothing.
function _repl_module()
    isdefined(Main, :ShipToolsRepl) ? getfield(Main, :ShipToolsRepl) : nothing
end

function _serve_repl(repl, page, open)
    # Serve-only is the default: a figure is on one page at a time, so a page that opens on
    # every frontend would end on the last of them.
    if open
        Base.invokelatest(repl.wglshow, page)
    elseif hasmethod(repl.wglshow, Tuple{Any}, (:open,))
        Base.invokelatest(repl.wglshow, page; open=false)
    else
        throw(ArgumentError(
            "trackview(; output=:serve) needs Ship of Tools with " *
            "`wglshow(...; open=false)` (PR #103). Restart after updating Ship of " *
            "Tools, or pass open=true only when exactly one frontend is attached.",
        ))
    end
end

const STILL_NOTICE = "This is a saved picture: the buttons, the slider and clicks do " *
    "nothing here. They work in a live view, trackview(scene; output=:server)."

# A saved page has no Julia to lay the figure out again, so the browser scales it down to
# the width of the window.
function _still_app(figure)
    width, height = Int.(widths(figure.scene.viewport[]))
    Bonito.App() do
        fit = Bonito.DOM.script("""
            const fitPage = () => {
                const page = document.getElementById("trackview-page");
                const scale = Math.min(1, document.documentElement.clientWidth / $width);
                page.style.transform = `scale(\${scale})`;
                page.parentElement.style.height = `\${$height * scale}px`;
            };
            window.addEventListener("resize", fitPage);
            fitPage();
            """)
        Bonito.DOM.div(
            Bonito.DOM.style("body { margin: 0; background: $PAGE_COLOR; }"),
            # The session may have set another `resize_to`; the picture has a fixed size.
            Bonito.DOM.div(WGLMakie.WithConfig(figure; resize_to=nothing); id="trackview-page",
                style="width: $(width)px; height: $(height)px; transform-origin: 0 0"),
            fit; style="overflow: hidden")
    end
end

"""
    trackview(scene::AbstractDict; output=:auto, open=false, html=nothing,
              port=9384, link_alpha=identity, link_width=2.0,
              size=(1640, 920), frame_inspector=true, frame_window=:auto,
              azimuth=-1.22, elevation=0.40, first_frame=1) -> TrackView

Build the interactive space-time view of a scene (a `Dict{String,Any}` in the
`"trackview/1"` schema, see the Track viewer page and
[`SMLMView.TrackViewer.validate_scene`](@ref)), run its control self-test, then
serve or export it. The scene is a Dict, not a path: load it first, for example
with `JLD2.load(path, "scene")`. A fresh figure is built on every call.

# Keywords
- `output`: where the view goes.
  - `:auto`: `:serve` when `Main.ShipToolsRepl` is defined, else `:html`.
  - `:serve`: `Main.ShipToolsRepl.wglshow(figure; open)`. With `open=false` (the
    default) the figure is served and shown nowhere: nothing appears on any frontend
    until one opens `url`. Two ways to see it: pass `open=true` when exactly one
    frontend is attached, or open the URL on one chosen frontend with
    `sot-fe open-url <url> --fe <handle>`.
  - `:server`: a standalone Bonito server on `127.0.0.1:port` (the next free port
    when `port` is taken; `url` names the port actually used) for a script's own
    process; prints the URL and the `sot-fe open-url` line. `wait(view)` keeps the
    process serving; `close(view)` stops it. Never chosen by `:auto`.

    A live view (`:serve`, `:server`) is on one browser page at a time: a page that opens
    shows the view as it is then, and the page that had it stops.
  - `:html`: a standalone HTML file at `html`; the path is printed. It is a still picture
    of the opening view: nothing in it can be operated, because the controls run in
    Julia. With `html=nothing` the file is `trackview.html` in a fresh folder under the
    system temp directory, which is not deleted when Julia exits. The file grows with
    the voxel count (about 27 MB for 64x64x100).
  - `:none`: build and self-test only; returns the view without raising, even when
    the self-test fails, for tests and callers that serve the figure themselves.
- `open`: for `:serve` only. `true` opens the view on the attached frontend (use it
  only when exactly one is attached); `false` (default) serves without showing it.
- `link_alpha`: function of a link weight `w` giving its opacity (clamped to
  [0, 1]; a non-finite result throws an `ArgumentError` naming the weight); default
  `identity`, so opacity is exactly `w`. A floor is
  `w -> max(w, 0.15)`; others are `sqrt` or `_ -> 1`.
- `link_width`: a line width, or a function of `w` giving a per-segment width,
  for example `w -> 0.5 + 3w`. A negative or non-finite width, scalar or from the
  function, throws an `ArgumentError` (naming the weight for the function form).
- `port`: first port tried by `:server`; an integer in 1:65535.
- `size`: figure size in pixels. With `:server` the figure takes the size of the browser
  window instead, as soon as one opens it.
- `frame_inspector`: add the camera image beside the 3D view, with the frame slider,
  play button, zoom and track following.
- `frame_window`: a number opens the 3D view on that many frames either side of the current
  one, with a control for the whole movie; `nothing` always shows the whole movie. The
  default `:auto` is 10 for the live views (`:serve`, `:server`) and `nothing` for `:html`
  and `:none`, whose picture nobody can switch to the other frames. A movie of at most
  `2frame_window + 1` frames is always shown whole.
- `azimuth`, `elevation`: initial 3D view angles. At the default, x grows to the right
  and y away from the viewer, as in the image.
- `first_frame`: the number that the tracks, dimers and links of the scene give the first
  image, 1 unless they carry the camera's frame numbers. For a movie of camera frames 51 to
  150 whose tracks are numbered 51 to 150, `first_frame=51`.

Tracks may go on before the first image and after the last, as when the movie is a part of a
longer one: the part in the movie is drawn, and a warning says how many positions are not.

Validation (`validate_scene`) runs first: it converts the scene to its canonical
types and ranges (for example Float64 positions to Float32), hands that canonical
scene to the builder, and throws one `ArgumentError` listing every offending key.
A failing self-test throws before anything is served or written, naming the failed
checks (except for `output=:none`). Warnings also say when track positions lie outside the
image and when the track frames look like the camera's numbers.
"""
function trackview(scene::AbstractDict; kwargs...)
    _trackview(scene, _repl_module(); kwargs...)
end

# Positions in the coordinates of the whole camera chip pass validation over a cropped movie,
# and every ring is then off by the crop's corner: say so when some lie outside the image.
function _warn_outside_image(scene)
    width = Float32(scene["nx"] * scene["pixel_size"])
    height = Float32(scene["ny"] * scene["pixel_size"])
    for (name, set) in (("track", scene),
                        ("ground_truth_tracks", get(scene, "ground_truth_tracks", nothing)))
        isnothing(set) && continue
        total = sum(length, set["track_x"]; init=0)
        outside = sum(zip(set["track_x"], set["track_y"]); init=0) do (xs, ys)
            count(((x, y),) -> !(0 <= x <= width && 0 <= y <= height), zip(xs, ys))
        end
        outside == 0 || @warn "$outside of $total $name positions lie outside the image " *
            "(x from 0 to $width μm, y from 0 to $height μm) and are not seen on it. If the " *
            "movie is a crop of the camera chip, subtract the crop's corner from the positions."
    end
end

# Say how many track positions lie outside the movie, which is ordinary when it is a part of a
# longer one, and also what tracks numbered by the camera look like. When the camera's numbers
# all fit inside the movie, the only sign is that no track is there before the first of them.
function _warn_frames(scene, outside, total, first_frame)
    n_frames, first_number = length(scene["source_frames"]), first(scene["source_frames"])
    if outside > 0
        offset = first_frame != 1 ? "" :
            "; if the track frames are the camera's numbers, give the number of the first " *
            "image" * (first_number > 1 ? ": trackview(scene; first_frame=$first_number)" :
                       ", as in trackview(scene; first_frame=51)")
        @warn "$outside of $total track positions lie before or after the $n_frames images of " *
              "the movie and are not drawn$offset."
    elseif first_frame == 1 < first_number
        sets = (scene, get(scene, "ground_truth_tracks", Dict("track_fine_frames" => [])))
        frames = Iterators.flatten(Iterators.flatten(set["track_fine_frames"] for set in sets))
        earliest = minimum(frames; init=typemax(Int))
        earliest == typemax(Int) || fld(earliest - 1, scene["sub_steps"]) + 1 < first_number ||
            @warn "No track position lies in the first $(first_number - 1) images; if the " *
                "track frames are the camera's numbers, as source_frames are, give the number " *
                "of the first image: trackview(scene; first_frame=$first_number)."
    end
end

# `repl` is the Ship of Tools REPL module (or nothing); tests pass a stand-in.
function _trackview(
    scene::AbstractDict,
    repl;
    output::Symbol=:auto,
    open::Bool=false,
    html=nothing,
    port::Integer=9384,
    link_alpha=identity,
    link_width=2.0,
    size=(1640, 920),
    frame_inspector::Bool=true,
    frame_window::Union{Nothing,Integer,Symbol}=:auto,
    azimuth=-1.22,
    elevation=0.40,
    first_frame::Integer=1,
)
    output in (:auto, :serve, :server, :html, :none) || throw(ArgumentError(
        "output must be :auto, :serve, :server, :html or :none, got :$output"))
    applicable(link_alpha, 0.5f0) || throw(ArgumentError(
        "link_alpha must be a function of the link weight"))
    _check_link_width(link_width)
    1 <= port <= 65535 || throw(ArgumentError(
        "port must be in 1:65535, got $port"))
    isnothing(frame_window) || frame_window === :auto ||
        (frame_window isa Integer && frame_window >= 1) || throw(ArgumentError(
        "frame_window must be at least 1 frame, nothing or :auto, got $(repr(frame_window))"))
    output === :auto && (output = isnothing(repl) ? :html : :serve)
    frame_window === :auto && (frame_window = output in (:serve, :server) ? 10 : nothing)
    output === :serve && isnothing(repl) && throw(ArgumentError(
        "output=:serve needs Main.ShipToolsRepl (a Ship of Tools REPL); " *
        "use :html or :server elsewhere"))

    canonical, outside, total = _movie_part(validate_scene(scene), first_frame)
    _warn_frames(canonical, outside, total, first_frame)
    _warn_outside_image(canonical)
    schema = canonical["schema"]
    figure, axis, controls = build_figure(
        canonical;
        resolution=size,
        azimuth,
        elevation,
        frame_inspector,
        frame_window,
        link_alpha,
        link_width,
    )
    health = controls.self_test()
    health.passed || output === :none || error(
        "trackview control self-test failed before $output: " *
        join(sort(health.failures), ", "),
    )
    versions = (;
        julia=VERSION,
        wglmakie=pkgversion(WGLMakie),
        bonito=pkgversion(Bonito),
    )

    url = nothing
    html_path = nothing
    server = nothing
    if output === :serve
        server = _serve_repl(repl, LivePage(figure), open)
        url = string(server.url)
        @info "trackview served at $url"
    elseif output === :server
        server = Bonito.Server(Bonito.App(LivePage(figure)), "127.0.0.1", Int(port))
        # Bonito moves to the next free port when `port` is taken.
        url = "http://127.0.0.1:$(server.port)/"
        @info "trackview serving at $url\n  target a frontend: " *
              "sot-fe open-url $url --fe <handle>"
    elseif output === :html
        html_path = html === nothing ?
            joinpath(mktempdir(; prefix="trackview_", cleanup=false), "trackview.html") :
            String(html)
        mkpath(dirname(abspath(html_path)))
        # No Julia behind the page: say so on it, and leave the figure as it was after.
        controls.notice[] = STILL_NOTICE
        try
            Bonito.export_static(html_path, _still_app(figure))
        finally
            controls.notice[] = ""
        end
        @info "trackview saved $html_path"
    end
    TrackView(figure, axis, controls, health, schema, url, html_path, versions, server)
end

function trackview(path::AbstractString; kwargs...)
    throw(ArgumentError(
        "trackview takes the scene Dict, not a path; load it first, " *
        "for example `trackview(JLD2.load(\"$path\", \"scene\"))`",
    ))
end
