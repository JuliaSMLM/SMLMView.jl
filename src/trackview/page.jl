# The browser page of a live view.
#
# WGLMakie keeps a figure's browser state on the figure, not on the page: what each plot was
# sent, which letters the browser already has, and whether a page is open. Left alone, a page
# opened again starts from what the first page was sent, lacks the letters that page had, and
# stops following the figure when the first page's session ends, 30 s after its tab closed.
# Fetching the address without a browser starts and ends a session too, and so stops a page.
#
# So a figure is on one page at a time, and it moves to a page when a browser has loaded it.

const PAGE_COLOR = "#09090b"
const PAGE_STYLE = "position:fixed; inset:0; margin:0; background:$PAGE_COLOR"
const MOVED_NOTICE = "This view was opened in another window. Reload this page to show it here."

"""
    LivePage(figure)

A figure as the content of a live page: put it into a `Bonito.App` in place of the figure.
Every page that opens shows the figure as it is then, and the page that had it before, when it
is still open, says that the view has moved.
"""
struct LivePage
    figure::Makie.Figure
    lock::ReentrantLock
    # The content of the page that has the figure, or nothing.
    content::Base.RefValue{Any}
end

LivePage(figure::Makie.Figure) = LivePage(figure, ReentrantLock(), Ref{Any}(nothing))

function Bonito.jsrender(session::Bonito.Session, page::LivePage)
    content = Observable{Any}(Bonito.DOM.div(; style=PAGE_STYLE))
    loaded = Observable(false)
    Makie.on(session, loaded) do _
        _take_over!(page, content)
    end
    Bonito.evaljs(session, Bonito.js"$(loaded).notify(true)")
    Bonito.jsrender(session, Bonito.DOM.div(content))
end

function _take_over!(page::LivePage, content)
    @lock page.lock begin
        before = page.content[]
        before === content && return
        page.content[] = content
        _clear_browser_state!(page.figure.scene)
        isnothing(before) || (before[] = Bonito.DOM.div(MOVED_NOTICE;
            style="$PAGE_STYLE; padding:2em; color:#e4e4e7; font-family:sans-serif"))
        content[] = Bonito.DOM.div(
            WGLMakie.WithConfig(page.figure; resize_to=:parent); style=PAGE_STYLE)
    end
    nothing
end

# Leave nothing on the figure of the pages that showed it.
function _clear_browser_state!(scene)
    for screen in filter(screen -> screen isa WGLMakie.Screen, scene.current_screens)
        isnothing(screen.session) || close(screen.session)
        Makie.events(scene).window_open[] = false
        # That ends the drawing loop of a page that was drawn, and the loop then deletes the
        # browser objects of every plot. Wait for it: later it would delete the new page's.
        isready(screen.plot_initialized) &&
            timedwait(() -> !(screen in scene.current_screens), 5.0; pollint=0.01)
        close(screen; from_close=true)
        _forget_screen!(scene, screen)
    end
    Makie.for_each_atomic_plot(scene) do plot
        # The letters sent to the page before. Computed again, for a page that has none. (Not
        # needed after WGLMakie 0.13.17, whose development version keeps them with the page.)
        haskey(plot.attributes, :glyph_data) &&
            delete!(plot.attributes, :glyph_data; force=true, recursive=true)
    end
    nothing
end

# `close(screen)` takes a screen off the root scene only.
function _forget_screen!(scene, screen)
    filter!(!=(screen), scene.current_screens)
    foreach(child -> _forget_screen!(child, screen), scene.children)
end
