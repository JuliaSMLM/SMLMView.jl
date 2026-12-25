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
    # The page that has the figure, as (; content, session), or nothing.
    shown::Base.RefValue{Any}
end

LivePage(figure::Makie.Figure) = LivePage(figure, ReentrantLock(), Ref{Any}(nothing))

function Bonito.jsrender(session::Bonito.Session, page::LivePage)
    content = Observable{Any}(Bonito.DOM.div(; style=PAGE_STYLE))
    loaded = Observable(false)
    Makie.on(session, loaded) do _
        _take_over!(page, (; content, session))
    end
    Bonito.evaljs(session, Bonito.js"$(loaded).notify(true)")
    Bonito.jsrender(session, Bonito.DOM.div(content))
end

function _take_over!(page::LivePage, opened)
    last_shown = page.shown[]
    last_shown === opened && return
    # The line of the page before may have gone silent: a laptop asleep, a tunnel lost. A
    # write to it then waits until the computer gives the line up, which can take many
    # minutes, and all that follows here waits for that write. So end the line after 5 s.
    # (Bonito 4, the version for Julia 1.10, answers no request at all while a write waits.)
    cut = Timer(5) do _
        isnothing(last_shown) ||
            close(Bonito.root_session(last_shown.session).connection)
    end
    @lock page.lock begin
        before = page.shown[]
        page.shown[] = opened
        _clear_browser_state!(page.figure.scene)
        isnothing(before) || (before.content[] = Bonito.DOM.div(MOVED_NOTICE;
            style="$PAGE_STYLE; padding:2em; color:#e4e4e7; font-family:sans-serif"))
        close(cut)
        opened.content[] = Bonito.DOM.div(
            WGLMakie.WithConfig(page.figure; resize_to=:parent); style=PAGE_STYLE)
    end
    nothing
end

# Leave nothing on the figure of the pages that showed it.
function _clear_browser_state!(scene)
    for screen in filter(screen -> screen isa WGLMakie.Screen, scene.current_screens)
        isnothing(screen.session) || close(screen.session)
        # That ends the drawing loop of a page that was drawn, and the loop then deletes the
        # browser objects of every plot. Wait for it: later it would delete the new page's.
        if isready(screen.plot_initialized) &&
           timedwait(() -> !(screen in scene.current_screens), 5.0; pollint=0.01) !== :ok
            @warn "The page that showed this view before has not ended. If the view stands " *
                "still in the browser, reload the page."
        end
        close(screen; from_close=true)
    end
    _forget_pages!(scene)
    Makie.for_each_atomic_plot(scene) do plot
        # The letters sent to the page before. Computed again, for a page that has none. (Not
        # needed after WGLMakie 0.13.17, whose development version keeps them with the page.)
        haskey(plot.attributes, :glyph_data) &&
            delete!(plot.attributes, :glyph_data; force=true, recursive=true)
    end
    nothing
end

# WGLMakie takes a page that ended off the root scene only. A plot added to a scene that still
# lists one throws.
function _forget_pages!(scene)
    filter!(screen -> !(screen isa WGLMakie.Screen), scene.current_screens)
    foreach(_forget_pages!, scene.children)
end
