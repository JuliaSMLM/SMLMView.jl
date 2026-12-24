# What a call of `trackview` made before the window was redrawn still gets: the names, the
# frames, the colors and the opacities its scene gives, and a 3D view that stays where the
# user moved it.
using Test
using SMLMView
using SMLMView: TrackViewer
using WGLMakie

const Makie = WGLMakie.Makie
build(scene; kwargs...) = trackview(scene; output=:none, kwargs...)
module Repl                        # a stand-in for the Ship of Tools REPL module
wglshow(figure; open=true) = (; url="http://stub.invalid:1/")
end

const T = 40
const NAME_A = "Tracker A (gray matched / cyan extends / magenta alone)"
const NAME_B = "Tracker B (yellow; comparison, no truth)"

# Two trackers' results on one movie, in the form lab exporters write: the second set goes in
# `ground_truth_tracks` under its own name, colors mark classes and repeat, and there are no
# color matches. The strongest voxel of frame f is in image row 3, column 4 + f % 5.
function comparison_scene()
    nx, ny, px = 30, 20, 0.1
    at(x, y, frames) = (; x=fill(Float32(x), length(frames)),
        y=fill(Float32(y), length(frames)), z=Float32.(frames), frames=collect(Int, frames))
    set(tracks, ids, prefix, name, colors) = Dict{String,Any}(
        "track_x" => [t.x for t in tracks], "track_y" => [t.y for t in tracks],
        "track_z" => [t.z for t in tracks],
        "track_fine_frames" => [t.frames for t in tracks], "track_ids" => ids,
        "track_labels" => ["$prefix$index" for index in eachindex(ids)],
        "display_name" => name, "track_colors" => Float32.(colors))
    scene = set([at(0.5, 1, 1:T), at(1, 1, 1:15), at(1.5, 1.5, 5:T)], [501, 502, 503], "S",
        NAME_A, [0.6 0.6 0.6; 0 0.9 0.9; 0.6 0.6 0.6])
    scene["ground_truth_tracks"] = set([at(0.5, 1, 1:T), at(2.5, 1, 1:T)], [907, 908], "L",
        NAME_B, [1 0.85 0; 1 0.85 0])
    order = vec(CartesianIndices((ny, nx, T)))
    merge!(scene, Dict{String,Any}("schema" => "trackview/1", "title" => "Two trackers",
        "nx" => nx, "ny" => ny, "pixel_size" => px, "sub_steps" => 1,
        "source_frames" => collect(1:T), "state_source" => "map",
        "raw_render_mode" => "all_voxels", "raw_normalization_quantile" => 0.999,
        "raw_normalization_high" => 80.0, "raw_alpha_min" => 0.001, "raw_alpha_max" => 0.05,
        "raw_xyz" => Float32[k == 1 ? (i[2] - 0.5) * px : k == 2 ? (ny - i[1] + 0.5) * px :
                             i[3] for i in order, k in 1:3],
        "raw_scaled_intensity" => Float32[i[1] == 3 && i[2] == 4 + i[3] % 5 ? 1 : 0.1
                                          for i in order]))
end

# Every text of the window as it is now.
function window_texts(view)
    texts = String[]
    for block in view.figure.content
        block isa Makie.Label && push!(texts, string(Makie.to_value(block.text)))
        block isa Union{Makie.Axis,Makie.Axis3} && push!(texts, string(block.title[]))
        block isa Makie.Axis && push!(texts, string(block.subtitle[]))
        block isa Makie.Legend && append!(texts, [string(Makie.to_value(entry.label))
            for (_, group) in block.entrygroups[] for entry in group])
    end
    texts
end

# The texts of the window in several frames, for each set, with each track followed.
function all_texts(view)
    inspector = view.controls.inspector
    texts = String[]
    for _ in 1:2
        for frame in (1, 10, 25), track in 0:2
            inspector.set_frame(frame)
            inspector.selected_track[] = track
            append!(texts, window_texts(view))
        end
        inspector.toggle_trajectory_source()
    end
    inspector.selected_track[] = 0
    unique(texts)
end

@testset "what existing callers get" begin

@testset "a comparison of two trackers is not a test against the truth" begin
    for paired in (false, true)
        scene = comparison_scene()
        paired && (scene["matched_other_ids"] = [907, 0, 0])
        view = build(scene)
        @test view.health.passed
        # in one line each: names may be broken over lines
        texts = [replace(text, "\n" => " ") for text in all_texts(view)]
        @test any(contains(NAME_A), texts) && any(contains(NAME_B), texts)
        own_words = [replace(text, NAME_A => "", NAME_B => "") for text in texts]
        for word in (r"\btrue\b"i, r"truth"i, r"\bmiss"i, r"\bfalse\b"i, r"molecule"i)
            @test filter(contains(word), own_words) == []
        end
        inspector = view.controls.inspector
        @test all(1:T) do frame
            inspector.set_frame(frame)
            isempty(inspector.missed[])                        # no crosses
        end
        inspector.set_frame(10)
        @test inspector.frame_counts[] ==
              "In this frame: 3 of Tracker A (gray mat…, 2 of Tracker B (yellow;…"
        # the pairs are named, and no distance is stated that the scene does not give
        inspector.selected_track[] = 1
        @test occursin("Paired with track L1 of $NAME_B (id 907)",
            inspector.selected_track_text[]) == paired
        @test occursin("1 pair of matching tracks", view.controls.summary_text) == paired
        @test !any(contains("within"), texts)
        scene["trajectory_color_match_gate"] = 0.25
        @test occursin("(within 0.25 μm)", build(scene).controls.summary_text) == paired
    end
    # sets without a name, or whose short names agree, are told apart
    scene = comparison_scene()
    scene["display_name"] = "Tracker with parameter set 1"
    scene["ground_truth_tracks"]["display_name"] = "Tracker with parameter set 2"
    @test build(scene).controls.inspector.frame_counts[] ==
          "In this frame: 2 of first set, 2 of second set"
    delete!(scene, "display_name")
    delete!(scene["ground_truth_tracks"], "display_name")
    @test startswith(build(scene).controls.summary_text,
        "Two sets of tracks.  first set: 3 tracks.  second set: 2 tracks.")
end

@testset "with a truth, both sets are still named" begin
    summary = build(TrackViewer.example_scene()).controls.summary_text
    @test occursin("example found", summary) && occursin("example truth", summary)
end

@testset "a saved picture shows the whole movie" begin
    z_limits(view) = Tuple(extrema(view.axis.finallimits[])[k][3] for k in 1:2)
    whole = (0.5, T + 0.5)
    scene = comparison_scene()
    @test z_limits(build(scene)) == whole
    mktempdir() do dir
        view = trackview(scene; output=:html, html=joinpath(dir, "scene.html"))
        @test z_limits(view) == whole
    end
    live(; kwargs...) = TrackViewer._trackview(scene, Repl; output=:serve, kwargs...)
    @test z_limits(live()) == (9.5, 30.5)                      # near the current frame
    @test z_limits(live(; frame_window=nothing)) == whole
    @test z_limits(build(scene; frame_window=5)) == (14.5, 25.5)
    @test_throws ArgumentError build(scene; frame_window=:all)
end

@testset "a zoom or pan in 3D is kept" for frame_window in (nothing, 10)
    view = build(comparison_scene(); frame_window)
    inspector, axis = view.controls.inspector, view.axis
    limits() = (minimum(axis.finallimits[]), Makie.widths(axis.finallimits[]))
    near(a, b) = all(abs.(a .- b) .< 1e-4)
    events = Makie.events(view.figure.scene)
    area = axis.layoutobservables.computedbbox[]
    events.mouseposition[] = Tuple(Float64.(area.origin .+ area.widths ./ 2))
    start = limits()
    events.scroll[] = (0.0, 5.0)
    zoomed = limits()
    @test all(zoomed[2] .< start[2])
    # the window of frames slides on, and takes the zoomed box along
    slide(steps) = [0, 0, isnothing(frame_window) ? 0 : steps]
    inspector.set_frame(23)
    @test near(limits()[1], zoomed[1] .+ slide(3)) && near(limits()[2], zoomed[2])
    # a pan with the right mouse button
    events.mousebutton[] = Makie.MouseButtonEvent(Makie.Mouse.right, Makie.Mouse.press)
    events.mouseposition[] = events.mouseposition[] .+ (60.0, 30.0)
    events.mousebutton[] = Makie.MouseButtonEvent(Makie.Mouse.right, Makie.Mouse.release)
    panned = limits()
    @test panned[1] != zoomed[1]
    inspector.set_frame(21)
    @test near(limits()[1], panned[1] .- slide(2))
    # a zoom of the image still crops the 3D view, and "Reset all" restores it
    inspector.set_roi((1.0, 2.0, 0.5, 1.5))
    x_lower, x_upper = view.controls.roi_bounds[]
    @test limits()[1][1] ≈ x_lower && limits()[2][1] ≈ x_upper - x_lower
    view.controls.reset_view()
    @test near(limits()[1], start[1]) && near(limits()[2], start[2])
end

@testset "a step of the frame sends no track again" for frame_window in (nothing, 10)
    view = build(comparison_scene(); frame_window)
    sent = Ref(0)
    for plot in (view.controls.trajectory_plots..., view.controls.selected_trajectory_plots...,
                 view.controls.links_plot)
        isnothing(plot) && continue
        Makie.on(_ -> (sent[] += 1), plot.positions)
        Makie.on(_ -> (sent[] += 1), plot.color)
    end
    Makie.on(_ -> (sent[] += 1), view.controls.track_layer.continuous_points)
    foreach(view.controls.inspector.set_frame, 15:30)
    @test sent[] == 0
    view.controls.inspector.toggle_trajectory_source()
    @test sent[] > 0                                           # the count does count
end

@testset "a track can be found in the data by its id" begin
    view = build(comparison_scene())
    inspector = view.controls.inspector
    inspector.selected_track[] = 2
    @test occursin("trajectory id 502", inspector.selected_track_text[])
    scene = comparison_scene()
    scene["track_id_description"] = "saved chain"
    view = build(scene)
    view.controls.inspector.selected_track[] = 3
    @test occursin("saved chain 503", view.controls.inspector.selected_track_text[])
end

@testset "colors and opacities are those the scene gives" begin
    lifted(colors) = [Tuple(0.18f0 .+ 0.82f0 .* row) for row in eachrow(colors)]
    rgb(color) = (color.r, color.g, color.b)
    same(drawn, given) = all(all(rgb(a) .≈ b) for (a, b) in zip(drawn, given))
    bright = TrackViewer.example_scene(; truth=false)
    bright["track_colors"] = Float32[1 0 0; 0 1 0; 1 0 1]
    for scene in (comparison_scene(), bright)
        view = build(scene)
        inspector = view.controls.inspector
        inspector.set_frame(5)
        tracks = inspector.frame_track_sets[:found].frame_label_tracks[5]
        given = lifted(Float32.(scene["track_colors"]))
        @test !isempty(tracks) && same(inspector.marks[].ring_colors, given[tracks])
        @test same(view.controls.state.track_colors_3d[], given)
    end
    # only a color too dark to see on black is made lighter, and keeps its hue
    scene = comparison_scene()
    scene["track_colors"] = Float32[0.3 0.3 0.3; 0 0 0.3; 0 0 0]
    drawn = build(scene).controls.state.track_colors_3d[]
    @test same(drawn[1:1], lifted(scene["track_colors"])[1:1])
    @test drawn[2].b > drawn[2].r == drawn[2].g
    @test all(c -> 0.299c.r + 0.587c.g + 0.114c.b > 0.349, drawn)
    view = build(comparison_scene())
    @test maximum(color -> color.alpha, view.controls.raw_plot.color[]) ≈ 0.05
end

@testset "the image plane is the camera image of the frame" begin
    view = build(comparison_scene())
    inspector, plane = view.controls.inspector, view.controls.plane_plot
    for frame in (7, 33)
        inspector.set_frame(frame)
        brightest = argmax([color.r for color in plane.color[]])
        @test plane[1][][brightest] ≈ Makie.Point3f((3.5 + frame % 5) * 0.1, 17.5 * 0.1, frame)
        image = inspector.frame_axis.scene.plots[1][3][]
        @test argmax(image) == CartesianIndex(4 + frame % 5, 18)     # x right, y up
    end
end

end
