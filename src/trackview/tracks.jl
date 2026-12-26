# Track sets (found / ground truth): render data for the 3D layers, per-frame
# data for the 2D inspector, and dimer episodes.

# The part of a canonical scene that lies in the movie, and how many of its track positions
# do not, of how many. `first_frame` is the number that tracks, dimers and links give the first
# image; here it becomes 1. A track outside the movie stays, without positions, so that the
# arrays with one entry per track stay aligned; dimer episodes and links outside go.
function _movie_part(scene, first_frame)
    n_frames, sub_steps = length(scene["source_frames"]), scene["sub_steps"]
    shift = Int(first_frame) - 1
    in_movie(z) = 0.5f0 <= z <= n_frames + 0.5f0
    total = outside = 0
    function part(set)
        set = copy(set)
        for kind in ("track", "dimer")
            haskey(set, kind * "_fine_frames") || continue
            frames = [path .- sub_steps * shift for path in set[kind * "_fine_frames"]]
            zs = [path .- Float32(shift) for path in set[kind * "_z"]]
            kept = [findall(((frame, z),) -> 1 <= frame <= sub_steps * n_frames && in_movie(z),
                        collect(zip(path...))) for path in zip(frames, zs)]
            if kind == "track"
                total += sum(length, frames; init=0)
                outside += sum(length, frames; init=0) - sum(length, kept; init=0)
            end
            entries = kind == "track" ? eachindex(kept) : findall(!isempty, kept)
            for (key, paths) in ("_fine_frames" => frames, "_z" => zs,
                                 "_x" => set[kind * "_x"], "_y" => set[kind * "_y"])
                set[kind * key] = [paths[entry][kept[entry]] for entry in entries]
            end
            kind == "dimer" || continue
            set["dimer_labels"] = set["dimer_labels"][entries]
            for key in ("dimer_track_indices", "dimer_track_ids")
                haskey(set, key) && (set[key] = set[key][entries, :])
            end
        end
        set
    end
    result = part(scene)
    haskey(scene, "ground_truth_tracks") &&
        (result["ground_truth_tracks"] = part(scene["ground_truth_tracks"]))
    if haskey(scene, "links")
        links = result["links"] = copy(scene["links"])
        links["z0"], links["z1"] = links["z0"] .- Float32(shift), links["z1"] .- Float32(shift)
        near(z) = 0.5f0 - n_frames <= z <= 2.0f0 * n_frames + 0.5f0
        kept = findall(((a, b),) -> (in_movie(a) || in_movie(b)) && near(a) && near(b),
            collect(zip(links["z0"], links["z1"])))
        for spec in LINK_SPECS
            links[spec.key] = links[spec.key][kept]
        end
    end
    (; scene=result, outside, total)
end

function _dimer_data(scene)
    xs = get(scene, "dimer_x", Vector{Vector{Float32}}())
    ys = get(scene, "dimer_y", Vector{Vector{Float32}}())
    zs = get(scene, "dimer_z", Vector{Vector{Float32}}())
    fine_frames = get(
        scene,
        "dimer_fine_frames",
        Vector{Vector{Int}}(),
    )
    labels = String.(get(scene, "dimer_labels", String[]))
    track_indices = Int.(get(scene, "dimer_track_indices", zeros(Int, 0, 2)))
    track_ids = Int.(get(scene, "dimer_track_ids", zeros(Int, 0, 2)))
    n_episodes = length(xs)
    length(ys) == n_episodes ||
        throw(ArgumentError("dimer x/y paths must align"))
    length(zs) == n_episodes ||
        throw(ArgumentError("dimer x/z paths must align"))
    length(fine_frames) == n_episodes ||
        throw(ArgumentError("dimer paths/fine frames must align"))
    length(labels) == n_episodes ||
        throw(ArgumentError("dimer paths/labels must align"))
    size(track_indices) == (n_episodes, 2) ||
        throw(ArgumentError("dimer track-index pairs must be n×2"))
    size(track_ids) == (n_episodes, 2) ||
        throw(ArgumentError("dimer track-id pairs must be n×2"))
    for episode_index in 1:n_episodes
        n_points = length(xs[episode_index])
        n_points > 0 || throw(ArgumentError("dimer episodes cannot be empty"))
        length(ys[episode_index]) == n_points ||
            throw(ArgumentError("dimer episode x/y lengths must align"))
        length(zs[episode_index]) == n_points ||
            throw(ArgumentError("dimer episode x/z lengths must align"))
        length(fine_frames[episode_index]) == n_points ||
            throw(ArgumentError("dimer episode positions/frames must align"))
    end
    (;
        xs,
        ys,
        zs,
        fine_frames,
        labels,
        track_indices,
        track_ids,
        n_episodes,
    )
end

function _track_sets(scene)
    sets = Dict{Symbol,Any}(:found => scene)
    if haskey(scene, "ground_truth_tracks")
        sets[:ground_truth] = scene["ground_truth_tracks"]
    end
    sets
end

# The batched 3D geometry of a track set. NaN points separate tracks; `*_tracks` gives the
# track index of every vertex, from which the colors are looked up.
function _track_render_data(track_scene)
    n_tracks = length(track_scene["track_x"])
    size(track_scene["track_colors"]) == (n_tracks, 3) ||
        throw(ArgumentError("track colors must be n_tracks×3"))
    continuous_points, continuous_tracks = Point3f[], Int[]
    gap_points, gap_tracks = Point3f[], Int[]
    singleton_points, singleton_tracks = Point3f[], Int[]
    separator = Point3f(NaN32, NaN32, NaN32)

    for track_index in 1:n_tracks
        xs = track_scene["track_x"][track_index]
        ys = track_scene["track_y"][track_index]
        zs = track_scene["track_z"][track_index]
        fine_frames = track_scene["track_fine_frames"][track_index]
        length(ys) == length(xs) == length(zs) == length(fine_frames) ||
            throw(ArgumentError("trajectory positions and fine frames must align"))
        isempty(xs) && continue
        if length(xs) == 1
            push!(singleton_points, Point3f(xs[1], ys[1], zs[1]))
            push!(singleton_tracks, track_index)
        end
        continuous, gaps = _track_paths(xs, ys, zs, fine_frames)
        push!(continuous, separator)
        append!(continuous_points, continuous)
        append!(continuous_tracks, fill(track_index, length(continuous)))
        append!(gap_points, gaps)
        append!(gap_tracks, fill(track_index, length(gaps)))
    end

    dimers = _dimer_data(track_scene)
    dimer_points = Point3f[]
    dimer_onset_points = Point3f[]
    dimer_label_points = Point3f[]
    dimer_labels = String[]
    for episode_index in 1:dimers.n_episodes
        episode_points = Point3f[
            Point3f(x, y, z)
            for (x, y, z) in zip(
                dimers.xs[episode_index],
                dimers.ys[episode_index],
                dimers.zs[episode_index],
            )
        ]
        append!(dimer_points, episode_points)
        push!(dimer_points, separator)
        push!(dimer_onset_points, first(episode_points))
        push!(dimer_label_points, episode_points[cld(length(episode_points), 2)])
        push!(dimer_labels, dimers.labels[episode_index])
    end

    (;
        track_scene,
        n_tracks,
        dimers,
        continuous_points,
        continuous_tracks,
        gap_points,
        gap_tracks,
        singleton_points,
        singleton_tracks,
        dimer_points,
        dimer_onset_points,
        dimer_label_points,
        dimer_labels,
    )
end

function _frame_track_data(track_scene, n_frames, sub_steps)
    n_tracks = length(track_scene["track_x"])
    track_ids = _track_ids(track_scene)
    length(track_ids) == n_tracks ||
        throw(ArgumentError("track IDs must align with serialized trajectories"))
    frame_points = [Point2f[] for _ in 1:n_frames]
    frame_point_track_indices = [Int[] for _ in 1:n_frames]
    frame_label_positions = [Point2f[] for _ in 1:n_frames]
    frame_label_texts = [String[] for _ in 1:n_frames]
    frame_label_tracks = [Int[] for _ in 1:n_frames]
    frame_dimer_label_positions = [Point2f[] for _ in 1:n_frames]
    frame_dimer_label_texts = [String[] for _ in 1:n_frames]
    label_prefix = String(get(track_scene, "track_label_prefix", "T"))
    track_labels = String.(get(
        track_scene,
        "track_labels",
        ["$label_prefix$index" for index in 1:n_tracks],
    ))
    length(track_labels) == n_tracks ||
        throw(ArgumentError("track labels must align with serialized trajectories"))
    for track_index in 1:n_tracks
        track_points_by_frame = Dict{Int,Vector{Point2f}}()
        for point_index in eachindex(track_scene["track_x"][track_index])
            fine_frame = track_scene["track_fine_frames"][track_index][point_index]
            frame_index = fld(fine_frame - 1, sub_steps) + 1
            1 <= frame_index <= n_frames || continue
            point = Point2f(
                track_scene["track_x"][track_index][point_index],
                track_scene["track_y"][track_index][point_index],
            )
            push!(frame_points[frame_index], point)
            push!(frame_point_track_indices[frame_index], track_index)
            push!(get!(track_points_by_frame, frame_index, Point2f[]), point)
        end
        for (frame_index, points) in track_points_by_frame
            inverse_count = inv(length(points))
            push!(frame_label_positions[frame_index], Point2f(
                sum(point[1] for point in points) * inverse_count,
                sum(point[2] for point in points) * inverse_count,
            ))
            push!(frame_label_texts[frame_index], track_labels[track_index])
            push!(frame_label_tracks[frame_index], track_index)
        end
    end

    dimers = _dimer_data(track_scene)
    for episode_index in 1:dimers.n_episodes
        episode_points = Dict{Int,Vector{Point2f}}()
        for point_index in eachindex(dimers.xs[episode_index])
            fine_frame = dimers.fine_frames[episode_index][point_index]
            frame_index = fld(fine_frame - 1, sub_steps) + 1
            1 <= frame_index <= n_frames || continue
            point = Point2f(
                dimers.xs[episode_index][point_index],
                dimers.ys[episode_index][point_index],
            )
            push!(get!(episode_points, frame_index, Point2f[]), point)
        end
        for (frame_index, points) in episode_points
            inverse_count = inv(length(points))
            push!(frame_dimer_label_positions[frame_index], Point2f(
                sum(point[1] for point in points) * inverse_count,
                sum(point[2] for point in points) * inverse_count,
            ))
            push!(frame_dimer_label_texts[frame_index], dimers.labels[episode_index])
        end
    end

    # The path in the image: one segment per pair of successive points of a track, with the
    # frame indices of its two ends. `trail_ending` lists them by the frame they end in, so
    # that a frame looks only at the segments near it.
    trail_segments = @NamedTuple{first::Point2f, last::Point2f, from::Int, to::Int,
        track::Int}[]
    trail_ending = [eltype(trail_segments)[] for _ in 1:n_frames]
    track_frames = Vector{Vector{Int}}(undef, n_tracks)
    for track_index in 1:n_tracks
        xs, ys = track_scene["track_x"][track_index], track_scene["track_y"][track_index]
        frames = Int[fld(fine_frame - 1, sub_steps) + 1
                     for fine_frame in track_scene["track_fine_frames"][track_index]]
        track_frames[track_index] = sort(unique(filter(in(1:n_frames), frames)))
        for index in 2:length(xs)
            from, to = minmax(frames[index - 1], frames[index])
            segment = (; first=Point2f(xs[index - 1], ys[index - 1]),
                last=Point2f(xs[index], ys[index]), from, to, track=track_index)
            push!(trail_segments, segment)
            to <= n_frames && push!(trail_ending[max(to, 1)], segment)
        end
    end

    (;
        track_scene,
        n_tracks,
        track_ids,
        track_labels,
        frame_points,
        frame_point_track_indices,
        frame_label_positions,
        frame_label_texts,
        frame_label_tracks,
        frame_dimer_label_positions,
        frame_dimer_label_texts,
        trail_segments,
        trail_ending,
        track_frames,
    )
end

# Ids of the tracks of a set: its `track_ids`, else 1:n_tracks.
function _track_ids(track_scene)
    Int.(get(track_scene, "track_ids", collect(1:length(track_scene["track_x"]))))
end

# Most trail segments shown at any one frame: a segment shows from its last frame until its
# first frame is more than TRAIL_FRAMES back.
function _trail_capacity(segments, n_frames)
    change = zeros(Int, n_frames + 1)
    for segment in segments
        first_shown = max(segment.to, 1)
        last_shown = min(segment.from + TRAIL_FRAMES, n_frames)
        first_shown <= last_shown || continue
        change[first_shown] += 1
        change[last_shown + 1] -= 1
    end
    maximum(cumsum(change); init=0)
end
