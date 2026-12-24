# What a user reads off the track viewer: which molecules were found, how to follow one
# track between the two views, and that no text or control covers another.
using Test
using SMLMView
using SMLMView: TrackViewer
using WGLMakie

const Makie = WGLMakie.Makie
const TV = TrackViewer
build(scene; kwargs...) = trackview(scene; output=:none, kwargs...)

# A hand-written movie of T frames with standing molecules, 1.0 μm apart. True: A, B, C, D.
# Found: A complete, B with frames 11:20 missing, X (no true molecule). C was not found, and
# D was found by an extra track that the matching left over.
function reading_scene(; T=40, truth=true)
    nx = ny = 50
    px = 0.1
    at(x, y, frames) = (fill(Float32(x), length(frames)), fill(Float32(y), length(frames)),
        Float32.(frames), collect(Int, frames))
    function set(tracks, ids, colors)
        Dict{String,Any}(
            "track_x" => [t[1] for t in tracks], "track_y" => [t[2] for t in tracks],
            "track_z" => [t[3] for t in tracks],
            "track_fine_frames" => [t[4] for t in tracks],
            "track_ids" => ids, "track_colors" => Float32.(colors))
    end
    gap = [1:10; 21:T]
    scene = set([at(1, 1, 1:T), at(2, 1, gap), at(4, 4, 1:T), at(4, 1, 1:T)], [1, 2, 3, 4],
        [0 0 0.3; 0 0.3 0; 0.3 0 0; 0.2 0.2 0])
    merge!(scene, Dict{String,Any}(
        "schema" => "trackview/1", "nx" => nx, "ny" => ny, "pixel_size" => px,
        "sub_steps" => 1, "source_frames" => collect(1:T), "state_source" => "test",
        "raw_render_mode" => "all_voxels", "raw_normalization_quantile" => 0.999,
        "raw_normalization_high" => 80.0,
        "raw_xyz" => Float32[k == 1 ? (c - 0.5) * px : k == 2 ? (ny - r + 0.5) * px : f
                             for (r, c, f) in vec(collect(Iterators.product(1:ny, 1:nx, 1:T))),
                                 k in 1:3],
        "raw_scaled_intensity" => fill(0.1f0, nx * ny * T)))
    if truth
        scene["ground_truth_tracks"] = set(
            [at(1, 1, 1:T), at(2, 1, 1:T), at(3, 1, 1:T), at(4, 1, 1:T)], [11, 12, 13, 14],
            [0 0 0.3; 0 0.3 0; 1 1 0; 0 1 1])
        scene["trajectory_color_matches"] =
            [(; truth_id=11, estimate_id=1), (; truth_id=12, estimate_id=2)]
        scene["trajectory_color_match_gate"] = 0.1
    end
    scene
end

const VIEW = build(reading_scene(); frame_window=10)     # as in a live view
const CTL = VIEW.controls
const INSP = CTL.inspector
reset!() = CTL.reset_view()
drawn(points) = filter(point -> point != TV.HIDDEN_POINT, points)

# Figure position (pixels, y up) at which a point of the 3D view is drawn, from the
# camera matrices, independently of the picking code.
function pixel_of(view, point)
    scene = view.axis.scene
    clip = scene.camera.projectionview[] * scene.transformation.model[] *
        Makie.Vec4d(point..., 1)
    area = scene.viewport[]
    Tuple(Float64.(minimum(area)[1:2] .+ (clip[1:2] ./ clip[4] .+ 1) ./ 2 .*
                   Makie.widths(area)[1:2]))
end
function click!(view, position)
    events = Makie.events(view.figure.scene)
    events.mouseposition[] = position
    events.mousebutton[] = Makie.MouseButtonEvent(Makie.Mouse.left, Makie.Mouse.press)
    wait(view.controls.control_router.settle_task[])
    events.mousebutton[] = Makie.MouseButtonEvent(Makie.Mouse.left, Makie.Mouse.release)
end

@testset "which molecules have an answer" begin
    reset!()
    @test VIEW.health.passed
    @test CTL.summary_text == "The tracker found 4 tracks; there are 4 true tracks.  " *
          "2 of them pair up (within 0.1 μm).  Of the tracker's other 2, 1 follow true " *
          "molecules (pieces or switches), 1 follow none."
    # Color by match: whole tracks, so a color does not change from frame to frame.
    CTL.state.color_mode[] = :match
    colors = Dict(1 => TV.MATCHED_COLOR, 2 => TV.MATCHED_COLOR, 3 => TV.UNMATCHED_COLOR,
        4 => TV.UNMATCHED_COLOR)
    for frame in (1, 15, 30)
        INSP.set_frame(frame)
        tracks = INSP.frame_track_sets[:found].frame_label_tracks[frame]
        @test INSP.marks[].ring_colors ==
              [Makie.RGBAf(colors[track].r, colors[track].g, colors[track].b, 1) for track in tracks]
    end
    # The cross marks each true molecule with no found position in that frame: C always, B
    # in its gap, and D never, because a found position is there.
    INSP.set_frame(5)
    @test INSP.missed[] == [Point2f(3, 1)]
    INSP.set_frame(15)
    @test INSP.missed[] == [Point2f(2, 1), Point2f(3, 1)]
    @test INSP.frame_counts[] ==
          "In this frame: 4 true molecules, 2 found, 2 missed (×), 1 false"
    # The true tracks, by match
    INSP.toggle_trajectory_source()
    alone = Makie.RGBAf(TV.MISSED_COLOR.r, TV.MISSED_COLOR.g, TV.MISSED_COLOR.b, 1)
    @test findall(==(alone), INSP.marks[].ring_colors) == [3, 4]
    reset!()
    @test CTL.state.color_mode[] === :track                # the scene's own colors
    @test allunique(INSP.marks[].ring_colors)
end

@testset "one found position answers one molecule" begin
    truth = [Point2f(0, 0), Point2f(0.05, 0), Point2f(1, 1)]
    @test TV._answered(truth, [Point2f(0.04, 0)], 0.1f0) ==
          ([false, true, false], [true])
    @test TV._answered(truth, [Point2f(0.04, 0), Point2f(-0.04, 0)], 0.1f0) ==
          ([true, true, false], [true, true])
    @test TV._answered(truth, Point2f[], 0.1f0) == (falses(3), Bool[])
    @test TV._answered(Point2f[], truth, 0.1f0) == (Bool[], falses(3))
end

@testset "which molecule a track lies on" begin
    labels = ["M1", "M2", "M3"]
    text(molecules; frames=1:20) = TV._under_text(
        [(; frame, molecule) for (frame, molecule) in enumerate(molecules)], labels, frames)
    @test text([2, 2, 2]) == "It lies on M2 (frames 1 to 3)"
    @test text([2, 2, 0]) ==
          "It lies on M2 (frames 1 to 2); 1 of its 3 positions on none"
    @test text([0]) == "It lies on no true molecule"
    # coming back to a molecule is a stretch of its own
    @test text([1, 1, 3, 1, 1]) ==
          "It lies on M1 (frames 1 to 2), M3 (frame 3), M1 (frames 4 to 5)"
    @test text([1, 2]; frames=101:120) == "It lies on M1 (frame 101) and M2 (frame 102)"
    @test endswith(text([1, 2, 1, 2, 1, 2]), "M2 (frame 4) and 2 more")
    sets = INSP.frame_track_sets
    under = TV._molecules_under(sets[:found], sets[:ground_truth], 0.1f0)
    @test [unique(p.molecule for p in positions) for positions in under] ==
          [[1], [2], [0], [4]]
    @test [p.frame for p in under[2]] == [1:10; 21:40]
end

@testset "match read from either key, or unknown" begin
    scene = reading_scene()
    delete!(scene, "trajectory_color_matches")
    unknown = TV.validate_scene(scene)
    @test isnothing(TV._track_partners(TV._track_sets(unknown)))
    view = build(scene)
    @test view.health.passed
    @test view.controls.summary_text ==
          "Two sets of tracks.  first set: 4 tracks.  second set: 4 tracks."
    @test !any(target -> target.name === :color_mode, view.controls.targets)
    scene["matched_other_ids"] = [11, 12, 0, 99]            # 99 is no true track
    expected = Dict(:found => [1, 2, 0, 0], :ground_truth => [1, 2, 0, 0])
    @test TV._track_partners(TV._track_sets(TV.validate_scene(scene))) == expected
    delete!(scene, "matched_other_ids")
    scene["ground_truth_tracks"]["matched_other_ids"] = [1, 2, 0, 0]
    @test TV._track_partners(TV._track_sets(TV.validate_scene(scene))) == expected
end

@testset "following one track" begin
    reset!()
    INSP.set_frame(20)
    @test isempty(drawn(CTL.track_layer.continuous_points[])) == false
    # clicked in the image: within the ring, not on an empty place
    @test INSP.select_track_at(Point2f(1.15, 1)) == 1
    @test INSP.marks[].chosen == [Point2f(1, 1)] && INSP.marks[].chosen_label == "T1"
    alphas = [color.alpha for color in CTL.state.track_colors_3d[]]
    @test alphas == [1, TV.FADE_3D, TV.FADE_3D, TV.FADE_3D]
    side() = (INSP.chosen_label_plot.align[], Tuple(sign.(INSP.chosen_label_plot.offset[][1:2])))
    @test side() == ((:left, :bottom), (1, 1))
    INSP.set_roi((0, 1.1, 0, 1.05))                 # the ring is now in the top right corner
    @test side() == ((:right, :top), (-1, -1))
    INSP.set_roi((0, 5, 0, 5))
    @test INSP.select_track_at(Point2f(2.5, 3)) == 0
    @test isempty(INSP.marks[].chosen)
    @test all(color -> color.alpha == 1, CTL.state.track_colors_3d[])
    # clicked on its line in the 3D view, through the event router
    for (track, point) in ((1, (1, 1, 25)), (3, (4, 4, 14)), (4, (4, 1, 28)))
        reset!()
        click!(VIEW, pixel_of(VIEW, point))
        @test CTL.state.selected_track[] == track
    end
    # only what the 3D view shows can be picked, and a miss keeps the selection
    click!(VIEW, pixel_of(VIEW, (4, 4, 39)))
    @test CTL.state.selected_track[] == 4
    # a track that is not in the current frame: move to its nearest frame
    INSP.set_frame(12)
    INSP.select_track(2)
    @test CTL.state.frame[] == 10
    reset!()
    @test CTL.state.selected_track[] == 0
end

@testset "path behind the ring" begin
    reset!()
    INSP.set_frame(30)
    data = INSP.frame_track_sets[:found]
    # Tracks 1, 3 and 4 have 15 steps in frames 15:30. Track 2 has the 9 of frames 21:30:
    # its step across the gap, 10 to 21, began more than 15 frames ago.
    @test length(INSP.marks[].trail) == 2 * (3 * TV.TRAIL_FRAMES + 9)
    capacity = TV._trail_capacity(data.trail_segments, 40)
    longest = maximum(1:40) do frame
        count(s -> s.to <= frame && s.from >= frame - TV.TRAIL_FRAMES, data.trail_segments)
    end
    @test capacity == longest
    reset!()
end

@testset "window of frames in 3D" begin
    @test TV._frame_window(50, 100, 10) == (40, 60)
    @test TV._frame_window(3, 100, 10) == (1, 21)            # same height at the ends
    @test TV._frame_window(99, 100, 10) == (80, 100)
    @test TV._frame_window(3, 8, 10) == (1, 8)
    reset!()
    INSP.set_frame(20)
    # The axis's planes cut the lines at the faces of its box.
    z_faces() = CTL.state.box[][5:6]
    cut_by_box() = all(CTL.trajectory_plots) do plot
        length(plot.clip_planes[]) == 6 &&
            plot.clip_planes[] == VIEW.axis.scene.theme.clip_planes[]
    end
    @test z_faces() == (9.5, 30.5) && cut_by_box()
    @test VIEW.axis.title[] == "Tracks over time, frames 10 to 30"
    CTL.state.near[] = false
    @test z_faces() == (0.5, 40.5) && cut_by_box()
    zs = [point[3] for point in drawn(CTL.track_layer.continuous_points[])]
    @test extrema(zs) == (1, 40)
    @test VIEW.axis.title[] == "Tracks over time, whole movie (frames 1 to 40)"
    whole = build(reading_scene(); frame_window=nothing)
    @test whole.health.passed && !whole.controls.state.near[]
    @test !any(target -> target.name === :frame_window, whole.controls.targets)
    @test_throws ArgumentError build(reading_scene(); frame_window=0)
    reset!()
end

@testset "frame numbers on the axes" begin
    ticks(frames, range...; kw...) = TV._frame_ticks(frames, range...; kw...)
    @test ticks(1:100, 1, 100) == ([20.0, 40, 60, 80, 100], ["20", "40", "60", "80", "100"])
    @test ticks(1:100, 40, 60) == ([40.0, 45, 50, 55, 60], ["40", "45", "50", "55", "60"])
    @test ticks(101:110, 1, 10)[2] == ["102", "104", "106", "108", "110"]
    @test ticks([7], 1, 1) == ([1.0], ["7"])
    @test allunique(ticks([3, 1, 4, 1, 5], 1, 5)[1])
end

@testset "play" begin
    reset!()
    INSP.set_frame(39)
    INSP.toggle_play()
    @test CTL.state.playing[]
    # after the last frame it starts again at the first
    @test timedwait(() -> CTL.state.frame[] in 1:5, 10.0) === :ok
    INSP.stop()
    @test !CTL.state.playing[]
    frame = CTL.state.frame[]
    sleep(3 / TV.PLAY_FRAMES_PER_SECOND)
    @test CTL.state.frame[] == frame
    reset!()
end

@testset "nothing cut off or overlapping at $width pixels, comparison: $comparison" for
        width in (1200, 1650), comparison in (false, true)
    scene = reading_scene()
    scene["links"] = Dict{String,Any}("x0" => [1.0], "y0" => [1.0], "z0" => [5.0],
        "x1" => [2.0], "y1" => [1.0], "z1" => [6.0], "w" => [0.5], "on_map" => [false])
    scene["title"] = "A long title that says at length what was simulated, " ^ 4
    comparison && delete!(scene, "trajectory_color_matches")
    scene["matched_other_ids"] = [11, 12, 0, 0]
    scene["display_name"] = "First tracker with a name that is far too long for a button"
    scene["ground_truth_tracks"]["display_name"] = "Another " * scene["display_name"]
    view = build(scene; size=(width, 850), frame_window=10)
    text_box(block) = Makie.Rect2f(Makie.boundingbox(block.blockscene.plots[1], :data))
    layout_box(block) = Makie.Rect2f(block.layoutobservables.computedbbox[])
    inside(box) = minimum(box)[1] >= 0 && minimum(box)[2] >= 0 &&
        maximum(box)[1] <= width && maximum(box)[2] <= 850
    overlap(a, b) = all(minimum(a) .+ 0.5 .< maximum(b) .- 0.5) &&
        all(minimum(b) .+ 0.5 .< maximum(a) .- 0.5)
    INSP_ = view.controls.inspector
    title_start = r"Tracks over time|Camera image|In this frame"
    for track in (0, 2)                                  # the hint line, then the longest line
        INSP_.selected_track[] = track
        labels = [text_box(b) for b in view.figure.content if b isa Makie.Label]
        # the titles over the two views
        titles = [Makie.Rect2f(Makie.boundingbox(plot, :data))
                  for axis in (view.axis, INSP_.frame_axis) for plot in axis.blockscene.plots
                  if plot isa Makie.Text && any(text -> startswith(string(text), title_start),
                                                Makie.to_value(plot.text) isa AbstractVector ?
                                                plot.text[] : [plot.text[]])]
        @test length(titles) == 3
        append!(labels, titles)
        boxes = [layout_box(b) for b in view.figure.content if b isa Makie.Box]
        views = [layout_box(b) for b in (view.axis, INSP_.frame_axis, INSP_.slider_axis,
                                         view.controls.key)]
        @test all(inside, labels) && all(inside, boxes) && all(inside, views)
        @test !any(overlap(labels[i], labels[j]) for i in eachindex(labels) for j in 1:i-1)
        @test !any(overlap(boxes[i], boxes[j]) for i in eachindex(boxes) for j in 1:i-1)
        @test !any(overlap(a, b) for a in views for b in [labels; boxes])
        # a control's text lies inside its box, any other text outside every box
        @test all(labels) do label
            all(box -> !overlap(label, box) ||
                       (all(minimum(label) .>= minimum(box)) &&
                        all(maximum(label) .<= maximum(box))), boxes)
        end
    end
end

@testset "a new size cannot send the layout round in circles" begin
    # Tick labels that change the layout, and a layout that changes the ticks, overflowed
    # the stack at some sizes.
    view = build(TV.example_scene(; links=false); size=(1650, 920))
    @test view.health.passed
    for width in 1000:125:2000, height in (700, 920)
        resize!(view.figure, width, height)
        @test view.figure.scene.viewport[].widths == [width, height]
    end
end

@testset "a saved page says that it is a picture" begin
    mktempdir() do dir
        path = joinpath(dir, "scene.html")
        view = trackview(TV.example_scene(); output=:html, html=path)
        @test isfile(path)
        @test occursin("trackview-page", read(path, String))
        @test view.controls.notice[] == ""               # the figure itself is unchanged
        view.controls.notice[] = TV.STILL_NOTICE
        @test startswith(view.controls.inspector.selected_track_text[],
            "This is a saved picture")
    end
end
