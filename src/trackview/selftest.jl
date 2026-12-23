# The control self-test: every control is operated on the built figure and the drawn
# buffers are compared with what they should show. It runs before anything is served.

function _control_self_test!(ax, scene, controls, router, options)
    (; inspector, state, targets, link_layer, track_render_sets) = controls
    checks = Dict{Symbol,Bool}()
    failures = String[]
    try
        controls.reset_view()
        checks[:reset_camera] = isapprox(ax.azimuth[], options.azimuth) &&
            isapprox(ax.elevation[], options.elevation)
        controls.set_top_view()
        checks[:top_view] = isapprox(ax.azimuth[], -π / 2) &&
            isapprox(ax.elevation[], π / 2 - 0.001)
        # No control covers another: the center of each box finds that control.
        checks[:control_hitboxes] = all(targets) do target
            router.control_at(_box_center(target.box)) === target
        end
        isnothing(inspector) || _check_inspector!(checks, ax, controls, router)
        isnothing(link_layer) || _check_links!(checks, scene, controls, options)
        haskey(scene, "trajectory_color_matches") && _check_match_colors!(checks, controls)
    catch error
        push!(failures, sprint(showerror, error))
    finally
        try
            controls.reset_view()
        catch error
            push!(failures, "reset after self-test: " * sprint(showerror, error))
        end
    end
    for (name, passed) in checks
        passed || push!(failures, string(name))
    end
    router.last_action[] = :none
    passed = isempty(failures) && !isempty(checks) && all(values(checks))
    (; passed, checks, failures)
end

# Runs the action of the option of a choice that is not active now; true when a click on
# it changes `observable`.
function _operate!(targets, name, observable)
    before = observable[]
    for target in targets
        target.name === name || continue
        target.action()
        observable[] == before || return true
    end
    false
end

function _drawn_tracks_match(controls)
    (; state, track_layer, track_render_sets) = controls
    points = track_render_sets[state.source[]].continuous_points
    track_layer.continuous_points[] == _padded(
        _line_segments(points, state.clip_box[]), track_layer.continuous_capacity,
        HIDDEN_POINT)
end

function _check_inspector!(checks, ax, controls, router)
    (; inspector, state, targets) = controls
    n_frames = state.n_frames
    test_frame = state.frame[] == n_frames ? max(1, n_frames - 1) : state.frame[] + 1
    inspector.set_frame(test_frame)
    checks[:frame_selection] = state.frame[] == test_frame
    checks[:highlight_toggle] = _operate!(targets, :highlight, state.plane_visible) &&
        controls.plane_plot.visible[] == state.plane_visible[]
    checks[:haze] = _operate!(targets, :haze, state.haze) &&
        controls.raw_plot.visible[] == (state.haze[] !== :off)
    checks[:track_id_toggle] = _operate!(targets, :track_ids, state.names_visible)
    if state.windowed
        lower, upper = state.window[]
        checks[:frame_window] = lower <= state.frame[] <= upper &&
            _drawn_tracks_match(controls) &&
            _operate!(targets, :frame_window, state.near) &&
            state.window[] == (1, n_frames) && _drawn_tracks_match(controls)
    end
    if inspector.has_ground_truth
        checks[:trajectory_source_toggle] =
            _operate!(targets, :trajectory_source, state.source) &&
            state.source[] === :ground_truth
        truth = inspector.frame_track_sets[:ground_truth]
        checks[:trajectory_source_2d_sync] =
            inspector.marks[].rings == truth.frame_label_positions[state.frame[]]
        checks[:trajectory_source_3d_sync] = _drawn_tracks_match(controls)
    end
    isnothing(state.partners) || (checks[:color_mode_toggle] =
        _operate!(targets, :color_mode, state.color_mode))

    # Follow a track of the frame, then stop.
    inspector.reset_inspector()
    data = inspector.frame_track_sets[:found]
    busy = findfirst(!isempty, data.frame_points)
    if !isnothing(busy)
        inspector.set_frame(busy)
        track = inspector.select_track_at(data.frame_points[busy][1])
        label_position = data.frame_label_positions[busy][
            findfirst(==(track), data.frame_label_tracks[busy])]
        checks[:follow_track] = track != 0 && state.selected_track[] == track &&
            inspector.marks[].chosen == [label_position] &&
            occursin(data.track_labels[track], inspector.selected_track_text[])
    end

    # One press through the root event router, including its pointer-settling path.
    inspector.reset_inspector()
    target = targets[findfirst(
        target -> target.name === :highlight, targets)]          # the "off" option
    center = _box_center(target.box)
    events = router.root_events
    events.mouseposition[] = (Float64(center[1]), Float64(center[2]))
    router.settle_task[] = nothing
    events.mousebutton[] = Makie.MouseButtonEvent(Makie.Mouse.left, Makie.Mouse.press)
    task = router.settle_task[]
    settled = !isnothing(task) && timedwait(() -> istaskdone(task), 5.0) === :ok
    events.mousebutton[] = Makie.MouseButtonEvent(Makie.Mouse.left, Makie.Mouse.release)
    checks[:root_canvas_route] = settled && router.last_action[] === :highlight &&
        !state.plane_visible[]

    x_extent, y_extent = state.extent
    inspector.set_roi((0.20f0 * x_extent, 0.80f0 * x_extent,
        0.20f0 * y_extent, 0.80f0 * y_extent))
    visible = state.roi_bounds[]
    axis_bounds = _xy_bounds(ax.finallimits[], x_extent, y_extent)
    checks[:roi_changes] = visible != (0.0f0, x_extent, 0.0f0, y_extent)
    checks[:roi_3d_sync] = !isnothing(axis_bounds) && all(
        isapprox.(visible, axis_bounds; atol=2.0f0 * eps(Float32))) &&
        _drawn_tracks_match(controls)
    expected = Point3f[(x, y, state.frame[]) for (x, y) in inspector.marks[].rings]
    checks[:frame_dots_3d_sync] =
        first(inspector.crossing_points[], length(expected)) ==
        _clipped_points(expected, state.clip_box[])
    nothing
end

function _check_links!(checks, scene, controls, options)
    (; inspector, state, targets, link_layer) = controls
    (; plot, points, n_links, weights, count_inside) = link_layer
    state.links_visible[] = true
    state.source[] === :found || (state.source[] = :found)
    drawn() = [points[][2link - 1] != HIDDEN_POINT || points[][2link] != HIDDEN_POINT
               for link in 1:n_links]
    checks[:links_count_in_bounds] =
        count(drawn()) == count_inside(state.clip_box[]) && plot.visible[]
    colors = plot.color[]
    checks[:links_alpha] = length(colors) == 2n_links && all(1:n_links) do link
        expected = _link_alpha(options.link_alpha, weights[link])
        abs(Float32(colors[2link - 1].alpha) - expected) <= 1.0f-6 &&
            abs(Float32(colors[2link].alpha) - expected) <= 1.0f-6
    end
    checks[:links_width] = _links_width_ok(options.link_width, plot.linewidth[], weights)
    toggled_off = _operate!(targets, :links, state.links_visible) &&
        !plot.visible[] && !any(drawn())
    toggled_on = _operate!(targets, :links, state.links_visible) && plot.visible[] &&
        count(drawn()) == count_inside(state.clip_box[])
    checks[:links_toggle] = toggled_off && toggled_on
    if !isnothing(inspector) && inspector.has_ground_truth
        inspector.toggle_trajectory_source()
        hidden = state.source[] === :ground_truth && !plot.visible[] && !any(drawn())
        inspector.toggle_trajectory_source()
        checks[:links_found_source_only] = hidden && plot.visible[] &&
            count(drawn()) == count_inside(state.clip_box[])
    end
    nothing
end

# In "one color per track", matched tracks have one color in both sets.
function _check_match_colors!(checks, controls)
    (; state, track_sets) = controls
    found, truth = track_sets[:found]["track_colors"], track_sets[:ground_truth]["track_colors"]
    checks[:matched_trajectory_colors] = all(enumerate(state.partners[:found])) do (track, other)
        other == 0 || found[track, :] == truth[other, :]
    end
    checks[:found_trajectory_colors_unique] = allunique(eachrow(found))
    nothing
end
