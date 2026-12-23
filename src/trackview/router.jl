# The root event router and the picking of a track in the 3D view.

# Index of the drawn track nearest to a figure position, or 0 when none passes within
# `radius` pixels. Only what the 3D box shows can be picked.
function _track_at_3d(ax, state, render, position; radius=8.0)
    origin = Point2d(minimum(ax.scene.viewport[]))
    target = Point2d(position...) - origin
    # Axis3 scales the data into its box with the scene's model matrix, which
    # `Makie.project` does not apply.
    model, camera = ax.scene.transformation.model[], ax.scene.camera
    function pixel(point)
        scaled = model * Makie.Vec4d(point[1], point[2], point[3], 1)
        Point2d(Makie.project(camera, :data, :pixel, Point3f(scaled[1:3]...))[1:2]...)
    end
    best_track, best_distance = 0, Float64(radius)
    for (points, tracks) in ((render.continuous_points, render.continuous_tracks),
                             (render.gap_points, render.gap_tracks))
        for index in 2:length(points)
            tracks[index] == tracks[index - 1] || continue
            ends = isnothing(state.clip_box[]) ? (points[index - 1], points[index]) :
                _clip_segment(points[index - 1], points[index], state.clip_box[])
            (isnothing(ends) || !all(isfinite, ends[1]) || !all(isfinite, ends[2])) && continue
            a, b = pixel(ends[1]), pixel(ends[2])
            along = b - a
            length2 = sum(abs2, along)
            t = length2 == 0 ? 0.0 : clamp(sum((target - a) .* along) / length2, 0, 1)
            distance = hypot((a + t * along - target)...)
            distance < best_distance && ((best_track, best_distance) = (tracks[index], distance))
        end
    end
    for (point, track) in zip(render.singleton_points, render.singleton_tracks)
        isnothing(state.clip_box[]) ||
            only(_clipped_points([point], state.clip_box[])) == point || continue
        distance = hypot((pixel(point) - target)...)
        distance < best_distance && ((best_track, best_distance) = (track, distance))
    end
    best_track
end

# WGLMakie sends one event stream for the whole canvas. Keep every custom control on that
# root stream; child-block event handlers can appear to work locally while failing after a
# Bonito re-serve. WGLMakie 0.13 throttles mouse position by 40 ms and sends button
# messages without coordinates, so a press is settled for 55 ms before the painted controls
# are hit-tested. Axis-native pan/zoom/rotate receives the original events.
function _connect_events!(fig, ax, controls, render_sets)
    (; inspector, state, targets) = controls
    root_events = Makie.events(fig.scene)
    pointer_serial = Ref(0)
    settle_task = Ref{Union{Nothing,Task}}(nothing)    # the latest press's settle task
    last_action = Ref(:none)                           # for the self-test and debugging
    click_origin = Ref{Union{Nothing,Point2f}}(nothing)
    connected = Ref(false)

    function control_at(position)
        index = findfirst(target -> _inside_layout(position, target.box), targets)
        isnothing(index) ? nothing : targets[index]
    end
    on_slider(position) = !isnothing(inspector) &&
        _inside_layout(position, inspector.slider_axis)
    in_image(position) = !isnothing(inspector) &&
        _inside_layout(position, inspector.frame_axis)
    in_3d(position) = !isnothing(inspector) && _inside_layout(position, ax)

    mousebutton_observer = Makie.on(root_events.mousebutton; priority=120) do event
        event.button == Makie.Mouse.left || return Makie.Consume(false)
        position = root_events.mouseposition[]
        if event.action == Makie.Mouse.press
            pointer_serial[] += 1
            serial = pointer_serial[]
            click_origin[] = in_image(position) || in_3d(position) ?
                Point2f(position) : nothing
            settle_task[] = @async begin
                sleep(0.055)
                serial == pointer_serial[] || return
                settled = root_events.mouseposition[]
                target = control_at(settled)
                if !isnothing(target)
                    target.action()
                    last_action[] = target.name
                elseif on_slider(settled)
                    inspector.stop()
                    inspector.select_frame_at(settled)
                    last_action[] = :slider
                end
            end
        elseif event.action == Makie.Mouse.release
            origin = click_origin[]
            click_origin[] = nothing
            # A press and release in one place is a click; anything longer was a drag.
            if !isnothing(origin) && hypot((Point2f(position) - origin)...) <= 4
                if in_image(position)
                    inspector.select_track_at(Makie.mouseposition(inspector.frame_axis))
                    last_action[] = :pick_in_image
                elseif in_3d(position)
                    track = _track_at_3d(ax, state, render_sets[state.source[]], position)
                    # A miss keeps the selection: rotating often starts with a click.
                    track == 0 || inspector.select_track(track)
                    last_action[] = :pick_in_3d
                end
            end
        end
        Makie.Consume(false)
    end

    mouseposition_observer = Makie.on(root_events.mouseposition; priority=120) do position
        if Makie.ispressed(root_events, Makie.Mouse.left) && on_slider(position)
            inspector.stop()
            inspector.select_frame_at(position)
            return Makie.Consume(true)
        end
        Makie.Consume(false)
    end

    keyboard_observer = Makie.on(root_events.keyboardbutton; priority=120) do event
        (isnothing(inspector) || event.action == Makie.Keyboard.release) &&
            return Makie.Consume(false)
        if event.key in (Makie.Keyboard.up, Makie.Keyboard.right)
            inspector.stop()
            inspector.set_frame(inspector.selected_frame[] + 1)
        elseif event.key in (Makie.Keyboard.down, Makie.Keyboard.left)
            inspector.stop()
            inspector.set_frame(inspector.selected_frame[] - 1)
        elseif event.key == Makie.Keyboard.space && event.action == Makie.Keyboard.press
            inspector.toggle_play()
        elseif event.key == Makie.Keyboard.escape
            inspector.select_track(0)
        else
            return Makie.Consume(false)
        end
        Makie.Consume(true)
    end

    # A Bonito reconnect creates a new browser-side scene. Notify the state again so that
    # the new scene shows the current view and not the one the figure was built with.
    function reassert_browser_state!()
        isnothing(inspector) && return nothing
        for observable in (state.frame, state.near, state.haze, state.plane_visible,
                           state.links_visible, state.names_visible, state.color_mode)
            notify(observable)
        end
        ax.azimuth[] = ax.azimuth[]
        ax.elevation[] = ax.elevation[]
        nothing
    end

    window_open_observer = Makie.on(root_events.window_open) do is_open
        connected[] = is_open
        if is_open
            @async begin
                # Let the new scene finish binding its observables first.
                sleep(0.075)
                connected[] && reassert_browser_state!()
            end
        elseif !isnothing(inspector)
            inspector.stop()
        end
        nothing
    end

    (;
        root_events,
        control_at,
        settle_task,
        last_action,
        reassert_browser_state=reassert_browser_state!,
        observers=(mousebutton_observer, mouseposition_observer, keyboard_observer,
            window_open_observer),
    )
end
