using Test
using SMLMView
using SMLMView: TrackViewer, TrackView
using WGLMakie
using Downloads

const Makie = WGLMakie.Makie

# Stand-ins for the Ship of Tools REPL module (never defined in Main of a shared kernel).
module StubRepl
struct BrowserView
    url::String
    open::Bool
end
wglshow(figure; open=true) = BrowserView("http://stub.invalid:1/", open)
end
module StubReplOld
struct BrowserView
    url::String
end
wglshow(figure) = BrowserView("http://stub.invalid:2/")
end

example(; kwargs...) = TrackViewer.example_scene(; kwargs...)
include("long/utils/mutations.jl")      # shared with the Long group
build(scene; kwargs...) = trackview(scene; output=:none, kwargs...)
# The launcher with a stand-in Ship of Tools REPL module (or nothing).
launch(scene, repl; kwargs...) = TrackViewer._trackview(scene, repl; kwargs...)
# A link_alpha that is not a function of the weight (it changes after the build), so the
# links_alpha self-test check fails. Validated scenes cannot fail their self-test; this
# keyword is how the tests drive the failure paths.
function unstable_alpha()
    calls = Ref(0)
    weight -> (calls[] += 1; calls[] <= 2 ? 0.5f0 : 0.25f0)
end
luminance(color) = Makie.Colors.Gray(Makie.to_color(color)).val
const OffsetArrays = Makie.OffsetArrays
problems(scene) = try
    TrackViewer.validate_scene(scene); ""
catch e
    e isa ArgumentError ? e.msg : rethrow()
end

# The texts of the key as displayed now.
key_texts(view) = [Makie.to_value(entry.label) for (_, group) in
                   view.controls.key.entrygroups[] for entry in group]

# The figure position (pixels) at which the 3D view of `view` puts a point.
function pixel_of(view, point; float=Float64)
    scene = view.axis.scene
    clip = Makie.Mat4{float}(scene.camera.projectionview[]) *
        (Makie.Mat4{float}(scene.transformation.model[]) * Makie.Vec4{float}(point..., 1))
    (clip[1:2] ./ clip[4] .+ 1) ./ 2 .* Makie.widths(scene.viewport[])
end
# The two ends of a line from `a` to `b` in the browser, as WGLMakie draws `plot`: in Float32,
# and shortened to the clip planes one after the other. Nothing when no part is left.
function drawn_ends(view, plot, a, b)
    scene = view.axis.scene
    model, view_matrix = Makie.Mat4f.((scene.transformation.model[],
                                       scene.camera.projectionview[]))
    ends = [model * Makie.Vec4f(point..., 1) for point in (a, b)]
    for plane in plot.clip_planes[]
        d1, d2 = (sum(plane.normal .* point[1:3]) - plane.distance for point in ends)
        d1 < 0 && d2 < 0 && return nothing
        d1 < 0 && (ends[1] -= d1 * (ends[2] - ends[1]) / (d2 - d1))
        d2 < 0 && (ends[2] -= d2 * (ends[1] - ends[2]) / (d1 - d2))
    end
    map(ends) do point
        clip = view_matrix * point
        (clip[1:2] ./ clip[4] .+ 1) ./ 2 .* Makie.widths(scene.viewport[])
    end
end

# One built view of the default scene, shared by the tests that only read it.
const VIEW0 = build(example())

@testset "TrackViewer" begin
    @testset "truth, colour matches and links" begin
        view = VIEW0
        @test view isa TrackView
        @test view.health.passed
        @test isempty(view.health.failures)
        @test all(values(view.health.checks))
        @test Set(keys(view.health.checks)) == Set([
            :reset_camera, :top_view, :control_hitboxes, :frame_selection,
            :highlight_toggle, :haze, :track_id_toggle, :trajectory_source_toggle,
            :trajectory_source_2d_sync, :trajectory_source_3d_sync, :color_mode_toggle,
            :follow_track, :root_canvas_route, :roi_changes, :roi_3d_sync,
            :frame_dots_3d_sync, :links_drawn, :links_alpha, :links_width,
            :links_toggle, :links_found_source_only, :matched_trajectory_colors,
            :found_trajectory_colors_unique,
        ])
        @test view.schema == "trackview/1"
        @test isnothing(view.url) && isnothing(view.html)
        @test view.controls.inspector.has_ground_truth
        @test view.versions.julia == VERSION
        @test occursin("23 checks passed", sprint(show, MIME("text/plain"), view))
        @test occursin("TrackView", sprint(show, view))
    end

    @testset "frame slider: a click selects the frame drawn there" begin
        insp = build(example()).controls.inspector
        n = Int(insp.slider_axis.limits[][2] - 0.5)  # the axis spans 0.5 .. n + 0.5
        bb = insp.slider_axis.layoutobservables.computedbbox[]
        click(x) = insp.select_frame_at(Makie.Point2f(bb.origin[1] + (x - 0.5) / n * bb.widths[1],
                                                      bb.origin[2] + bb.widths[2] / 2))
        hits = [(click(f + d); insp.selected_frame[] == f) for f in 1:n, d in (-0.4, -0.2, 0.0, 0.2, 0.4)]
        @test n == 10
        @test all(hits)
        click(0.5); @test insp.selected_frame[] == 1
        click(n + 0.5); @test insp.selected_frame[] == n
    end

    @testset "no truth" begin
        view = build(example(; truth=false))
        @test view.health.passed
        names = Set(target.name for target in view.controls.targets)
        @test isdisjoint(names, (:trajectory_source, :color_mode))    # nothing to compare
        @test !view.controls.inspector.has_ground_truth
        @test !any(startswith("trajectory_source")(string(k))
                   for k in keys(view.health.checks))
        @test !haskey(view.health.checks, :matched_trajectory_colors)
        @test all(get(view.health.checks, k, false) for k in
                  (:links_drawn, :links_alpha, :links_width, :links_toggle))
        @test !haskey(view.health.checks, :links_found_source_only)
    end

    @testset "dimers and frame_inspector=false" begin
        view = build(example(; dimers=true))
        @test view.health.passed
        @test !isempty(view.controls.dimer_plots)
        @test any(contains("dimer"), key_texts(view))
        @test isempty(VIEW0.controls.dimer_plots)
        @test !any(contains("dimer"), key_texts(VIEW0))
        bare = build(example(; dimers=true); frame_inspector=false)
        @test bare.health.passed
        @test isnothing(bare.controls.inspector)
        @test Set(keys(bare.health.checks)) ==
              Set([:reset_camera, :top_view, :control_hitboxes, :links_drawn, :links_alpha,
                   :links_width, :links_toggle, :matched_trajectory_colors,
                   :found_trajectory_colors_unique])
    end

    @testset "labels" begin
        @test VIEW0.controls.title_text == "example scene"
        @test VIEW0.controls.raw_text == "camera data; white is 100 photons or more"
        @test VIEW0.controls.raw_text in key_texts(VIEW0)
        scene = example()
        delete!(scene, "title")
        scene["raw_intensity_unit"] = "counts"
        view = build(scene)
        @test view.controls.title_text == "Tracks over raw camera data"
        @test occursin("100 counts", view.controls.raw_text)
        inspector = view.controls.inspector
        @test view.controls.summary_text ==
              "The tracker found 3 tracks; there are 3 true tracks.  2 of them pair up " *
              "(within 0.2 μm).  Of the tracker's other 1, 0 follow true molecules " *
              "(pieces or switches), 1 follow none.  (found: example found; true: example truth)"
        @test inspector.frame_title[] == "Camera image, frame 5 of 10"
        # frame 5: found tracks 1 and 3; true track 1 (track 2 has a gap, the third ended)
        @test inspector.frame_counts[] ==
              "In this frame: 1 true molecule, 1 found, 0 missed (×), 1 false"
        @test occursin("click a ring", inspector.selected_track_text[])
        inspector.selected_track[] = 1
        text = inspector.selected_track_text[]
        @test occursin("in yellow: found track T1, trajectory id 1, frames 1 to 10", text)
        @test occursin("Paired with true track M1 (id 101).", text)
        @test occursin("It lies on M1 (frames 1 to 10).", text)
        inspector.selected_track[] = 3
        text = inspector.selected_track_text[]
        @test occursin("only in frame 5", text) && occursin("Paired with no true track", text)
        @test occursin("It lies on no true molecule", text)
        inspector.selected_track[] = 2
        @test occursin("no position in this frame", inspector.selected_track_text[])
        inspector.toggle_trajectory_source()
        @test inspector.selected_track[] == 0          # the other set has other tracks
        inspector.selected_track[] = 1
        @test occursin("true track M1, trajectory id 101,", inspector.selected_track_text[])
        @test occursin("Paired with found track T1", inspector.selected_track_text[])
        inspector.selected_track[] = 3
        @test occursin("Paired with no found track", inspector.selected_track_text[])
        # nothing written for the programmer, and no private abbreviations
        for text in (key_texts(view)..., view.controls.summary_text, inspector.frame_counts[])
            @test !occursin(r"backend|browser|calibrated|q=|\bGT\b|\bMAP\b|FOUND|ROI", text)
        end
        # source frame numbers that are not 1:T are shown with the position in the movie
        scene["source_frames"] = collect(101:110)
        inspector = build(scene).controls.inspector
        @test inspector.frame_title[] == "Camera image, frame 105 (5 of 10)"
        inspector.selected_track[] = 1
        @test occursin("frames 101 to 110", inspector.selected_track_text[])
    end

    @testset "schema declaration" begin
        scene = example()
        @test TrackViewer.scene_schema(scene) == "trackview/1"
        delete!(scene, "schema")
        @test_logs (:info, r"schema") TrackViewer.scene_schema(scene)
        @test TrackViewer.validate_scene(scene)["schema"] == "trackview/1"
        for declared in ("trackview/2", nothing, Symbol("trackview/1"), 1, "")
            scene["schema"] = declared
            err = try; build(scene); nothing; catch e; e; end
            @test err isa ArgumentError
            @test occursin("unsupported trackview schema", err.msg)
            @test occursin("trackview/1", err.msg)
        end
        @test TrackViewer.validate_scene(example())["schema"] == "trackview/1"
        undeclared = example(); delete!(undeclared, "schema")
        @test TrackViewer.validate_scene(undeclared)["schema"] == "trackview/1"
    end

    @testset "validation" begin
        for kw in ((;), (; truth=false), (; links=false), (; dimers=true))
            @test TrackViewer.validate_scene(example(; kw...)) isa Dict{String,Any}
        end
        # the canonical scene is new, canonical-typed arrays are reused, the input is kept
        scene = example()
        scene["pixel_size"] = 0.1f0
        scene["raw_xyz"] = Float64.(scene["raw_xyz"])
        scene["track_x"] = [Float64.(path) for path in scene["track_x"]]
        before = deepcopy(scene)
        canonical = TrackViewer.validate_scene(scene)
        @test scene == before
        @test canonical !== scene
        @test canonical["pixel_size"] isa Float64
        @test canonical["raw_xyz"] isa Matrix{Float32}
        @test canonical["track_x"] isa Vector{Vector{Float32}}
        @test canonical["raw_scaled_intensity"] === scene["raw_scaled_intensity"]
        @test canonical["links"] !== scene["links"]
        @test canonical["links"]["w"] === scene["links"]["w"]
        @test canonical["trajectory_color_matches"] isa
              Vector{@NamedTuple{truth_id::Int, estimate_id::Int}}
        @test build(scene).health.passed

        scene = example(); delete!(scene, "nx")
        err = try; build(scene); nothing; catch e; e; end
        @test err isa ArgumentError && occursin("missing key nx", err.msg)

        scene = example()
        scene["raw_scaled_intensity"] = scene["raw_scaled_intensity"][1:end-1]
        scene["track_y"][1] = scene["track_y"][1][1:end-1]
        scene["track_colors"] = scene["track_colors"][1:2, :]
        scene["pixel_size"] = -1.0
        scene["links"]["w"] = scene["links"]["w"][1:2]
        truth = scene["ground_truth_tracks"]
        truth["track_x"] = truth["track_x"][1:2]
        message = problems(scene)
        for text in ("raw_scaled_intensity", "track_x, track_y, track_z", "track_colors",
                     "pixel_size", "links: arrays", "ground_truth_tracks: track_x")
            @test occursin(text, message)
        end

        scene = example(; truth=false)
        scene["trajectory_color_matches"] = [(; truth_id=1, estimate_id=1)]
        message = problems(scene)
        @test occursin("trajectory_color_matches needs ground_truth_tracks", message)
        @test occursin("trajectory_color_match_gate", message)

        scene = example(; dimers=true)
        scene["dimer_labels"] = String[]
        @test occursin("dimer", problems(scene))
        scene = example(; dimers=true)
        scene["dimer_track_indices"] = [1.5 2.0]           # was an InexactError
        @test occursin("dimer_track_indices", problems(scene))
        scene = example(; dimers=true)
        delete!(scene, "dimer_track_ids")                   # required with an episode
        @test occursin("required when the set has dimer episodes", problems(scene))
        scene = example(; dimers=true)
        scene["dimer_x"][1] = scene["dimer_x"][1][1:2]
        @test occursin("dimer episode 1", problems(scene))

        # values the builder exponentiates or divides by
        scene = example(); scene["raw_scaled_intensity"][1] = -0.1f0
        @test occursin("raw_scaled_intensity", problems(scene))
        scene = example(); scene["raw_scaled_intensity"][1] = NaN32
        @test occursin("raw_scaled_intensity", problems(scene))
        scene = example(); scene["track_colors"][1, 1] = 2f0
        @test occursin("track_colors", problems(scene))
        scene = example(); scene["raw_alpha_gamma"] = 0
        @test occursin("raw_alpha_gamma", problems(scene))

        # integers the builder cannot hold as Int, derived extents, link weights
        for key in ("track_ids", "matched_other_ids")
            for bad in (typemax(UInt64), big(2)^100)
                scene = example(; truth=false)
                scene[key] = [bad, 2, 3]
                @test occursin(key, problems(scene))
            end
        end
        scene = example(; dimers=true)
        scene["dimer_track_ids"] = reshape([typemax(UInt64), 2], 1, 2)
        @test occursin("dimer_track_ids", problems(scene))
        for size in (1e-100, 1e100)
            scene = example(); scene["pixel_size"] = size
            @test occursin("pixel_size", problems(scene))
        end
        scene = example(); scene["links"]["w"][2] = -0.3f0
        @test occursin("links: w", problems(scene))
        @test_throws ArgumentError build(scene; link_alpha=sqrt)
        scene = example(); scene["raw_quantile"] = 2
        scene["raw_normalization_quantile"] = 2
        @test occursin("raw_normalization_quantile", problems(scene))
        scene = example(); scene["track_ids"] = [1, 1, 2]
        @test occursin("track_ids must be unique", problems(scene))

        # text must be valid UTF-8 (Makie's text layout throws on it), also for a String
        # that is already of the canonical type and for Vector{String}
        scene = example(); scene["title"] = String(UInt8[0xff])
        @test occursin("title must be", problems(scene))
        @test occursin("valid UTF-8", problems(scene))
        scene = example(; truth=false)
        scene["track_labels"] = ["a", String(UInt8[0xc3, 0x28]), "c"]
        @test occursin("track_labels", problems(scene))

        @test_throws ArgumentError trackview("scene.jld2")
        @test_throws ArgumentError trackview(example(); output=:bogus)
        @test_throws ArgumentError trackview(example(); output=:none, link_alpha=3)
        @test_throws ArgumentError trackview(example(); output=:none, link_width=-1)
        @test_throws ArgumentError trackview(example(); output=:none, link_width="wide")
    end

    @testset "track metadata" begin
        for (key, bad) in (("matched_other_ids", ["a", "b", "c"]),
                           ("matched_other_ids", [1, 2]),
                           ("track_ids", ["a", "b", "c"]),
                           ("track_labels", [1, 2, 3]),
                           ("track_labels", ["a"]))
            for set in (:found, :truth)
                scene = example()
                target = set === :found ? scene : scene["ground_truth_tracks"]
                target[key] = bad
                @test occursin(key, problems(scene))
            end
        end
        # a valid scene: selecting every track in both sets cannot throw
        inspector = VIEW0.controls.inspector
        for source in (:found, :ground_truth)
            VIEW0.controls.trajectory_source[] === source || inspector.toggle_trajectory_source()
            for track in 0:3
                inspector.selected_track[] = track
                @test inspector.selected_track_text[] isa String
            end
        end
        inspector.toggle_trajectory_source()        # back to found, nothing selected
        inspector.selected_track[] = 0
    end

    @testset "default track ids" begin
        # no track_ids in either set: ids are 1:n_tracks, so the matches are 1 and 2
        scene = example()
        delete!(scene, "track_ids")
        delete!(scene["ground_truth_tracks"], "track_ids")
        scene["trajectory_color_matches"] = [(; truth_id=1, estimate_id=1),
                                             (; truth_id=2, estimate_id=2)]
        view = build(scene)
        @test view.health.passed
        @test view.health.checks[:matched_trajectory_colors]
        # ids in the truth set only
        scene = example()
        delete!(scene, "track_ids")
        scene["trajectory_color_matches"] = [(; truth_id=101, estimate_id=1)]
        @test build(scene).health.passed
        # an id the set does not have is rejected before the build
        scene["trajectory_color_matches"] = [(; truth_id=101, estimate_id=7)]
        @test_throws ArgumentError build(scene)
    end

    @testset "raw render modes and sub-steps" begin
        scene = example()                                         # default "thresholded"
        for key in ("raw_render_mode", "raw_normalization_quantile",
                    "raw_normalization_high")
            delete!(scene, key)
        end
        message = try; TrackViewer.validate_scene(scene); ""; catch e; e.msg; end
        @test occursin("raw_threshold", message) && occursin("raw_quantile", message)
        scene["raw_threshold"] = 12.3
        scene["raw_quantile"] = 0.98
        view = build(scene)
        @test view.health.passed
        @test view.controls.raw_text ==
              "camera data: the brightest 2.0%, above 12.3 photons"

        # sub_steps = 2: every frame has two model steps, z = (step - 0.5)/2 + 0.5
        base = example()
        scene = example()
        scene["sub_steps"] = 2
        for set in (scene, scene["ground_truth_tracks"])
            fine = [repeat(frames, inner=2) .* 2 .- repeat([1, 0], length(frames))
                    for frames in set["track_fine_frames"]]
            set["track_fine_frames"] = fine
            set["track_z"] = [Float32.((steps .- 0.5) ./ 2 .+ 0.5) for steps in fine]
            for key in ("track_x", "track_y")
                set[key] = [repeat(path, inner=2) for path in set[key]]
            end
        end
        scene["links"] = base["links"]
        view = build(scene)
        @test view.health.passed
        frame_points = view.controls.inspector.frame_track_sets[:found].frame_points
        base_points = VIEW0.controls.inspector.frame_track_sets[:found].frame_points
        @test length.(frame_points) == 2 .* length.(base_points)
        @test extrema(scene["track_z"][1]) == (0.75f0, 10.25f0)
        # the gap between frames 3 and 6 is a gap in steps too (dashed segment)
        @test !isempty(view.controls.track_render_sets[:found].gap_points)
    end

    @testset "failed self-test blocks the output" begin
        scene = example()
        view = build(scene; link_alpha=unstable_alpha())
        @test !view.health.passed
        @test :links_alpha in Symbol.(view.health.failures)
        @test occursin("FAILED", sprint(show, MIME("text/plain"), view))
        path = joinpath(mktempdir(), "never.html")
        err = try
            trackview(scene; output=:html, html=path, link_alpha=unstable_alpha(),
                      frame_inspector=false)
            nothing
        catch e
            e
        end
        @test err isa ErrorException
        @test occursin("links_alpha", err.msg)
        @test !isfile(path)
    end

    @testset "links mapping" begin
        links_of(view) = view.controls.links_plot
        drawn_w = Float32[0.3, 0.5]                     # the on_map = false links
        alphas(view) = [c.alpha for c in links_of(view).color[]][1:2:end]
        plot = links_of(VIEW0)
        @test alphas(VIEW0) ≈ drawn_w
        @test plot.linewidth[] == 2.0
        # sqrt opacity and a per-segment width in one build
        view = build(example(); link_alpha=sqrt, link_width=w -> 0.5 + 3w)
        @test view.health.passed
        @test alphas(view) ≈ sqrt.(drawn_w)
        expected = Float32[0.5 + 3 * 0.3, 0.5 + 3 * 0.3, 0.5 + 3 * 0.5, 0.5 + 3 * 0.5]
        @test links_of(view).linewidth[] ≈ expected
        # the other mappings are checked on the helpers (the builds above run the same ones)
        @test TrackViewer._link_alpha(w -> max(w, 0.4), 0.3f0) == 0.4f0
        @test TrackViewer._link_alpha(w -> max(w, 0.4), 0.5f0) == 0.5f0
        @test TrackViewer._link_widths(3, drawn_w) == 3f0
        # the opacity is clamped to [0, 1]
        @test TrackViewer._link_alpha(w -> 5w, 0.5) == 1
        @test TrackViewer._link_alpha(w -> -w, 0.5) == 0
        err = try; TrackViewer._link_alpha(w -> NaN, 0.5f0); nothing; catch e; e; end
        @test err isa ArgumentError && occursin("link_alpha(0.5)", err.msg)
        @test_throws ArgumentError TrackViewer._link_alpha(w -> Inf, 0.5f0)
        # a negative or non-finite width is an ArgumentError: scalar, or function result
        # naming the weight (end to end once, the rest on the helper)
        @test_throws ArgumentError build(example(); link_width=-0.5)
        err = try; TrackViewer._link_width(w -> 1 - 4w, 0.3f0); nothing; catch e; e; end
        @test err isa ArgumentError && occursin("link_width(0.3)", err.msg)
        @test_throws ArgumentError TrackViewer._link_width(w -> NaN, 0.3f0)
        @test_throws ArgumentError TrackViewer._link_width(Inf, 0.3f0)
        # no links: no layer, no link checks
        view = build(example(; links=false))
        @test isnothing(view.controls.links_plot)
        @test !haskey(view.health.checks, :links_width)
    end

    @testset "output routes" begin
        scene = example()
        light(; kwargs...) = (; frame_inspector=false, kwargs...)
        mktempdir() do dir
            path = joinpath(dir, "sub", "scene.html")
            view = trackview(scene; output=:html, html=path, light()...)
            @test view.html == path && isfile(path) && filesize(path) > 10_000
            @test occursin("<html", lowercase(first(read(path, String), 2000)))
            @test isnothing(view.url)
        end

        # ports outside 1:65535 are rejected; any Integer type in range serves (below)
        for port in (0, -1, 65536)
            @test_throws ArgumentError trackview(scene; output=:server, port, light()...)
        end

        # :server answers GET / with 200; Bonito moves on when the port is taken
        function get_status(url)
            status = 0
            for _ in 1:50
                status = try
                    Downloads.request(url; throw=false, timeout=5).status
                catch
                    0
                end
                status == 200 && break
                sleep(0.1)
            end
            status
        end
        first_view = trackview(scene; output=:server, port=UInt16(rand(30000:45000)),
                               light()...)
        try
            @test first_view.url == "http://127.0.0.1:$(first_view.server.port)/"
            @test get_status(first_view.url) == 200
            taken = first_view.server.port
            second = trackview(scene; output=:server, port=Int32(taken), light()...)
            try
                @test second.server.port != taken
                @test second.url == "http://127.0.0.1:$(second.server.port)/"
                @test get_status(second.url) == 200
            finally
                close(second)
            end
        finally
            close(first_view)
        end
    end

    @testset "serve through Ship of Tools" begin
        scene = example()
        light = (; frame_inspector=false)
        view = launch(scene, StubRepl; light...)                  # :auto picks :serve
        @test view.url == "http://stub.invalid:1/"
        @test view.server isa StubRepl.BrowserView && !view.server.open
        @test isnothing(view.html)
        @test launch(scene, StubRepl; output=:serve, open=true, light...).server.open
        # a REPL whose wglshow has no `open` keyword
        err = try; launch(scene, StubReplOld; light...); nothing; catch e; e; end
        @test err isa ArgumentError && occursin("open=false", err.msg)
        old = launch(scene, StubReplOld; open=true, light...)
        @test old.url == "http://stub.invalid:2/"
        # a failing self-test never reaches wglshow
        @test_throws ErrorException launch(scene, StubRepl; output=:serve,
                                            link_alpha=unstable_alpha(), light...)
        # no REPL: :auto picks :html, :serve is an error
        view = launch(scene, nothing; light...)
        @test !isnothing(view.html) && isnothing(view.url)
        # html=nothing: a fresh trackview_* folder that is not deleted at exit
        @test isfile(view.html) && endswith(view.html, ".html")
        @test startswith(basename(dirname(view.html)), "trackview_")
        @test_throws ArgumentError launch(scene, nothing; output=:serve, light...)
    end

    @testset "global theme and dark figure" begin
        before = Makie.current_default_theme()[:backgroundcolor][]
        view = VIEW0
        @test Makie.current_default_theme()[:backgroundcolor][] == before
        @test luminance(before) > 0.5                  # the session default stays light
        @test luminance(view.axis.xlabelcolor[]) > 0.3  # the figure is dark: light text
        @test luminance(view.figure.scene.backgroundcolor[]) < 0.2
    end

    @testset "positions within the padded box" begin
        # box B = [0, X] x [0, Y] x [0.5, T + 0.5]; positions may lie in B grown by its size
        scene = example()
        X, Y = 16 * 0.1, 12 * 0.1
        scene["links"]["x0"][2] = -1f8
        scene["links"]["x1"][2] = 1f8
        message = problems(scene)
        @test occursin("links: x0", message) && occursin("links: x1", message)
        scene = example()
        truth = scene["ground_truth_tracks"]
        truth["track_x"][1][1] = 3f38
        truth["track_x"][2][1] = -3f38
        @test occursin("ground_truth_tracks: track_x", problems(scene))
        scene = example(; dimers=true)
        scene["dimer_y"][1][1] = 3 * Float32(Y)
        @test occursin("dimer_y", problems(scene))
        scene = example(); scene["raw_xyz"][1, 1] = Float32(3X)
        @test occursin("raw_xyz", problems(scene))
        scene = example(); scene["raw_xyz"][1, 3] = -50f0
        @test occursin("raw_xyz", problems(scene))

        # positions exactly on a bound (Float64, converted like the bounds) are accepted,
        # and a link from x = -X to 2X draws from 0 to X
        scene = example()
        links = scene["links"]
        for key in ("x0", "x1", "y0", "y1")
            links[key] = Float64.(links[key])
        end
        links["x0"][2], links["x1"][2] = -X, 2X
        links["y0"][2] = links["y1"][2] = Y / 2
        scene["track_x"] = [Float64.(path) for path in scene["track_x"]]
        scene["track_x"][1][1] = 2X
        @test problems(scene) == ""
        view = build(scene)
        @test view.health.passed
        drawn = drawn_ends(view, view.controls.links_plot, view.controls.links_plot[1][][1:2]...)
        x0, x1 = Float64(Float32(-X)), Float64(Float32(2X))
        y = Float64(Float32(Y / 2))
        z0, z1 = Float64(links["z0"][2]), Float64(links["z1"][2])
        at(x) = (x, y, z0 + (x - x0) / (x1 - x0) * (z1 - z0))
        for (pixel, x) in zip(drawn, (0.0, X))
            @test all(abs.(pixel .- pixel_of(view, at(x))) .<= 0.05)
        end
    end

    @testset "clip helper against Float64" begin
        # an independent Float64 Liang-Barsky, compared on random segments in the padded
        # box against ROIs inside the box (no builds)
        function reference(a, b, roi)
            d = b .- a
            t0, t1 = 0.0, 1.0
            for (p, q) in ((-d[1], a[1] - roi[1]), (d[1], roi[2] - a[1]),
                           (-d[2], a[2] - roi[3]), (d[2], roi[4] - a[2]))
                if p == 0
                    q < 0 && return nothing
                else
                    r = q / p
                    p < 0 ? (t0 = max(t0, r)) : (t1 = min(t1, r))
                    t0 <= t1 || return nothing
                end
            end
            (a .+ t0 .* d, a .+ t1 .* d)
        end
        # a seeded 64-bit LCG (uniform in [0, 1)), so the test needs no extra dependency
        state = Ref(UInt64(20261004))
        uniform() = (state[] = state[] * 6364136223846793005 + 1442695040888963407;
                     Float64(state[] >> 11) / 2^53)
        worst = 0.0
        problems_found = String[]
        for _ in 1:10^4
            X, Y = 10.0^(floor(Int, 7uniform()) - 3), 10.0^(floor(Int, 7uniform()) - 3)
            T = 100
            point() = Float32.((X * (3uniform() - 1), Y * (3uniform() - 1),
                                0.5 - T + 3T * uniform()))
            a, b = Point3f(point()...), Point3f(point()...)
            width, height = X * 10.0^(-3uniform()), Y * 10.0^(-3uniform())
            x_low, y_low = (X - width) * uniform(), (Y - height) * uniform()
            roi = Float32.((x_low, x_low + width, y_low, y_low + height))
            helper = TrackViewer._clip_segment(a, b, (roi..., -Inf32, Inf32))
            expected = reference(Float64.(a), Float64.(b), Float64.(roi))
            extents = (X, Y, Float64(T))
            relative(u, v) = maximum(abs.(Float64.(u) .- v) ./ extents)
            if !isnothing(helper) && any(!isfinite, vcat(Float64.(helper[1]),
                                                         Float64.(helper[2])))
                push!(problems_found, "NaN or Inf endpoint")
            elseif isnothing(helper) != isnothing(expected)
                kept = isnothing(helper) ? expected : helper
                length_kept = relative(kept[2], Float64.(kept[1]))
                length_kept <= 1e-5 ||
                    push!(problems_found, "clipped away or kept: length $length_kept")
            elseif !isnothing(helper)
                error_ = max(relative(helper[1], expected[1]),
                             relative(helper[2], expected[2]))
                worst = max(worst, error_)
                error_ <= 1e-5 || push!(problems_found, "endpoint error $error_")
            end
        end
        @test isempty(problems_found)
        @test worst <= 1e-5
    end

    @testset "frame bounds" begin
        # T = 10: sub_steps * T <= 10^6; the frames of tracks and dimers have no bounds
        scene = example(); scene["sub_steps"] = 10^5
        @test TrackViewer.validate_scene(scene) isa Dict
        scene["sub_steps"] = 10^5 + 1
        @test occursin("sub_steps", problems(scene))
        scene["sub_steps"] = typemax(Int)
        @test occursin("sub_steps", problems(scene))     # the product overflows
        scene = example(; dimers=true)
        scene["track_fine_frames"][1][1] = typemin(Int)
        scene["dimer_fine_frames"][1][1] = typemax(Int)
        scene["track_z"][1][1] = 1f30
        @test problems(scene) == ""
    end

    # The rings of the found tracks, frame by frame; and a scene with every frame number of its
    # tracks, dimers and links raised by `shift`.
    rings(view) = map(1:10) do frame
        view.controls.inspector.set_frame(frame)
        copy(view.controls.inspector.marks[].rings)
    end
    function numbered(scene, shift)
        scene = deepcopy(scene)
        raise(paths) = [path .+ eltype(path)(shift) for path in paths]
        for set in (scene, scene["ground_truth_tracks"]), key in ("track_fine_frames", "track_z")
            set[key] = raise(set[key])
        end
        for key in ("dimer_fine_frames", "dimer_z")
            scene[key] = raise(scene[key])
        end
        for key in ("z0", "z1")
            scene["links"][key] = scene["links"][key] .+ Float32(shift)
        end
        scene
    end
    warn = Base.CoreLogging.Warn

    @testset "tracks that go on before and after the movie" begin
        # The first track gets 90 positions after the last image and 5 before the first.
        scene = example(; dimers=true)
        plain = @test_logs min_level=warn build(scene)
        long = deepcopy(scene)
        for (key, before, after) in (("track_x", fill(0.3f0, 5), fill(1.2f0, 90)),
                ("track_y", fill(0.9f0, 5), fill(0.9f0, 90)),
                ("track_z", Float32.(-4:0), Float32.(11:100)),
                ("track_fine_frames", collect(-4:0), collect(11:100)))
            long[key][1] = vcat(before, long[key][1], after)
        end
        view = @test_logs((:warn, r"^95 of 131 track positions lie before or after the 10 im" *
            r"ages of the movie and are not drawn; .*trackview\(scene; first_frame=51\)\.$"),
            min_level=warn, build(long))
        @test view.health.passed
        @test rings(view) == rings(plain)
        @test view.controls.summary_text == plain.controls.summary_text
        @test length(long["track_x"][1]) == 105                 # the caller's scene is as it was

        # Everything after the movie: nothing is drawn, and nothing is counted as found.
        view = @test_logs((:warn, r"^36 of 36 track positions"), min_level=warn,
            build(numbered(scene, 1000)))
        @test view.health.passed
        @test all(isempty, rings(view))
        @test occursin("found 0 tracks; there are 0 true tracks", view.controls.summary_text)
    end

    @testset "tracks numbered as the camera numbers its frames" begin
        scene = example(; dimers=true)
        scene["source_frames"] = collect(6:15)
        plain = @test_logs min_level=warn build(scene)
        camera = numbered(scene, 5)
        @test_logs((:warn, r"^\d+ of 36 track positions .*trackview\(scene; first_frame=6\)\.$"),
            min_level=warn, build(camera))
        # The call it names gives the picture of the right scene, without a warning.
        view = @test_logs min_level=warn build(camera; first_frame=6)
        @test view.health.passed
        @test rings(view) == rings(plain)
        part(scene, first_frame) = TrackViewer._movie_part(
            TrackViewer.validate_scene(scene), first_frame).scene
        @test isequal(part(camera, 6), part(scene, 1))      # dimers, links and truth too

        # with model steps between the frames
        fine = deepcopy(scene); fine["sub_steps"] = 2
        for set in (fine, fine["ground_truth_tracks"])
            set["track_fine_frames"] = [2 .* path .- 1 for path in set["track_fine_frames"]]
        end
        shifted = deepcopy(fine)
        for set in (shifted, shifted["ground_truth_tracks"])
            set["track_fine_frames"] = [path .+ 10 for path in set["track_fine_frames"]]
            set["track_z"] = [path .+ 5f0 for path in set["track_z"]]
        end
        @test part(shifted, 6)["track_fine_frames"] == part(fine, 1)["track_fine_frames"]
        @test part(shifted, 6)["track_z"] == part(fine, 1)["track_z"]

        # numbers that all fit inside the movie: no track is there before the first of them
        scene = example()
        scene["source_frames"] = collect(3:12)
        @test_logs min_level=warn build(scene)
        for set in (scene, scene["ground_truth_tracks"])
            set["track_fine_frames"] = [max.(path, 3) for path in set["track_fine_frames"]]
        end
        @test_logs((:warn, r"^No track position lies in the first 2 images; .*first_frame=3\)"),
            min_level=warn, build(scene))
    end

    @testset "positions outside the image are counted in a warning" begin
        @test_logs min_level=Base.CoreLogging.Warn build(example())
        # the coordinates of the whole chip over a movie cropped 10 pixels in: x is 1 um too large
        scene = example()
        scene["track_x"] = [path .+ 1f0 for path in scene["track_x"]]
        total = sum(length, scene["track_x"])
        outside = count(>(1.6f0), reduce(vcat, scene["track_x"]))
        @test 0 < outside
        @test_logs((:warn, Regex("^$outside of $total track positions lie outside the image")),
            min_level=Base.CoreLogging.Warn, build(scene))
    end

    @testset "colour rules" begin
        scene = example()                               # found 1 matches truth 101
        scene["track_colors"][1, :] = Float32[0.5, 0.5, 0.5]
        message = problems(scene)
        @test occursin("trajectory_color_matches", message)
        @test occursin("same track_colors row", message)
        scene = example()                               # a duplicate found colour
        scene["track_colors"][3, :] = scene["track_colors"][2, :]
        @test occursin("track_colors", problems(scene))
        scene = example(; truth=false)                  # no matches: duplicates are fine
        scene["track_colors"][3, :] = scene["track_colors"][2, :]
        @test problems(scene) == ""
    end

    @testset "zoom floor" begin
        # The promise covers ROI spans of at least 1e-4 of the box per axis (a narrower
        # zoom exceeds Float32 resolution). At exactly that span a crossing link is still
        # drawn to within a pixel of its ends in an independent Float64 clip.
        X, Y = 16 * 0.1, 12 * 0.1
        scene = example()
        links = scene["links"]
        for key in ("x0", "x1", "y0", "y1")
            links[key] = Float64.(links[key])
        end
        links["x0"][2], links["x1"][2] = -X, 2X
        links["y0"][2] = links["y1"][2] = Y / 2
        view = build(scene)
        view.controls.inspector.set_roi(     # centred in the box, span 1e-4 of it per axis
            (0.5X - 0.5e-4X, 0.5X + 0.5e-4X, 0.5Y - 0.5e-4Y, 0.5Y + 0.5e-4Y))
        roi = Float64.(view.controls.roi_bounds[])
        @test roi[2] - roi[1] >= 1e-4 * X * (1 - 1e-3)
        @test roi[4] - roi[3] >= 1e-4 * Y * (1 - 1e-3)
        drawn = drawn_ends(view, view.controls.links_plot, view.controls.links_plot[1][][1:2]...)
        a = Float64.((Float32(-X), Float32(Y / 2), links["z0"][2]))
        b = Float64.((Float32(2X), Float32(Y / 2), links["z1"][2]))
        # Float64 Liang-Barsky of the (constant-y) link against the ROI in effect
        inside_y = roi[3] <= a[2] <= roi[4]
        @test inside_y
        t0 = (roi[1] - a[1]) / (b[1] - a[1])
        t1 = (roi[2] - a[1]) / (b[1] - a[1])
        expected = (a .+ t0 .* (b .- a), a .+ t1 .* (b .- a))
        @test !isnothing(drawn) && hypot((drawn[2] .- drawn[1])...) > 100
        for (pixel, want) in zip(drawn, expected)
            @test hypot((pixel .- pixel_of(view, want))...) <= 1
        end
    end

    @testset "schema problems are collected with the others" begin
        scene = example()
        scene["schema"] = "trackview/2"
        scene["nx"] = 0
        scene["links"]["w"][2] = -0.5f0
        message = problems(scene)
        @test occursin("unsupported trackview schema", message)
        @test occursin("nx must be", message)
        @test occursin("links: w must be", message)
        @test occursin("3 problems", message)
        err = try; build(scene); nothing; catch e; e; end
        @test err isa ArgumentError && err.msg == message
    end

    @testset "canonical containers" begin
        # every value of the canonical scene has exactly its table type, on all fixtures
        for scene in (example(), example(; truth=false), example(; links=false),
                      example(; dimers=true), comprehensive_scene())
            @test isempty(canonical_type_violations(TrackViewer.validate_scene(scene)))
        end

        # OffsetArrays, views and ranges are copied into one-based arrays, then build
        scene = example()
        original = deepcopy(scene)
        scene["raw_xyz"] = OffsetArrays.OffsetArray(scene["raw_xyz"], 5, 3)
        scene["source_frames"] = OffsetArrays.OffsetVector(scene["source_frames"], -4)
        scene["track_ids"] = OffsetArrays.OffsetVector(scene["track_ids"], 7)
        scene["matched_other_ids"] =
            OffsetArrays.OffsetVector(scene["matched_other_ids"], 2)
        paths = Vector{Any}(scene["track_x"])
        paths[1] = OffsetArrays.OffsetVector(scene["track_x"][1], 3)
        scene["track_x"] = paths
        scene["track_colors"] = Base.view(scene["track_colors"], :, :)
        canonical = TrackViewer.validate_scene(scene)
        @test isempty(canonical_type_violations(canonical))
        for key in ("raw_xyz", "source_frames", "track_ids", "matched_other_ids",
                    "track_colors")
            @test canonical[key] == original[key]
            @test axes(canonical[key]) == axes(original[key])
        end
        @test canonical["track_x"][1] == original["track_x"][1]
        @test axes(canonical["track_x"][1]) == axes(original["track_x"][1])
        view = build(scene)
        @test view.health.passed
        @test isempty(pick_every_track(view, "offset arrays"))
        # a range is a Vector{Int} too
        scene = example()
        scene["source_frames"] = 1:10
        @test TrackViewer.validate_scene(scene)["source_frames"] isa Vector{Int}
    end

    @testset "the fixtures cover every key of the tables" begin
        fixtures = sweep_fixtures()
        covered = Set(path for fixture in fixtures for path in key_paths(fixture))
        @test isempty(setdiff(table_key_paths(), covered))
        # the comprehensive scene builds with every optional part switched on
        view = build(comprehensive_scene())
        @test view.health.passed
        @test isempty(pick_every_track(view, "comprehensive"))
    end

    @testset "validated scenes build (mutation sweep)" begin
        # Every mutation of every key of both fixtures: validate_scene throws an
        # ArgumentError, or else returns a canonical scene (each value exactly its table
        # type). The Long group builds every accepted mutation and runs its self-test.
        violations = String[]
        accepted = 0
        rejected = 0
        for base in sweep_fixtures()
            for (name, scene) in mutated_scenes(base)
                verdict = validation_outcome(scene)
                if verdict === :rejected
                    rejected += 1
                elseif verdict === :accepted && occursin("invalid-utf8", name)
                    push!(violations, "$name: invalid UTF-8 accepted")
                elseif verdict === :accepted
                    accepted += 1
                else
                    push!(violations, "$name: $verdict")
                end
            end
        end
        isempty(violations) || foreach(println, violations)
        @test isempty(violations)
        @test rejected > 900
        @test accepted > 100
    end
end
