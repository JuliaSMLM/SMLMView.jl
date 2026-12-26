#=============================================================================
# Constants and type definitions
=============================================================================#

const ZOOM_LEVELS = (0.25, 0.5, 1.0, 2.0, 4.0, 8.0, 16.0)
const DEFAULT_ZOOM_IDX = 3  # 1.0x (index into ZOOM_LEVELS)
const DIM_KEY_TIMEOUT = 0.5  # seconds for two-number dim selection
const DEFAULT_PORT = 8080  # Default port for Bonito server (VSCode WebSocket-compatible)

# Available colormaps for cycling with 'c' key
const COLORMAPS = (:grays, :inferno, :viridis, :turbo, :plasma, :twilight)

# Intensity mapping modes for cycling with 'm' key
# Each is (name, clip, transform)
# clip=(0.0, 1.0) means full min-max range (no percentile clipping)
const MAPPINGS = (
    (name=:linear,  clip=(0.0, 1.0),   transform=:linear),  # Full min-max range
    (name=:log,     clip=(0.0, 1.0),   transform=:log),     # Log with full range
    (name=:p1_99,   clip=(0.01, 0.99), transform=:linear),  # 1%-99% percentile
    (name=:p5_95,   clip=(0.05, 0.95), transform=:linear),  # 5%-95% percentile
)

# Stretch modes for cycling with 'g' key
# :global = colorrange from entire dataset, :slice = colorrange from current slice
const STRETCH_MODES = (:global, :slice)

# RGB type from Makie/ColorTypes (re-exported by WGLMakie)
const RGB = WGLMakie.Makie.RGB
const Colorant = WGLMakie.Makie.Colorant

"""
    DEFAULT_CHANNEL_COLORS

Cyan, magenta and yellow. The first two are the default colors of a composite of two channels,
which overlap in white. Three channels are drawn in red, green and blue by default: the
channels add as light, so of cyan, magenta and yellow any two at full signal already give
white, the same as all three.
"""
const DEFAULT_CHANNEL_COLORS = (
    RGB{Float64}(0.0, 1.0, 1.0),  # Cyan
    RGB{Float64}(1.0, 0.0, 1.0),  # Magenta
    RGB{Float64}(1.0, 1.0, 0.0),  # Yellow
)

"""
    CHANNEL_COLOR_PRESETS

Named color presets for multi-channel composite viewing.
Available presets: `:cmy` (cyan, magenta, yellow), `:rgb` (red, green, blue; the default for
three channels) and `:mgc` (magenta, green, cyan). Only `:rgb` gives every combination of
three channels its own color. With `:cmy` any two channels at full signal are white, like all
three; with `:mgc` the second channel does not show where the third is at full signal.
"""
const CHANNEL_COLOR_PRESETS = Dict{Symbol, NTuple{3, RGB{Float64}}}(
    :cmy => (RGB{Float64}(0.0, 1.0, 1.0), RGB{Float64}(1.0, 0.0, 1.0), RGB{Float64}(1.0, 1.0, 0.0)),
    :rgb => (RGB{Float64}(1.0, 0.0, 0.0), RGB{Float64}(0.0, 1.0, 0.0), RGB{Float64}(0.0, 0.0, 1.0)),
    :mgc => (RGB{Float64}(1.0, 0.0, 1.0), RGB{Float64}(0.0, 1.0, 0.0), RGB{Float64}(0.0, 1.0, 1.0)),
)

# The colors of `n_channels` (2 or 3) channels when the caller gives none.
default_channel_colors(n_channels) =
    n_channels == 3 ? CHANNEL_COLOR_PRESETS[:rgb] : DEFAULT_CHANNEL_COLORS[1:n_channels]
