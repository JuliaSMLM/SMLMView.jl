# The figure: the shared view state, the 3D layers (voxels, tracks, links, dimers), the
# rows of text and controls around the two views, and the key.

# Link opacity: the mapping of the link weight, clamped to [0, 1]. A non-finite result is
# an ArgumentError naming the weight, as for the width.
function _link_alpha(mapping, weight)
    alpha = Float32(mapping(Float32(weight)))
    isfinite(alpha) || throw(ArgumentError(
        "link_alpha($weight) = $alpha must be finite"))
    clamp(alpha, 0.0f0, 1.0f0)
end

# Width of one link segment. A number is the width itself; a function maps the link
# weight. Either way a negative or non-finite width is an ArgumentError.
function _checked_width(width, weight)
    width = Float32(width)
    isfinite(width) && width >= 0 && return width
    throw(ArgumentError(
        (isnothing(weight) ? "link_width = $width" : "link_width($weight) = $width") *
        " must be finite and >= 0",
    ))
end
_link_width(width::Real, weight) = _checked_width(width, nothing)
_link_width(mapping, weight) = _checked_width(mapping(Float32(weight)), weight)

# The `linewidth` of the links plot: a number, or one value per vertex (two per link).
_link_widths(width::Real, weights) = _link_width(width, nothing)
function _link_widths(mapping, weights)
    Float32[_link_width(mapping, weight) for weight in weights for _ in 1:2]
end

# The argument check of `trackview`.
_check_link_width(width::Real) = (_link_width(width, nothing); nothing)
function _check_link_width(mapping)
    applicable(mapping, 0.5f0) || throw(ArgumentError(
        "link_width must be a number or a function of the link weight"))
    nothing
end

# Self-test: the drawn line width of the links plot matches the mapping.
function _links_width_ok(width::Real, drawn, weights)
    drawn isa Real && abs(Float32(drawn) - Float32(width)) <= 1.0f-6
end
function _links_width_ok(mapping, drawn, weights)
    length(drawn) == 2 * length(weights) && all(eachindex(weights)) do index
        expected = _link_width(mapping, weights[index])
        abs(Float32(drawn[2index - 1]) - expected) <= 1.0f-6 &&
            abs(Float32(drawn[2index]) - expected) <= 1.0f-6
    end
end

# The dark theme applies to this build only; the session's theme is untouched.
function build_figure(scene; kwargs...)
    with_theme(theme_dark(); fontsize=14, textcolor=TEXT_COLOR) do
        _build_figure(scene; kwargs...)
    end
end

# Everything a control can change, one observable each. The layers read from these.
function _view_state(scene, track_sets; frame_inspector, frame_window)
    n_frames = length(scene["source_frames"])
    extent = Float32.((scene["nx"], scene["ny"]) .* scene["pixel_size"])
    partners = _track_partners(track_sets)
    windowed = frame_inspector && !isnothing(frame_window) &&
        n_frames > 2 * frame_window + 1
    source = Makie.Observable(:found)
    color_mode = Makie.Observable(isnothing(partners) ? :track : :match)
    frame = Makie.Observable(cld(n_frames, 2))
    selected_track = Makie.Observable(0)
    near = Makie.Observable(windowed)
    roi_bounds = Makie.Observable((0.0f0, extent[1], 0.0f0, extent[2]))
    window = Makie.lift(frame, near) do frame_index, is_near
        is_near ? _frame_window(frame_index, n_frames, frame_window) : (1, n_frames)
    end
    # The 3D box as drawn: (x, x, y, y, z, z). Without the inspector nothing crops it.
    clip_box = Makie.lift(roi_bounds, window) do bounds, (lower, upper)
        frame_inspector ? (bounds..., lower - 0.5f0, upper + 0.5f0) : nothing
    end
    own_colors = Dict(set => _own_track_colors(data) for (set, data) in track_sets)
    colors(fade) = Makie.lift(source, color_mode, selected_track) do set, mode, selected
        _display_colors(set, mode, own_colors, partners, selected, fade)
    end
    (;
        n_frames,
        extent,
        partners,
        windowed,
        source,
        color_mode,
        frame,
        selected_track,
        near,
        roi_bounds,
        window,
        clip_box,
        haze=Makie.Observable(:faint),
        plane_visible=Makie.Observable(true),
        links_visible=Makie.Observable(true),
        names_visible=Makie.Observable(false),
        playing=Makie.Observable(false),
        notice=Makie.Observable(""),     # replaces the hint line when not empty
        track_colors_3d=colors(FADE_3D),
        track_colors_2d=colors(FADE_2D),
    )
end

const HIDDEN_POINT = Point3f(-1.0f6, -1.0f6, -1.0f6)
const CLEAR = RGBAf(0, 0, 0, 0)

function _add_raw_voxels!(ax, scene, state)
    alpha_min = Float32(get(scene, "raw_alpha_min", 0.0005f0))
    alpha_max = Float32(get(scene, "raw_alpha_max", 0.06f0))
    alpha_gamma = Float32(get(scene, "raw_alpha_gamma", 1.15f0))
    raw_xyz = scene["raw_xyz"]
    values = scene["raw_scaled_intensity"]
    pixel_size = scene["pixel_size"]
    points = [Point3f(raw_xyz[index, 1], raw_xyz[index, 2], raw_xyz[index, 3])
              for index in axes(raw_xyz, 1)]
    function haze_colors(factor)
        [let gray = 0.10f0 + 0.88f0 * value^0.55f0
             alpha = alpha_min + (alpha_max - alpha_min) * value^alpha_gamma
             RGBAf(gray, gray, gray, factor * alpha)
         end for value in values]
    end
    colors = Makie.Observable(haze_colors(HAZE_FACTORS[state.haze[]]))
    # Hiding keeps the last colors, so only a change of strength sends them again.
    drawn_haze = Ref(state.haze[])
    Makie.on(state.haze) do haze
        haze in (:off, drawn_haze[]) && return nothing
        drawn_haze[] = haze
        colors[] = haze_colors(HAZE_FACTORS[haze])
        nothing
    end
    meshscatter!(
        ax,
        points;
        marker=Rect3f(Point3f(-0.5f0), Vec3f(1.0f0)),
        markersize=Vec3f(0.96f0 * pixel_size, 0.96f0 * pixel_size, 0.84f0),
        color=colors,
        shading=NoShading,
        transparency=true,
        visible=Makie.lift(!=(:off), state.haze),
    )
end

# All tracks of the displayed set in a few plots: WGLMakie pays a browser-side cost per
# plot, so one plot per track left the canvas blank for long on large scenes. Buffers keep
# a fixed length (see _line_segments): only their contents change with the view.
function _add_tracks!(ax, state, render_sets)
    capacity(field) = maximum(
        render -> 2 * max(length(getfield(render, field)) - 1, 0), values(render_sets);
        init=0)
    segments(field, size) = Makie.lift(state.source, state.clip_box) do source, bounds
        _padded(_line_segments(getfield(render_sets[source], field), bounds), size,
            HIDDEN_POINT)
    end
    # `state.source` already has its new value whenever the colors change.
    vertex_colors(field, size, alpha) = Makie.lift(state.track_colors_3d) do colors
        tracks = getfield(render_sets[state.source[]], field)
        vertices = RGBAf[_with_alpha(colors[track], alpha * colors[track].alpha)
                         for track in tracks]
        _padded(_segment_colors(vertices), size, CLEAR)
    end
    style = (; transparency=true, overdraw=true, clip_planes=Plane3f[])

    continuous_capacity = capacity(:continuous_points)
    gap_capacity = capacity(:gap_points)
    singleton_capacity = maximum(
        render -> length(render.singleton_points), values(render_sets); init=0)
    continuous_points = segments(:continuous_points, continuous_capacity)
    plots = Any[]
    if continuous_capacity > 0
        # A core line in a wider, faint line of the same color.
        for (width, alpha) in ((4.5, 0.22f0), (1.7, 1.0f0))
            push!(plots, linesegments!(ax, continuous_points;
                color=vertex_colors(:continuous_tracks, continuous_capacity, alpha),
                linewidth=width, style...))
        end
    end
    if gap_capacity > 0
        push!(plots, linesegments!(ax, segments(:gap_points, gap_capacity);
            color=vertex_colors(:gap_tracks, gap_capacity, 0.8f0),
            linewidth=1.3, linestyle=:dash, style...))
    end
    if singleton_capacity > 0
        points = Makie.lift(state.source, state.clip_box) do source, bounds
            singles = render_sets[source].singleton_points
            _padded(isnothing(bounds) ? singles : _clipped_points(singles, bounds),
                singleton_capacity, HIDDEN_POINT)
        end
        colors = Makie.lift(state.track_colors_3d) do track_colors
            tracks = render_sets[state.source[]].singleton_tracks
            _padded(track_colors[tracks], singleton_capacity, CLEAR)
        end
        push!(plots, scatter!(ax, points; color=colors, markersize=6, style...))
    end
    # The followed track again, thick, on top of the others.
    selected_segments = Makie.lift(
        state.source, state.clip_box, state.selected_track,
    ) do source, bounds, selected
        render = render_sets[source]
        selected == 0 && return fill(HIDDEN_POINT, continuous_capacity)
        points = [track == selected ? point : Point3f(NaN32)
                  for (point, track) in zip(render.continuous_points,
                                            render.continuous_tracks)]
        _padded(_line_segments(points, bounds), continuous_capacity, HIDDEN_POINT)
    end
    selected_plots = Any[]
    if continuous_capacity > 0
        for (width, alpha) in ((9.0, 0.30f0), (3.6, 1.0f0))
            push!(selected_plots, linesegments!(ax, selected_segments;
                color=_with_alpha(SELECTED_COLOR, alpha), linewidth=width, style...))
        end
    end
    (; plots, selected_plots, continuous_points, continuous_capacity)
end

# Alternative links (on_map == false): opacity link_alpha(w), width link_width. Links in
# use lie on the track segments, which already show them. They belong to the found set.
function _add_links!(ax, state, links; link_alpha, link_width)
    indices = [index for index in eachindex(links["w"]) if !links["on_map"][index]]
    n_links = length(indices)
    weights = Float32[links["w"][index] for index in indices]
    colors = RGBAf[]
    endpoints = Point3f[]
    for index in indices
        color = _with_alpha(LINK_COLOR, _link_alpha(link_alpha, links["w"][index]))
        push!(colors, color, color)
        push!(endpoints,
            Point3f(links["x0"][index], links["y0"][index], links["z0"][index]),
            Point3f(links["x1"][index], links["y1"][index], links["z1"][index]))
    end
    function clipped(link, bounds)
        first_point, second_point = endpoints[2link - 1], endpoints[2link]
        isnothing(bounds) || return _clip_segment(first_point, second_point, bounds)
        all(isfinite, first_point) && all(isfinite, second_point) ?
            (first_point, second_point) : nothing
    end
    shown = Makie.lift((source, visible) -> visible && source === :found,
        state.source, state.links_visible)
    points = Makie.lift(shown, state.clip_box) do visible, bounds
        output = fill(HIDDEN_POINT, 2 * n_links)
        visible || return output
        for link in 1:n_links
            ends = clipped(link, bounds)
            isnothing(ends) && continue
            output[2link - 1], output[2link] = ends
        end
        output
    end
    plot = linesegments!(ax, points; color=colors,
        linewidth=_link_widths(link_width, weights), transparency=true, overdraw=true,
        visible=shown, clip_planes=Plane3f[])
    count_inside(bounds) = count(link -> !isnothing(clipped(link, bounds)), 1:n_links)
    (; plot, points, n_links, weights, count_inside)
end

# A dimer is still drawn as its two tracks; a gold path at their midpoint marks the
# episode, with a diamond at its start and its label.
function _add_dimers!(ax, state, render_sets)
    segment_capacity = maximum(
        render -> 2 * max(length(render.dimer_points) - 1, 0), values(render_sets); init=0)
    episode_capacity = maximum(
        render -> length(render.dimer_onset_points), values(render_sets); init=0)
    plots = Any[]
    segment_capacity > 0 || return plots
    path = Makie.lift(state.source, state.clip_box) do source, bounds
        _padded(_line_segments(render_sets[source].dimer_points, bounds),
            segment_capacity, HIDDEN_POINT)
    end
    marks(field) = Makie.lift(state.source, state.clip_box) do source, bounds
        points = getfield(render_sets[source], field)
        _padded(isnothing(bounds) ? points : _clipped_points(points, bounds),
            episode_capacity, HIDDEN_POINT)
    end
    labels = Makie.lift(state.source) do source
        _padded(render_sets[source].dimer_labels, episode_capacity, "")
    end
    style = (; overdraw=true, clip_planes=Plane3f[])
    for (width, alpha) in ((7.0, 0.25f0), (2.6, 1.0f0))
        push!(plots, linesegments!(ax, path; color=_with_alpha(DIMER_COLOR, alpha),
            linewidth=width, transparency=true, style...))
    end
    push!(plots, scatter!(ax, marks(:dimer_onset_points); color=DIMER_COLOR,
        marker=:diamond, markersize=12, strokecolor=RGBAf(0.2, 0.1, 0, 1),
        strokewidth=1.4, style...))
    push!(plots, text!(ax, marks(:dimer_label_points); text=labels, color=DIMER_COLOR,
        fontsize=16, offset=(8, 8), align=(:left, :bottom), overdraw=true))
    plots
end

# The key: one entry per kind of mark on the screen, drawn as it is drawn there.
function _add_key!(
    position, scene, state, render_sets; frame_inspector, has_truth, has_dimers,
)
    entries = Tuple{Any,Any}[]
    ring(color) = MarkerElement(; marker=Makie.Circle, markersize=13,
        markercolor=CLEAR, markerstrokecolor=color, markerstrokewidth=2.2)
    line(color; linestyle=:solid, linewidth=3) =
        LineElement(; linecolor=color, linestyle, linewidth)
    mark(color) = frame_inspector ? ring(color) : line(color)
    by_match(source, mode, found, truth, other) =
        mode === :match ? (source === :found ? found : truth) : other
    texts(found, truth, other) = Makie.lift(
        (source, mode) -> by_match(source, mode, found, truth, other),
        state.source, state.color_mode)
    if isnothing(state.partners)
        push!(entries, (mark(RGBf(0.75, 0.9, 0.6)), "a track (each has its own color)"))
    else
        push!(entries, (mark(Makie.lift(mode -> mode === :match ? MATCHED_COLOR :
                RGBf(0.75, 0.9, 0.6), state.color_mode)),
            texts("found track, paired with a true track",
                "true track, paired with a found track", "a track (each has its own color)")))
        push!(entries, (mark(Makie.lift((source, mode) -> by_match(source, mode,
                UNMATCHED_COLOR, MISSED_COLOR, BACKGROUND), state.source, state.color_mode)),
            texts("found track, unpaired (piece, switch or extra)",
                "true track, unpaired (missed or in pieces)", " ")))
    end
    if frame_inspector
        if has_truth
            push!(entries, (MarkerElement(; marker=:xcross, markersize=14,
                markercolor=MISSED_COLOR), "true molecule, nothing found on it"))
        else
            push!(entries, (MarkerElement(; marker=Makie.Circle, markersize=11,
                markercolor=RGBf(0.85, 0.85, 0.85)), "bright spot, no ring: nothing found"))
        end
        push!(entries, (line(SELECTED_COLOR; linewidth=5), "the track you are following"))
        push!(entries, (line(MATCHED_COLOR; linewidth=1.5),
            "in the image: path of the last $TRAIL_FRAMES frames"))
    end
    if any(render -> !isempty(render.gap_points), values(render_sets))
        push!(entries, (line(TEXT_COLOR; linestyle=:dash, linewidth=1.5),
            "dashed in 3D: frames with no position"))
    end
    if any(render -> !isempty(render.singleton_points), values(render_sets))
        push!(entries, (MarkerElement(; marker=Makie.Circle, markersize=6,
            markercolor=MATCHED_COLOR), "lone dot in 3D: track of one frame"))
    end
    if haskey(scene, "links")
        push!(entries, (line(LINK_COLOR; linewidth=2), "possible link the tracker did not use"))
    end
    if has_dimers
        push!(entries, (line(DIMER_COLOR), "two molecules moving as a pair (dimer)"))
    end
    push!(entries, (PolyElement(; polycolor=RGBf(0.55, 0.55, 0.55)), _raw_text(scene)))
    Legend(position, first.(entries), last.(entries);
        orientation=:horizontal, nbanks=cld(length(entries), 4), framevisible=false,
        backgroundcolor=:transparent, labelcolor=TEXT_COLOR, labelsize=13,
        patchsize=(26, 16), colgap=22, rowgap=2, padding=(0, 0, 0, 0),
        tellwidth=false, tellheight=true, halign=:left)
end

function _build_figure(
    scene;
    resolution=(1100, 900),
    azimuth=-1.22,
    elevation=0.40,
    frame_inspector=false,
    frame_window=10,
    link_alpha=identity,
    link_width=2.0,
)
    source_frames = scene["source_frames"]
    track_sets = _track_sets(scene)
    render_sets = Dict(
        source => _track_render_data(set) for (source, set) in track_sets)
    frame_sets = Dict(
        source => _frame_track_data(set, length(source_frames), scene["sub_steps"])
        for (source, set) in track_sets)
    has_truth = haskey(track_sets, :ground_truth)
    state = _view_state(scene, track_sets; frame_inspector, frame_window)
    n_frames = state.n_frames
    x_extent, y_extent = state.extent
    links = get(scene, "links", nothing)
    has_dimers = any(set -> any(startswith("dimer_"), keys(set)), values(track_sets))
    targets = ControlTarget[]

    fig = Figure(size=resolution, backgroundcolor=BACKGROUND,
        figure_padding=(16, 16, 10, 12))
    header = Makie.GridLayout(fig[1, 1])
    title_text = get(scene, "title", "Tracks over raw camera data")
    Label(header[1, 1], _wrapped(fig, title_text, 21); fontsize=19, font=:bold,
        tellwidth=false)
    gate = _match_gate(scene)
    under = has_truth ?
        _molecules_under(frame_sets[:found], frame_sets[:ground_truth], gate) : nothing
    summary_text = _summary_text(track_sets, n_frames, state.partners, gate, under)
    Label(header[2, 1], _wrapped(fig, summary_text, 15); fontsize=15, tellwidth=false)
    rowgap!(header, 4)

    views = Makie.GridLayout(fig[2, 1])
    ax = Axis3(
        views[1, 1];
        title=Makie.lift(state.window) do (lower, upper)
            first_frame, last_frame = source_frames[lower], source_frames[upper]
            (lower, upper) == (1, n_frames) ?
                "Tracks over time, whole movie (frames $first_frame to $last_frame)" :
                "Tracks over time, frames $first_frame to $last_frame"
        end,
        titlesize=16,
        xlabel="x (μm)",
        ylabel="y (μm)",
        zlabel="frame",
        zticks=Makie.lift(window -> _frame_ticks(source_frames, window...), state.window),
        azimuth,
        elevation,
        aspect=_box_aspect(state.roi_bounds[]),
        viewmode=:fitzoom,
        protrusions=(20, 55, 45, 20),
        xgridvisible=false,
        ygridvisible=false,
        zgridvisible=false,
        xspinesvisible=true,
        yspinesvisible=true,
        zspinesvisible=true,
        (Symbol(axis, :spinecolor_, side) => RGBf(0.30, 0.33, 0.37)
         for axis in (:x, :y, :z) for side in 1:3)...,
    )
    # Seen from above, the frame axis is a point and its labels would pile up on it.
    Makie.on(ax.elevation; update=true) do angle
        from_side = abs(angle) < 1.4
        ax.zticklabelsvisible[] == from_side || (ax.zticklabelsvisible[] = from_side;
            ax.zlabelvisible[] = from_side)
        nothing
    end
    raw_plot = _add_raw_voxels!(ax, scene, state)
    # Before the tracks: with equal z the browser draws in the order of creation.
    plane_plot = frame_inspector ? _add_image_plane!(ax, scene, state) : nothing
    tracks = _add_tracks!(ax, state, render_sets)
    link_layer = isnothing(links) ? nothing :
        _add_links!(ax, state, links; link_alpha, link_width)
    dimer_plots = _add_dimers!(ax, state, render_sets)
    limits!(ax, 0, x_extent, 0, y_extent, 0.5, n_frames + 0.5)

    inspector = frame_inspector ?
        _add_frame_inspector!(fig, views, ax, scene, state, frame_sets, under, targets) : nothing

    # Controls, one row for the 3D view and one for what is shown in both.
    panel = Makie.GridLayout(fig[5, 1]; halign=:left, tellwidth=false)
    row3d = Makie.GridLayout(panel[1, 1]; halign=:left)
    Label(row3d[1, 1], "3D view"; font=:bold, width=74, halign=:left)
    column = 2
    if state.windowed
        _choice!(row3d, column, targets, :frame_window, "Frames",
            ["±$frame_window nearby" => true, "all $n_frames" => false], state.near)
        column += 1
    end
    _choice!(row3d, column, targets, :haze, "Camera data",
        ["off" => :off, "faint" => :faint, "strong" => :strong], state.haze)
    column += 1
    if frame_inspector
        _choice!(row3d, column, targets, :highlight, "Image plane",
            ["off" => false, "on" => true], state.plane_visible)
        column += 1
    end
    if !isnothing(links)
        _choice!(row3d, column, targets, :links, "Unused links",
            ["off" => false, "on" => true], state.links_visible)
        column += 1
    end
    view_buttons = Makie.GridLayout(row3d[1, column])
    colgap!(row3d, 20)

    if frame_inspector
        row2d = Makie.GridLayout(panel[2, 1]; halign=:left)
        Label(row2d[1, 1], "Both views"; font=:bold, width=74, halign=:left)
        column = 2
        if has_truth
            _choice!(row2d, column, targets, :trajectory_source, "Show",
                ["found tracks" => :found, "true tracks" => :ground_truth], state.source)
            column += 1
        end
        if !isnothing(state.partners)
            _choice!(row2d, column, targets, :color_mode, "Color",
                ["by match" => :match, "one per track" => :track], state.color_mode)
            column += 1
        end
        _choice!(row2d, column, targets, :track_ids, "Names in image",
            ["off" => false, "on" => true], state.names_visible)
        colgap!(row2d, 20)
        rowgap!(panel, 6)
    end

    function set_top_view!()
        ax.azimuth[] = -π / 2
        ax.elevation[] = π / 2 - 0.001
        nothing
    end

    function reset_view!()
        ax.azimuth[] = azimuth
        ax.elevation[] = elevation
        state.haze[] === :faint || (state.haze[] = :faint)
        state.links_visible[] || (state.links_visible[] = true)
        if isnothing(inspector)
            limits!(ax, 0, x_extent, 0, y_extent, 0.5, n_frames + 0.5)
        else
            inspector.reset_inspector()
        end
        nothing
    end
    top_view_box = _button!(view_buttons[1, 1], targets, :top_view, "Top view", 84,
        set_top_view!)
    reset_box = _button!(view_buttons[1, 2], targets, :reset, "Reset all", 84, reset_view!)
    colgap!(view_buttons, 6)

    key = _add_key!(fig[6, 1], scene, state, render_sets;
        frame_inspector, has_truth, has_dimers)
    rowgap!(fig.layout, 8)

    # A new set has other tracks: drop the selection first, so no layer looks up an index
    # of the old set.
    Makie.on(state.source; priority=100) do _
        state.selected_track[] == 0 || (state.selected_track[] = 0)
        nothing
    end

    controls = (;
        inspector,
        state,
        targets,
        notice=state.notice,
        roi_bounds=state.roi_bounds,
        trajectory_source=state.source,
        title_text,
        summary_text,
        raw_text=_raw_text(scene),
        key,
        track_sets,
        track_render_sets=render_sets,
        raw_plot,
        plane_plot,
        trajectory_plots=tracks.plots,
        selected_trajectory_plots=tracks.selected_plots,
        track_layer=tracks,
        dimer_plots,
        top_view_box,
        reset_box,
        link_layer,
        links_plot=isnothing(link_layer) ? nothing : link_layer.plot,
        links_visible=state.links_visible,
        set_top_view=set_top_view!,
        reset_view=reset_view!,
    )
    router = _connect_events!(fig, ax, controls, render_sets)
    options = (; azimuth, elevation, link_alpha, link_width)
    self_test() = _control_self_test!(ax, scene, controls, router, options)
    fig, ax, (; controls..., control_router=router, self_test)
end

# x and y in proportion, so that the 3D box has the shape of the region it shows.
function _box_aspect((x_lower, x_upper, y_lower, y_upper))
    width, height = x_upper - x_lower, y_upper - y_lower
    longest = max(width, height)
    (max(width / longest, 0.2), max(height / longest, 0.2), 0.8)
end
