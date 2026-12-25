# A live view in a real browser. The page shows the figure as it is now and follows it,
# however often the address was opened before. Each page is a headless Chrome of its own, and
# the picture on the page is read back from it.
using Test
using SMLMView
using SMLMView: TrackViewer
using WGLMakie
using Downloads

const Makie = WGLMakie.Makie
const Bonito = WGLMakie.Bonito

# TEST_BROWSER names another Chrome or Chromium.
const BROWSER = get(ENV, "TEST_BROWSER") do
    names = ("google-chrome", "google-chrome-stable", "chromium", "chromium-browser", "chrome")
    found = filter(!isnothing, map(Sys.which, names))
    isempty(found) ? nothing : first(found)
end

# As Ship of Tools serves a figure: each page load puts it into a page of its own. (The real
# one also ends the page before as soon as the address is fetched.)
module PageRepl
import WGLMakie
import WGLMakie.Bonito
function wglshow(figure; open=true)
    app = Bonito.App(() -> Bonito.DOM.div(Bonito.DOM.div(figure;
        style="position:fixed; inset:0; margin:0")))
    server = Bonito.Server(app, "127.0.0.1", 9500)
    (; url="http://127.0.0.1:$(server.port)/", server)
end
end

const SEEN = []          # the screens of the pages opened so far

# A browser that draws in software keeps several processors busy. None outlives its test: it
# ends when its page does not open, and after ten minutes when the test itself was killed.
const LIMIT = isnothing(Sys.which("timeout")) ? `` : `timeout -k 10 600`

# Open the address in a new browser and wait until the figure is drawn there.
function open_page(view)
    screens = view.figure.scene.current_screens
    append!(SEEN, screens)
    # detached: the browser and its helpers are a process group, which `signal` reaches
    process = run(pipeline(detach(`$LIMIT $BROWSER --headless --no-sandbox
        --disable-gpu-sandbox --no-first-run --use-angle=swiftshader
        --enable-unsafe-swiftshader --ignore-gpu-blocklist --user-data-dir=$(mktempdir())
        --window-size=1200,760 $(view.url)`); stdout=devnull, stderr=devnull); wait=false)
    group = getpid(process)
    drawn(screen) = !(screen in SEEN) && isready(screen.plot_initialized)
    try
        timedwait(() -> any(drawn, screens), 120.0; pollint=0.05) === :ok ||
            error("the page did not show the figure within 120 s")
        screen = only(filter(drawn, screens))
        (; process, group, screen, root=Bonito.root_session(screen.session))
    catch
        signal(group, "KILL")
        rethrow()
    end
end

signal(group, name) = run(ignorestatus(`kill -s $name -- -$group`))

function close_page(page)
    kill(page.process)
    timedwait(() -> process_exited(page.process), 10.0) === :ok || signal(page.group, "KILL")
    wait(page.process)
end

# The end of a closed page's session, which Bonito keeps for a while.
wait_for_end(page) = timedwait(() -> Bonito.isclosed(page.root), 60.0; pollint=0.1)

picture(page) = Makie.colorbuffer(page.screen)
set_frame!(view, frame) = (view.controls.inspector.selected_frame[] = frame; nothing)

function same(a, b)
    size(a) == size(b) || return false
    channels(pixel) = Float64.((Makie.red(pixel), Makie.green(pixel), Makie.blue(pixel)))
    all(((p, q),) -> maximum(abs.(channels(p) .- channels(q))) < 0.05, zip(a, b))
end

function with_live_view(f; output=:server)
    scene = TrackViewer.example_scene()
    view = output === :serve ? TrackViewer._trackview(scene, PageRepl; output) :
        trackview(scene; output, port=rand(30000:45000))
    pages = []
    try
        f(view, () -> (push!(pages, open_page(view)); last(pages)))
    finally
        foreach(page -> process_running(page.process) && close_page(page), pages)
        close(output === :serve ? view.server.server : view)
    end
end

@testset "a live view in a browser" begin
    # A computer without Chrome skips these tests; GitHub's must run them.
    haskey(ENV, "CI") && @test !isnothing(BROWSER)
    isnothing(BROWSER) && @info "no Chrome or Chromium found: the browser tests are skipped"
    policy = Bonito.CLEANUP_POLICY[]
    kept = (policy.cleanup_time, policy.session_open_wait_time)
    if !isnothing(BROWSER)
        try
            Bonito.set_cleanup_time!(2 / 3600)       # a closed page's session ends after 2 s

            @testset "opened again, output=:$output" for output in (:server, :serve)
                with_live_view(; output) do view, open_view
                    first_page = open_view()
                    opening = picture(first_page)
                    set_frame!(view, 3)
                    before = picture(first_page)
                    @test !same(opening, before)
                    # at once, while Bonito still keeps the session of the closed page
                    close_page(first_page)
                    second_page = open_view()
                    shown = picture(second_page)
                    @test same(shown, before)
                    # the page follows the figure after that session has ended
                    @test wait_for_end(first_page) === :ok
                    set_frame!(view, 7)
                    @test !same(picture(second_page), shown)
                end
            end

            @testset "every letter, however the text changed before" begin
                with_live_view() do view, open_view
                    page = open_view()
                    foreach(frame -> (set_frame!(view, frame); picture(page)), (4, 6, 2, 8))
                    before = picture(page)
                    close_page(page)
                    @test wait_for_end(page) === :ok
                    page = open_view()
                    @test same(picture(page), before)
                    # nothing of the page that ended is left: a user's own plot can be added
                    lines!(view.axis, [0, 1], [0, 1], [1, 9]; color=:red, linewidth=8)
                    @test !same(picture(page), before)
                end
            end

            @testset "a fetch without a browser, and a second window" begin
                with_live_view() do view, open_view
                    page = open_view()
                    before = picture(page)
                    policy.session_open_wait_time = 2
                    @test Downloads.request(view.url).status == 200
                    sleep(6)                        # the session of the fetch has ended
                    policy.session_open_wait_time = kept[2]
                    set_frame!(view, 3)
                    moved = picture(page)
                    @test !same(moved, before)

                    second_page = open_view()
                    text = Bonito.evaljs_value(page.root, Bonito.js"document.body.innerText")
                    @test occursin("opened in another window", text)
                    @test same(picture(second_page), moved)
                    set_frame!(view, 7)
                    @test !same(picture(second_page), moved)
                end
            end

            # Bonito 4, the version for Julia 1.10, answers no request while a write waits.
            sleeping = pkgversion(Bonito) >= v"5" ? (:server,) : ()
            @testset "the computer with the first window sleeps" for output in sleeping
                with_live_view(; output) do view, open_view
                    page = open_view()
                    before = picture(page)
                    signal(page.group, "STOP")
                    isempty(LIMIT) || run(`kill -s CONT $(page.group)`)  # `timeout` stays awake
                    # Julia writes to the page until nothing more goes into the line. The
                    # count is limited: what an ended page cannot take piles up in memory.
                    writing = @async for _ in 1:60
                        Bonito.evaljs(page.root, Bonito.js"window.sent = $(rand(UInt8, 10^6))")
                    end
                    sleep(5)
                    @test !istaskdone(writing)

                    second_page = open_view()
                    @test same(picture(second_page), before)
                    # the first computer wakes up, and the view stays where it is
                    signal(page.group, "CONT")
                    sleep(5)
                    set_frame!(view, 3)
                    @test !same(picture(second_page), before)
                end
            end
        finally
            policy.cleanup_time, policy.session_open_wait_time = kept
        end
    end
end
