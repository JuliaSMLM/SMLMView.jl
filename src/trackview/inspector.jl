# The camera image beside the 3D view: one frame with a ring per position, the path behind
# it, the marks of what was not found, the frame slider and play button, and the line that
# describes the followed track.

const PLAY_FRAMES_PER_SECOND = 8

function _add_frame_inspector!(
    fig, views, ax, scene, state, frame_track_sets, under, targets,
)
    source_frames = scene["source_frames"]
    n_frames = state.n_frames
    pixel_size = scene["pixel_size"]
    x_extent, y_extent = state.extent
    has_ground_truth = haskey(frame_track_sets, :ground_truth)
    names = state.names
    initial_frame = state.frame[]
    selected_frame, selected_track = state.frame, state.selected_track
    inside((x, y)) = 0 <= x <= x_extent && 0 <= y <= y_extent

    # The frame's true molecules without a found position, and its counts in words.
    function compare_frame(frame)
        found = frame_track_sets[:found].frame_label_positions[frame]
        n_found = count(inside, found)
        has_ground_truth || return (; missed=Point2f[], counts="In this frame: $n_found found")
        other = frame_track_sets[:ground_truth].frame_label_positions[frame]
        n_other = count(inside, other)
        names.has_truth || return (; missed=Point2f[], counts="In this frame: " *
            "$n_found of $(names.short[:found]), $n_other of $(names.short[:ground_truth])")
        answered, used = _answered(
            other, found, Float32(scene["trajectory_color_match_gate"]))
        missed = Point2f[point for (point, has_answer) in zip(other, answered)
                         if inside(point) && !has_answer]
        n_extra = count(((point, is_used),) -> inside(point) && !is_used, zip(found, used))
        (; missed, counts="In this frame: $(_plural(n_other, "true molecule")), " *
            "$(n_other - length(missed)) found, $(length(missed)) missed (×), $n_extra false")
    end
    # Everything drawn over the image, computed once per change.
    ring_capacity = maximum(
        data -> maximum(length, data.frame_label_positions; init=0),
        values(frame_track_sets); init=0)
    trail_capacity = maximum(
        data -> _trail_capacity(data.trail_segments, n_frames),
        values(frame_track_sets); init=0)
    missed_capacity = names.has_truth ?
        maximum(length, frame_track_sets[:ground_truth].frame_label_positions; init=0) : 0
    hidden = Point2f(-1.0f6, -1.0f6)
    marks = Makie.lift(selected_frame, state.track_colors_2d) do frame, colors
        # `state.source` already has its new value whenever the colors change.
        data = frame_track_sets[state.source[]]
        tracks = data.frame_label_tracks[frame]
        rings = data.frame_label_positions[frame]
        trail = Point2f[]
        trail_colors = RGBAf[]
        recent = @view data.trail_ending[max(1, frame - TRAIL_FRAMES):frame]
        for segment in Iterators.flatten(recent)
            segment.from >= frame - TRAIL_FRAMES || continue
            color = colors[segment.track]
            chosen = segment.track == selected_track[]
            push!(trail, segment.first, segment.last)
            append!(trail_colors, fill(
                _with_alpha(color, chosen ? 1.0f0 : 0.55f0 * color.alpha), 2))
        end
        chosen = findfirst(==(selected_track[]), tracks)
        (;
            rings,
            # The followed track has its own, larger ring.
            ring_colors=RGBAf[track == selected_track[] ? CLEAR : colors[track]
                              for track in tracks],
            trail,
            trail_colors,
            chosen=isnothing(chosen) ? Point2f[] : [rings[chosen]],
            chosen_label=isnothing(chosen) ? "" : data.track_labels[selected_track[]],
        )
    end
    padded(field, size, filler) =
        Makie.lift(values -> _padded(getfield(values, field), size, filler), marks)
    comparison = Makie.lift(compare_frame, selected_frame)
    missed = Makie.lift(values -> values.missed, comparison)

    # The image
    frame_image = Makie.lift(frame -> _frame_image(scene, frame), selected_frame)
    frame_title = Makie.lift(selected_frame) do frame
        number = source_frames[frame]
        number == frame && source_frames[end] == n_frames ?
            "Camera image, frame $frame of $n_frames" :
            "Camera image, frame $number ($frame of $n_frames)"
    end
    frame_counts = Makie.lift(values -> values.counts, comparison)
    frame_axis = Axis(
        views[1, 2];
        title=frame_title,
        titlesize=16,
        subtitle=frame_counts,
        subtitlesize=14,
        xlabel="x (μm)",
        ylabel="y (μm)",
        aspect=DataAspect(),
        # Fixed room for the tick labels: when it follows the labels, a new size can change
        # the labels and the labels the size, without end.
        xticklabelspace=18.0,
        yticklabelspace=34.0,
        backgroundcolor=RGBf(0.025, 0.027, 0.032),
    )
    colsize!(views, 1, Auto(1.15))
    colsize!(views, 2, Auto(1.0))
    image!(
        frame_axis,
        (0.0f0, x_extent),
        (0.0f0, y_extent),
        frame_image;
        colormap=:grays,
        colorrange=(0.0f0, 1.0f0),
        interpolate=false,
    )
    if trail_capacity > 0
        linesegments!(frame_axis, padded(:trail, 2trail_capacity, hidden);
            color=padded(:trail_colors, 2trail_capacity, CLEAR), linewidth=1.6)
    end
    # Open rings about the size of a spot, so the spot stays visible.
    ring_style = (; color=CLEAR, marker=Makie.Circle, markerspace=:data)
    ring_plot = ring_capacity == 0 ? nothing : scatter!(
        frame_axis, padded(:rings, ring_capacity, hidden);
        ring_style..., markersize=4.4 * pixel_size,
        strokecolor=padded(:ring_colors, ring_capacity, CLEAR), strokewidth=2.4)
    missed_plot = missed_capacity == 0 ? nothing : scatter!(
        frame_axis, Makie.lift(points -> _padded(points, missed_capacity, hidden), missed);
        color=MISSED_COLOR, marker=:xcross, markersize=16,
        strokecolor=RGBf(0, 0, 0), strokewidth=1.5)
    dimer_points = Makie.lift(selected_frame, state.source) do frame, source
        frame_track_sets[source].frame_dimer_label_positions[frame]
    end
    dimer_labels = Makie.lift(selected_frame, state.source) do frame, source
        frame_track_sets[source].frame_dimer_label_texts[frame]
    end
    dimer_capacity = maximum(
        data -> maximum(length, data.frame_dimer_label_positions; init=0),
        values(frame_track_sets); init=0)
    if dimer_capacity > 0
        positions = Makie.lift(points -> _padded(points, dimer_capacity, hidden), dimer_points)
        scatter!(frame_axis, positions; ring_style..., markersize=8 * pixel_size,
            strokecolor=DIMER_COLOR, strokewidth=2.2)
        text!(frame_axis, positions;
            text=Makie.lift(labels -> _padded(labels, dimer_capacity, ""), dimer_labels),
            color=DIMER_COLOR, fontsize=15, offset=(12, -12), align=(:left, :top),
            strokecolor=RGBf(0, 0, 0), strokewidth=2)
    end
    chosen_plot = scatter!(frame_axis, padded(:chosen, 1, hidden); ring_style...,
        markersize=6 * pixel_size, strokecolor=SELECTED_COLOR, strokewidth=3.5)
    if ring_capacity > 0
        label_positions = padded(:rings, ring_capacity, hidden)
        label_texts = Makie.lift(selected_frame, state.source) do frame, source
            _padded(frame_track_sets[source].frame_label_texts[frame], ring_capacity, "")
        end
        text!(frame_axis, label_positions; text=label_texts, color=TEXT_COLOR,
            fontsize=13, offset=(9, 9), align=(:left, :bottom),
            strokecolor=RGBf(0, 0, 0), strokewidth=2, visible=state.names_visible)
    end
    # The name stands above and right of the ring, or on the other side near an edge.
    label_side = Makie.lift(marks, state.roi_bounds) do values, (x1, x2, y1, y2)
        isempty(values.chosen) && return (1, 1)
        x, y = values.chosen[1]
        (x > x2 - 0.2f0 * (x2 - x1) ? -1 : 1, y > y2 - 0.1f0 * (y2 - y1) ? -1 : 1)
    end
    chosen_label_plot = text!(frame_axis, padded(:chosen, 1, hidden);
        text=Makie.lift(values -> [values.chosen_label], marks), color=SELECTED_COLOR,
        fontsize=17, font=:bold, offset=Makie.lift(((h, v),) -> (15h, 13v), label_side),
        align=Makie.lift(((h, v),) -> (h > 0 ? :left : :right, v > 0 ? :bottom : :top),
            label_side),
        strokecolor=RGBf(0, 0, 0), strokewidth=2,
        visible=Makie.lift(!, state.names_visible))

    # Zooming the image crops the 3D view to the region the image shows. `DataAspect` may
    # widen the requested limits, so the region is read from `finallimits`.
    function apply_visible_roi!(limits)
        bounds = _xy_bounds(limits, x_extent, y_extent)
        isnothing(bounds) && return nothing
        state.roi_bounds[] == bounds || (state.roi_bounds[] = bounds)
        bounds
    end
    wanted_box() = (state.roi_bounds[]..., state.window[][1] - 0.5f0, state.window[][2] + 0.5f0)
    last_box = Ref(wanted_box())
    function update_box!()
        box = wanted_box()
        _move_box!(ax, last_box[], box)
        last_box[] = box
        nothing
    end
    Makie.on(state.roi_bounds) do bounds
        update_box!()
        ax.aspect[] = _box_aspect(bounds)
        nothing
    end
    Makie.on(_ -> update_box!(), state.window)
    limits!(ax, last_box[]...)
    Makie.on(frame_axis.finallimits) do limits
        apply_visible_roi!(limits)
        nothing
    end
    xlims!(frame_axis, 0, x_extent)
    ylims!(frame_axis, 0, y_extent)
    apply_visible_roi!(frame_axis.finallimits[])

    function set_roi!(bounds)
        x_lower, x_upper, y_lower, y_upper = bounds
        x_lower = clamp(Float32(x_lower), 0.0f0, x_extent)
        x_upper = clamp(Float32(x_upper), 0.0f0, x_extent)
        y_lower = clamp(Float32(y_lower), 0.0f0, y_extent)
        y_upper = clamp(Float32(y_upper), 0.0f0, y_extent)
        x_lower < x_upper || throw(ArgumentError("ROI x bounds must be ordered"))
        y_lower < y_upper || throw(ArgumentError("ROI y bounds must be ordered"))
        limits!(frame_axis, x_lower, x_upper, y_lower, y_upper)
        apply_visible_roi!(frame_axis.finallimits[])
    end

    # The image plane's outline, and a dot where each track crosses it.
    outline = Makie.lift(selected_frame, state.box) do frame, (x1, x2, y1, y2, z1, z2)
        z = Float32(frame)
        z1 <= z <= z2 || return fill(HIDDEN_POINT, 8)
        Point3f[(x1, y1, z), (x2, y1, z), (x2, y1, z), (x2, y2, z),
                (x2, y2, z), (x1, y2, z), (x1, y2, z), (x1, y1, z)]
    end
    linesegments!(ax, outline; color=PLANE_COLOR, linewidth=1.6, overdraw=true,
        clip_planes=Plane3f[], visible=state.plane_visible)
    crossing_points = Makie.lift(marks, state.box) do values, box
        points = Point3f[(x, y, selected_frame[]) for (x, y) in values.rings]
        _padded(_clipped_points(points, box), ring_capacity, HIDDEN_POINT)
    end
    crossing_style = (; transparency=true, overdraw=true, clip_planes=Plane3f[],
        visible=state.plane_visible)
    if ring_capacity > 0
        scatter!(ax, crossing_points; color=padded(:ring_colors, ring_capacity, CLEAR),
            markersize=6, crossing_style...)
    end
    chosen_3d = Makie.lift(marks, state.box) do values, box
        points = Point3f[(x, y, selected_frame[]) for (x, y) in values.chosen]
        _padded(_clipped_points(points, box), 1, HIDDEN_POINT)
    end
    scatter!(ax, chosen_3d; color=CLEAR, marker=Makie.Circle, markersize=22,
        strokecolor=SELECTED_COLOR, strokewidth=3.5, crossing_style...)
    text!(ax, chosen_3d; text=Makie.lift(values -> [values.chosen_label], marks),
        color=SELECTED_COLOR, fontsize=17, font=:bold, offset=(15, 13),
        align=(:left, :bottom), strokecolor=RGBf(0, 0, 0), strokewidth=2,
        transparency=true, overdraw=true, visible=state.plane_visible)

    # The movie: play button, slider with frame numbers, frame counter.
    movie = Makie.GridLayout(fig[3, 1])
    function set_frame!(frame)
        next_frame = clamp(Int(frame), 1, n_frames)
        selected_frame[] == next_frame || (selected_frame[] = next_frame)
        next_frame
    end
    play_serial = Ref(0)
    function stop!()
        play_serial[] += 1
        state.playing[] && (state.playing[] = false)
        nothing
    end
    function toggle_play!()
        state.playing[] && return stop!()
        n_frames > 1 || return nothing
        play_serial[] += 1
        serial = play_serial[]
        state.playing[] = true
        @async try
            while serial == play_serial[]
                sleep(1 / PLAY_FRAMES_PER_SECOND)
                serial == play_serial[] || break
                set_frame!(selected_frame[] == n_frames ? 1 : selected_frame[] + 1)
            end
        catch error
            @error "trackview: playing stopped" exception = (error, catch_backtrace())
            stop!()
        end
        nothing
    end
    _button!(movie[1, 1], targets, :play,
        Makie.lift(playing -> playing ? "Pause" : "▶ Play", state.playing), 74,
        toggle_play!; active=state.playing)
    Label(movie[1, 2], "Frame"; fontsize=14)
    slider_axis = Axis(
        movie[1, 3];
        limits=(0.5, n_frames + 0.5, 0.0, 1.0),
        height=22,
        backgroundcolor=RGBf(0.025, 0.027, 0.032),
        xticks=_frame_ticks(source_frames, 1, n_frames; most=11),
        xticklabelsize=12,
        xticklabelspace=16.0,
        xgridvisible=false,
    )
    hideydecorations!(slider_axis)
    hidespines!(slider_axis)
    lines!(slider_axis, Point2f[(1, 0.5), (n_frames, 0.5)];
        color=RGBf(0.42, 0.45, 0.50), linewidth=6)
    scatter!(slider_axis, Makie.lift(frame -> [Point2f(frame, 0.5)], selected_frame);
        color=RGBf(0.35, 0.85, 1.00), markersize=17,
        strokecolor=RGBf(0.02, 0.08, 0.10), strokewidth=1.5)
    Label(movie[1, 4], Makie.lift(selected_frame) do frame
        "$(source_frames[frame])" *
        (source_frames[end] == n_frames ? " of $n_frames" : " ($frame of $n_frames)")
    end; fontsize=16, font=:bold, width=110, halign=:left, justification=:left)
    colgap!(movie, 12)

    function select_frame_at!(position)
        bbox = slider_axis.layoutobservables.computedbbox[]
        extent = widths(bbox)
        iszero(extent[1]) && return nothing
        fraction = clamp((position[1] - bbox.origin[1]) / extent[1], 0, 1)
        # The axis spans 0.5 .. n_frames + 0.5 and frame f is drawn at x = f
        set_frame!(round(Int, 0.5 + fraction * n_frames))
        nothing
    end

    selected_track_text = Makie.lift(
        selected_track, state.source, state.shown_frames, selected_frame, state.notice;
        ignore_equal_values=true,                        # a new text lays the window out again
    ) do track, source, _, _, notice
        isempty(notice) || return notice
        data = frame_track_sets[source]
        track == 0 || track > data.n_tracks ?
            "To follow one track, click a ring in the image or a line in the 3D view.  " *
            "Scroll, or drag a box, in the image to zoom both views." :
            _selected_text(state, frame_track_sets, under, track, source_frames)
    end
    Label(
        fig[4, 1],
        _wrapped(fig, selected_track_text, 15);
        color=Makie.lift(track -> track == 0 ? TEXT_COLOR : SELECTED_COLOR, selected_track),
        fontsize=15,
        tellwidth=false,
        halign=:left,
        justification=:left,
    )

    function select_track_at!(position; radius=2.5f0 * pixel_size)
        data = frame_track_sets[state.source[]]
        points = data.frame_points[selected_frame[]]
        indices = data.frame_point_track_indices[selected_frame[]]
        track = 0
        if !isempty(points)
            distances = [hypot(point[1] - position[1], point[2] - position[2])
                         for point in points]
            nearest = argmin(distances)
            distances[nearest] <= radius && (track = indices[nearest])
        end
        select_track!(track)
    end
    # Selecting a track that is not in the current frame moves to its nearest frame.
    function select_track!(track)
        if track != 0
            frames = frame_track_sets[state.source[]].track_frames[track]
            isempty(frames) || selected_frame[] in frames ||
                set_frame!(frames[argmin(abs.(frames .- selected_frame[]))])
        end
        selected_track[] == track || (selected_track[] = track)
        track
    end

    function toggle_trajectory_source!()
        has_ground_truth || return state.source[]
        state.source[] = state.source[] === :found ? :ground_truth : :found
    end

    function reset_inspector!()
        stop!()
        set_frame!(initial_frame)
        state.near[] == state.windowed || (state.near[] = state.windowed)
        state.plane_visible[] || (state.plane_visible[] = true)
        selected_track[] == 0 || (selected_track[] = 0)
        state.names_visible[] && (state.names_visible[] = false)
        state.source[] === :found || (state.source[] = :found)
        state.color_mode[] === :track || (state.color_mode[] = :track)
        set_roi!((0.0f0, x_extent, 0.0f0, y_extent))
        limits!(ax, last_box[]...)                       # drops a zoom or pan made in 3D
        nothing
    end

    (;
        slider_axis,
        has_ground_truth,
        frame_axis,
        ring_plot,
        missed_plot,
        chosen_plot,
        chosen_label_plot,
        selected_frame,
        selected_track,
        selected_track_text,
        frame_title,
        frame_counts,
        marks,
        missed,
        crossing_points,
        frame_track_sets,
        set_frame=set_frame!,
        set_roi=set_roi!,
        toggle_play=toggle_play!,
        stop=stop!,
        toggle_trajectory_source=toggle_trajectory_source!,
        select_frame_at=select_frame_at!,
        select_track_at=select_track_at!,
        select_track=select_track!,
        reset_inspector=reset_inspector!,
    )
end

# One camera frame as an image, x to the right and y up.
function _frame_image(scene, frame)
    n_pixels = scene["nx"] * scene["ny"]
    pixels = @view(scene["raw_scaled_intensity"][(frame - 1) * n_pixels .+ (1:n_pixels)])
    rows = reshape(pixels, scene["ny"], scene["nx"])
    reverse(permutedims(rows, (2, 1)); dims=2) .^ 0.55f0
end

# The camera image as a plane in the 3D view, at the height of its frame: one flat square per
# pixel, at the pixel's place in `raw_xyz`. Every Makie backend draws it alike; a textured
# mesh is blank in CairoMakie. The height is in the data and not a translation, which WGLMakie
# would use as the drawing order.
function _add_image_plane!(ax, scene, state)
    n_pixels = scene["nx"] * scene["ny"]
    pixel_size = scene["pixel_size"]
    pixels(frame) = (frame - 1) * n_pixels .+ (1:n_pixels)
    points = Makie.lift(state.frame) do frame
        xyz = @view scene["raw_xyz"][pixels(frame), :]
        [Point3f(xyz[index, 1], xyz[index, 2], frame) for index in axes(xyz, 1)]
    end
    colors = Makie.lift(state.frame) do frame
        map(@view scene["raw_scaled_intensity"][pixels(frame)]) do intensity
            gray = intensity^0.55f0
            RGBAf(gray, gray, gray, 0.30f0 + 0.50f0 * gray)
        end
    end
    corners = Point3f[(-0.5, -0.5, 0), (0.5, -0.5, 0), (0.5, 0.5, 0), (-0.5, 0.5, 0)]
    square = Makie.GeometryBasics.Mesh(corners,
        [Makie.GLTriangleFace(1, 2, 3), Makie.GLTriangleFace(1, 3, 4)])
    meshscatter!(ax, points; marker=square, markersize=Vec3f(pixel_size, pixel_size, 1),
        color=colors, shading=NoShading, transparency=true, visible=state.plane_visible)
end

# Moves the 3D box from `before` to `after` (x, x, y, y, z, z). An axis whose two bounds are
# unchanged keeps the zoom or pan made in the 3D view, and one that slid by some distance
# without a change of length (the frames, during play) takes it along.
function _move_box!(ax, before, after)
    shown = _box_bounds(ax.targetlimits[])
    sides = map(1:3) do axis
        old, new, now = ((box[2axis - 1], box[2axis]) for box in (before, after, shown))
        new[2] - new[1] ≈ old[2] - old[1] ? now .+ (new[1] - old[1]) : new
    end
    # What a display, and ctrl + click in the 3D view, resets to; Makie's `xlims!` stores it
    # in the same way.
    ax.limits.val = ((after[1], after[2]), (after[3], after[4]), (after[5], after[6]))
    lower = Vec3f(first.(sides)...)
    ax.targetlimits[] = Makie.Rect3f(lower, Vec3f(last.(sides)...) - lower)
    nothing
end

# Which true positions have a found position within `gate`, and which found positions are
# used for one. Pairs are taken nearest first and each position is used once, so where two
# molecules share one found position the other counts as missed.
function _answered(truth, found, gate)
    pairs = [(hypot((f - t)...), i, j) for (i, t) in enumerate(truth)
             for (j, f) in enumerate(found) if hypot((f - t)...) <= gate]
    answered, used = falses(length(truth)), falses(length(found))
    for (_, i, j) in sort!(pairs)
        answered[i] || used[j] || (answered[i] = used[j] = true)
    end
    (answered, used)
end

# What is known about the followed track, in one line.
function _selected_text(state, frame_track_sets, under, track, source_frames)
    source = state.source[]
    data = frame_track_sets[source]
    frames = data.track_frames[track]
    names = state.names
    text = "Following in yellow: $(_track_text(names, source, data.track_labels[track])), " *
        "$(get(data.track_scene, "track_id_description", "trajectory id")) " *
        "$(data.track_ids[track]), "
    text *= if isempty(frames)
        "no position in this movie"
    elseif length(frames) == 1
        "only in frame $(source_frames[frames[1]])"
    else
        "frames $(source_frames[frames[1]]) to $(source_frames[frames[end]])"
    end
    lower, upper = state.shown_frames[]
    if !isempty(frames) && (frames[1] < lower || frames[end] > upper)
        text *= " (3D shows $(source_frames[lower]) to $(source_frames[upper]))"
    end
    isempty(frames) || state.frame[] in frames || (text *= ", no position in this frame")
    if !isnothing(state.partners)
        other_source = source === :found ? :ground_truth : :found
        partner = state.partners[source][track]
        other = frame_track_sets[other_source]
        text *= ".  Paired with " * if partner == 0
            _no_track_text(names, other_source)
        else
            label, id = other.track_labels[partner], other.track_ids[partner]
            _track_text(names, other_source, label) * (endswith(label, "$id") ? "" : " (id $id)")
        end
    end
    if source === :found && !isnothing(under)
        text *= ".  " *
            _under_text(under[track], frame_track_sets[:ground_truth].track_labels,
                source_frames)
    end
    text * ".  Press Esc to stop."
end
