#=============================================================================
# Display configuration (Bonito/WGLMakie setup)
=============================================================================#

# Track if we've configured Bonito
const _bonito_configured = Ref(false)

"""
    configure_display!(; port=8080)

Configure WGLMakie and Bonito server for display. Call once per Julia session.
Automatically called on first `smlmview()` if not already configured.

Starts the server of the page, at `http://localhost:port`. When `port` is taken, for example by
a second Julia session, the server takes the next free one and the browser is sent there.
"""
function configure_display!(; port::Int=DEFAULT_PORT)
    if _bonito_configured[]
        @info "Bonito already configured, skipping"
        return nothing
    end

    # Ensure WGLMakie is the active backend
    WGLMakie.activate!()

    # The addresses in the page name localhost and the port, so the port must be the one the
    # server got, which is known once it runs: with the port asked for, a second session's
    # browser opens the first session's picture. Without proxy_url Bonito would take an address
    # from the environment (Jupyter, JULIA_WEBIO_BASEURL and others).
    serve_at(port) = Bonito.configure_server!(listen_port=port, listen_url="127.0.0.1",
        proxy_url="http://localhost:$port")
    serve_at(port)
    got = Bonito.get_server().port
    serve_at(got)
    _bonito_configured[] = true
    @info "SMLMView display configured on port $got"
    return nothing
end

"""
Ensure Bonito is configured before display.
"""
function ensure_display_configured!()
    if !_bonito_configured[]
        configure_display!()
    end
end
