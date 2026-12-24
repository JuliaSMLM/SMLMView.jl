# Geometry helpers: track paths, segment clipping, fixed-length padded buffers, layout hit
# tests and bounds.

# Where unused places of a buffer go: far outside every box.
const HIDDEN_POINT = Point3f(-1.0f6, -1.0f6, -1.0f6)

function _track_paths(xs, ys, zs, fine_frames)
    continuous = Point3f[]
    gaps = Point3f[]
    separator = Point3f(NaN32, NaN32, NaN32)

    for index in eachindex(xs)
        point = Point3f(xs[index], ys[index], zs[index])
        if index > firstindex(xs) && fine_frames[index] - fine_frames[index - 1] > 1
            previous = Point3f(
                xs[index - 1],
                ys[index - 1],
                zs[index - 1],
            )
            push!(continuous, separator)
            append!(gaps, (previous, point, separator))
        end
        push!(continuous, point)
    end

    continuous, gaps
end

# Clips a segment to `box`, (x_lower, x_upper, y_lower, y_upper, z_lower, z_upper). Returns
# the two ends, or nothing when no part is inside.
function _clip_segment(first_point, second_point, box)
    all(isfinite, first_point) && all(isfinite, second_point) || return nothing

    x_lower, x_upper, y_lower, y_upper = box
    # Clip in z first; the rest is the x-y clip of the shortened segment.
    clipped = _clip_segment_z(first_point, second_point, box[5], box[6])
    isnothing(clipped) && return nothing
    first_point, second_point = clipped
    delta_x = second_point[1] - first_point[1]
    delta_y = second_point[2] - first_point[2]
    lower_fraction = 0.0f0
    upper_fraction = 1.0f0

    for (direction, distance) in (
        (-delta_x, first_point[1] - x_lower),
        (delta_x, x_upper - first_point[1]),
        (-delta_y, first_point[2] - y_lower),
        (delta_y, y_upper - first_point[2]),
    )
        if iszero(direction)
            distance >= 0 || return nothing
            continue
        end
        fraction = distance / direction
        if direction < 0
            lower_fraction = max(lower_fraction, fraction)
        else
            upper_fraction = min(upper_fraction, fraction)
        end
        lower_fraction <= upper_fraction || return nothing
    end

    delta_z = second_point[3] - first_point[3]
    (
        Point3f(
            first_point[1] + lower_fraction * delta_x,
            first_point[2] + lower_fraction * delta_y,
            first_point[3] + lower_fraction * delta_z,
        ),
        Point3f(
            first_point[1] + upper_fraction * delta_x,
            first_point[2] + upper_fraction * delta_y,
            first_point[3] + upper_fraction * delta_z,
        ),
    )
end

function _clip_segment_z(first_point, second_point, z_lower, z_upper)
    z1, z2 = first_point[3], second_point[3]
    max(z1, z2) >= z_lower && min(z1, z2) <= z_upper || return nothing
    at(z) = first_point + (z - z1) / (z2 - z1) * (second_point - first_point)
    (
        z_lower <= z1 <= z_upper ? first_point : at(clamp(z1, z_lower, z_upper)),
        z_lower <= z2 <= z_upper ? second_point : at(clamp(z2, z_lower, z_upper)),
    )
end

function _line_segments(points)
    # WGLMakie may compact NaN vertices while leaving a separately uploaded per-vertex
    # color buffer unchanged. A finite, degenerate off-screen pair in place of each
    # separator keeps geometry and colors index-aligned.
    output = fill(HIDDEN_POINT, 2 * max(length(points) - 1, 0))
    for index in 2:length(points)
        first_point, second_point = points[index - 1], points[index]
        all(isfinite, first_point) && all(isfinite, second_point) || continue
        output[2index - 3], output[2index - 2] = first_point, second_point
    end
    output
end

function _segment_colors(colors)
    output = Vector{eltype(colors)}(undef, 2 * max(length(colors) - 1, 0))
    for second_index in 2:length(colors)
        output_index = 2 * (second_index - 2) + 1
        output[output_index] = colors[second_index - 1]
        output[output_index + 1] = colors[second_index]
    end
    output
end

function _inside_box(point, (x_lower, x_upper, y_lower, y_upper, z_lower, z_upper))
    x_lower <= point[1] <= x_upper && y_lower <= point[2] <= y_upper &&
        z_lower <= point[3] <= z_upper
end

_clipped_points(points, box) =
    [_inside_box(point, box) ? point : HIDDEN_POINT for point in points]

# The corners of an axis's limits as (x, x, y, y, z, z).
function _box_bounds(limits)
    lower, upper = minimum(limits), maximum(limits)
    Float32.((lower[1], upper[1], lower[2], upper[2], lower[3], upper[3]))
end

function _padded(values, capacity, filler)
    output = fill(filler, capacity)
    copyto!(output, 1, values, 1, min(length(values), capacity))
    output
end

function _inside_layout(position, layout_object)
    bbox = layout_object.layoutobservables.computedbbox[]
    extent = widths(bbox)
    bbox.origin[1] <= position[1] <= bbox.origin[1] + extent[1] &&
        bbox.origin[2] <= position[2] <= bbox.origin[2] + extent[2]
end

function _xy_bounds(limits, x_extent, y_extent)
    lower = minimum(limits)
    upper = maximum(limits)
    x_lower = clamp(lower[1], 0, x_extent)
    x_upper = clamp(upper[1], 0, x_extent)
    y_lower = clamp(lower[2], 0, y_extent)
    y_upper = clamp(upper[2], 0, y_extent)
    x_lower < x_upper && y_lower < y_upper || return nothing
    Float32.((x_lower, x_upper, y_lower, y_upper))
end
