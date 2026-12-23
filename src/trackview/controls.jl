# Painted controls. Every control is a box on the figure plus an action; the root event
# router in router.jl hit-tests the boxes. A choice shows all its options side by side with
# the active one lit, so its state can be read without trying it.

struct ControlTarget
    name::Symbol
    box::Box
    action::Function
end

const CONTROL_HEIGHT = 26
_control_width(text) = 16 + 7.4 * length(text)

function _paint_box!(position, text, width, active; corner=5)
    fill = Makie.lift(on -> on ? RGBf(0.10, 0.46, 0.60) : RGBf(0.12, 0.135, 0.16), active)
    stroke = Makie.lift(on -> on ? RGBf(0.45, 0.85, 1.00) : RGBf(0.32, 0.35, 0.40), active)
    color = Makie.lift(on -> on ? RGBf(1, 1, 1) : RGBf(0.66, 0.69, 0.74), active)
    box = Box(position; color=fill, strokecolor=stroke, strokewidth=1.0,
        cornerradius=corner, width, height=CONTROL_HEIGHT, z=-1)
    Label(position, text; color, fontsize=13, tellwidth=false, tellheight=false)
    box
end

# A labelled row of options bound to `observable`; clicking an option selects it.
function _choice!(grid, column, targets, name, label, options, observable)
    cell = Makie.GridLayout(grid[1, column])
    Label(cell[1, 1], label; color=DIM_TEXT_COLOR, fontsize=13)
    for (index, (text, value)) in enumerate(options)
        active = Makie.lift(==(value), observable)
        box = _paint_box!(cell[1, index + 1], text, _control_width(text), active)
        push!(targets, ControlTarget(name, box, () -> begin
            observable[] == value || (observable[] = value)
            nothing
        end))
    end
    colgap!(cell, 3)
    colgap!(cell, 1, 7)
    cell
end

# A push button; `text` may be an observable, so its width is given.
function _button!(position, targets, name, text, width, action;
        active=Makie.Observable(false))
    box = _paint_box!(position, text, width, active; corner=9)
    push!(targets, ControlTarget(name, box, action))
    box
end

function _box_center(box)
    bounds = box.layoutobservables.computedbbox[]
    Point2f(bounds.origin .+ 0.5f0 .* widths(bounds))
end

# Text wrapped to the figure's width. Makie's `word_wrap` keeps the height of an earlier
# width after a resize, which leaves empty rows, so the lines are broken here.
function _wrapped(fig, text, fontsize)
    text isa Makie.Observable || (text = Makie.Observable(text))
    Makie.lift(text, fig.scene.viewport; ignore_equal_values=true) do content, viewport
        _break_lines(content, floor(Int, (widths(viewport)[1] - 40) / (0.49 * fontsize)))
    end
end

function _break_lines(text, most)
    lines = [""]
    for word in split(text, ' ')
        if !isempty(lines[end]) && length(lines[end]) + 1 + length(word) > most
            push!(lines, "")
        end
        lines[end] = isempty(lines[end]) ? String(word) : lines[end] * " " * word
    end
    join(rstrip.(lines), "\n")
end
