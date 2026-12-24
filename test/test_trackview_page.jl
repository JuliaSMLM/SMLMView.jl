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

# As Ship of Tools serves a figure: each page load puts it into a page of its own.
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
const LIMIT = isnothing(Sys.which("timeout")) ? `` : `timeout 600`

# Open the address in a new browser and wait until the figure is drawn there.
function open_page(view)
    screens = view.figure.scene.current_screens
    append!(SEEN, screens)
    process = run(pipeline(`$LIMIT $BROWSER --headless --no-sandbox --disable-gpu-sandbox
        --no-first-run --use-angle=swiftshader --enable-unsafe-swiftshader
        --ignore-gpu-blocklist --user-data-dir=$(mktempdir()) --window-size=1200,760
        --remote-debugging-port=0 $(view.url)`; stdout=devnull, stderr=devnull); wait=false)
    try
        timedwait(() -> any(!in(SEEN), screens), 90.0; pollint=0.05)
        screen = only(filter(!in(SEEN), screens))
        Makie.colorbuffer(screen)                       # returns once the page is drawn
        (; process, screen, root=Bonito.root_session(screen.session))
    catch
        kill(process)
        rethrow()
    end
end

function close_page(page)
    kill(page.process)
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
                    @test same(picture(open_view()), before)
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
        finally
            policy.cleanup_time, policy.session_open_wait_time = kept
        end
    end
end
