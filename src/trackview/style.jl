# Colors of the viewer, the names of the track sets, the pairs of whole tracks between them,
# and the plain-language texts that state it.

const BACKGROUND = RGBf(0.035, 0.038, 0.045)
const TEXT_COLOR = RGBf(0.90, 0.92, 0.95)
const DIM_TEXT_COLOR = RGBf(0.72, 0.75, 0.80)
const MATCHED_COLOR = RGBf(0.35, 0.85, 1.00)       # paired: found and true
const UNMATCHED_COLOR = RGBf(1.00, 0.55, 0.10)     # found, paired with no true track
const MISSED_COLOR = RGBf(1.00, 0.35, 0.85)        # true, no found partner or position
const SELECTED_COLOR = RGBf(1.00, 0.95, 0.25)      # the track being followed
const PLANE_COLOR = RGBf(0.45, 0.62, 0.70)
const LINK_COLOR = RGBf(0.72, 0.58, 1.00)
const DIMER_COLOR = RGBf(1.00, 0.80, 0.14)

# Opacity of the other tracks while one is followed, in 3D and in the image.
const FADE_3D = 0.28f0
const FADE_2D = 0.6f0
# Frames of path drawn behind each ring in the image.
const TRAIL_FRAMES = 15
# Opacity factor of the raw voxels for each choice of the camera data control: `:full` draws
# the opacities the scene gives, and is the opening setting.
const HAZE_FACTORS = Dict(:off => 0.0f0, :faint => 0.4f0, :full => 1.0f0)

_with_alpha(color, alpha) = RGBAf(color.r, color.g, color.b, alpha)

# The scene's track colors, lifted a little, for the black background. Only one that would
# still be too dark to see there is mixed with white, up to a luminance of 0.35.
function _own_track_colors(track_scene)
    map(eachrow(track_scene["track_colors"])) do row
        color = 0.18f0 .+ 0.82f0 .* row
        luminance = 0.299f0 * color[1] + 0.587f0 * color[2] + 0.114f0 * color[3]
        white = max(0.0f0, (0.35f0 - luminance) / (1 - luminance))
        RGBf((color .+ white .* (1 .- color))...)
    end
end

# What the sets are called on the screen. "Found" and "true" are used only when the scene
# gives a truth: `trajectory_color_matches`, which pairs found tracks with truth ids. Any
# other second set, such as the result of another tracker, goes by its own name, and
# nothing is called missed or false. `short` fits a button.
struct SetNames
    has_truth::Bool
    full::Dict{Symbol,String}
    short::Dict{Symbol,String}
end

function SetNames(scene, track_sets)
    has_truth = haskey(scene, "trajectory_color_matches")
    unnamed = Dict(:found => "first set", :ground_truth => "second set")
    full = Dict(set => get(data, "display_name", unnamed[set]) for (set, data) in track_sets)
    short = Dict(set => _shortened(name) for (set, name) in full)
    allunique(values(short)) || (short = Dict(set => unnamed[set] for set in keys(full)))
    SetNames(has_truth, full, short)
end

_shortened(text; most=20) =
    length(text) <= most ? text : rstrip(first(text, most - 1)) * "…"

const TRUTH_WORDS = Dict(:found => "found", :ground_truth => "true")

# "found track T2", or "track T2 of Tracker A"
_track_text(names, set, label) = names.has_truth ? "$(TRUTH_WORDS[set]) track $label" :
    "track $label of $(names.full[set])"
_no_track_text(names, set) = names.has_truth ? "no $(TRUTH_WORDS[set]) track" :
    "no track of $(names.full[set])"

# The match of whole tracks between the two sets: for each set, the index of each track's
# partner in the other set (0 for none), or nothing when the scene does not say. Read from
# `trajectory_color_matches`, else from `matched_other_ids` of either set.
function _track_partners(track_sets)
    haskey(track_sets, :ground_truth) || return nothing
    found, truth = track_sets[:found], track_sets[:ground_truth]
    found_index = Dict(id => index for (index, id) in enumerate(_track_ids(found)))
    truth_index = Dict(id => index for (index, id) in enumerate(_track_ids(truth)))
    pairs = if haskey(found, "trajectory_color_matches")
        [(found_index[match.estimate_id], truth_index[match.truth_id])
         for match in found["trajectory_color_matches"]]
    elseif haskey(found, "matched_other_ids")
        [(index, get(truth_index, id, 0))
         for (index, id) in enumerate(found["matched_other_ids"])]
    elseif haskey(truth, "matched_other_ids")
        [(get(found_index, id, 0), index)
         for (index, id) in enumerate(truth["matched_other_ids"])]
    else
        return nothing
    end
    partners = Dict(:found => zeros(Int, length(found_index)),
        :ground_truth => zeros(Int, length(truth_index)))
    for (found_track, truth_track) in pairs
        (found_track == 0 || truth_track == 0) && continue
        partners[:found][found_track] = truth_track
        partners[:ground_truth][truth_track] = found_track
    end
    partners
end

# Color of each track of the displayed set, with the fade of the tracks not followed.
function _display_colors(source, mode, own_colors, partners, selected, fade)
    colors = if mode === :match
        lonely = source === :found ? UNMATCHED_COLOR : MISSED_COLOR
        RGBf[partner == 0 ? lonely : MATCHED_COLOR for partner in partners[source]]
    else
        own_colors[source]
    end
    RGBAf[
        index == selected ? _with_alpha(SELECTED_COLOR, 1.0f0) :
        _with_alpha(color, selected == 0 ? 1.0f0 : fade)
        for (index, color) in enumerate(colors)
    ]
end

_plural(count, word) = "$count $word" * (count == 1 ? "" : "s")
_short(value) = isinteger(value) && abs(value) < 1e9 ? string(Int(value)) :
    string(round(value; sigdigits=3))

# The true track under each position of the found tracks: for each found track, one entry
# per position, in frame order: the frame index, and the index of the nearest true track that
# has a position within `gate` in that frame, or 0.
function _molecules_under(found, truth, gate)
    under = [@NamedTuple{frame::Int, molecule::Int}[] for _ in 1:found.n_tracks]
    for (frame, points, tracks, true_points, true_tracks) in zip(
            eachindex(found.frame_points), found.frame_points, found.frame_point_track_indices,
            truth.frame_points, truth.frame_point_track_indices)
        for (point, track) in zip(points, tracks)
            nearest, distance = 0, gate
            for (other, true_track) in zip(true_points, true_tracks)
                separation = hypot((other - point)...)
                separation <= distance && ((nearest, distance) = (true_track, separation))
            end
            push!(under[track], (; frame, molecule=nearest))
        end
    end
    under
end

_on_molecule(positions) = count(position -> position.molecule != 0, positions)

# The stretches of frames a found track spends on each true track, in order. Positions on
# no molecule do not end a stretch; coming back to an earlier molecule starts a new one.
function _under_text(positions, labels, source_frames; most=4)
    stretches = @NamedTuple{molecule::Int, first::Int, last::Int}[]
    for (; frame, molecule) in positions
        molecule == 0 && continue
        if !isempty(stretches) && stretches[end].molecule == molecule
            stretches[end] = (; molecule, first=stretches[end].first, last=frame)
        else
            push!(stretches, (; molecule, first=frame, last=frame))
        end
    end
    isempty(stretches) && return "It lies on no true molecule"
    texts = map(first(stretches, most)) do (; molecule, first, last)
        from, to = source_frames[first], source_frames[last]
        labels[molecule] * (first == last ? " (frame $from)" : " (frames $from to $to)")
    end
    rest = length(stretches) - length(texts)
    text = "It lies on $(join(texts, ", ", length(texts) == 2 && rest == 0 ? " and " : ", "))"
    rest == 0 || (text *= " and $rest more")
    missing_here = length(positions) - _on_molecule(positions)
    missing_here == 0 ? text :
        "$text; $missing_here of its $(length(positions)) positions on none"
end

# One line on what the scene holds and, when the truth is there, how well it was found.
# The pairing is of whole tracks, so a track broken in two, or one that switches from
# one molecule to another, can stay unpaired; the line says how many of the unpaired tracks
# lie on true molecules (in at least half of their positions) all the same.
function _summary_text(scene, track_sets, names, n_frames, partners, under)
    found = track_sets[:found]
    n_found = count(!isempty, found["track_x"])          # those with a position in the movie
    haskey(track_sets, :ground_truth) ||
        return "$(_plural(n_found, "track")) found in $(_plural(n_frames, "frame"))" *
            (haskey(found, "display_name") ? "  (found by: $(names.full[:found]))" : "")
    n_other = count(!isempty, track_sets[:ground_truth]["track_x"])
    # Only the scene knows how near its pairs had to be.
    within = haskey(scene, "trajectory_color_match_gate") ?
        " (within $(_short(scene["trajectory_color_match_gate"])) μm)" : ""
    if !names.has_truth
        text = "Two sets of tracks.  $(names.full[:found]): $(_plural(n_found, "track")).  " *
            "$(names.full[:ground_truth]): $(_plural(n_other, "track"))."
        isnothing(partners) || (text *= "  $(_plural(count(!=(0), partners[:found]), "pair")) " *
            "of matching tracks between them$within.")
        return text
    end
    unpaired = [track for (track, partner) in enumerate(partners[:found])
                if partner == 0 && !isempty(found["track_x"][track])]
    text = "The tracker found $(_plural(n_found, "track")); there are " *
        "$(_plural(n_other, "true track")).  $(n_found - length(unpaired)) of them pair " *
        "up$within."
    if !isempty(unpaired)
        n_on = count(unpaired) do track
            !isempty(under[track]) && 2_on_molecule(under[track]) >= length(under[track])
        end
        text *= "  Of the tracker's other $(length(unpaired)), $n_on follow true " *
            "molecules (pieces or switches), $(length(unpaired) - n_on) follow none."
    end
    named = ["$(TRUTH_WORDS[set]): $(names.full[set])" for set in (:found, :ground_truth)
             if haskey(track_sets[set], "display_name")]
    isempty(named) ? text : "$text  ($(join(named, "; ")))"
end

# What the gray means, in the units of the scene.
function _raw_text(scene)
    unit = String(get(scene, "raw_intensity_unit", "photons"))
    if get(scene, "raw_render_mode", "thresholded") == "all_voxels"
        "camera data; white is $(_short(scene["raw_normalization_high"])) $unit or more"
    else
        percent = round(100 * (1 - scene["raw_quantile"]); digits=2)
        "camera data: the brightest $percent%, above " *
        "$(_short(scene["raw_threshold"])) $unit"
    end
end

# First and last frame index of the 3D window of `2half + 1` frames around `frame`,
# shifted at the ends of the movie so that its height does not change.
function _frame_window(frame, n_frames, half)
    lower = clamp(frame - half, 1, max(1, n_frames - 2half))
    (lower, min(n_frames, lower + 2half))
end

# Positions and labels of round frame numbers between two frame indices.
function _frame_ticks(source_frames, lower, upper; most=6)
    for step in (1, 2, 5, 10, 20, 25, 50, 100, 200, 250, 500, 1000, 2000, 5000, 10000)
        indices = [index for index in lower:upper if source_frames[index] % step == 0]
        length(indices) <= most || continue
        length(indices) >= 2 && return (Float64.(indices), string.(source_frames[indices]))
        break
    end
    indices = unique(round.(Int, range(lower, upper; length=min(4, upper - lower + 1))))
    (Float64.(indices), string.(source_frames[indices]))
end
