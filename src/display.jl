#=============================================================================
# Display configuration (Bonito/WGLMakie setup)
=============================================================================#

# Track if we've configured Bonito
const _bonito_configured = Ref(false)

"""
    configure_display!(; port=8080)

Configure WGLMakie and Bonito server for display. Call once per Julia session.
Automatically called on first `smlmview()` if not already configured.

The page is served at `http://localhost:port`. When `port` is taken, for example by a second
Julia session, the server takes the next free one and the browser is sent there.
"""
function configure_display!(; port::Int=DEFAULT_PORT)
    if _bonito_configured[]
        @info "Bonito already configured, skipping"
        return nothing
    end

    # Ensure WGLMakie is the active backend
    WGLMakie.activate!()

    # No proxy_url: it would fix the port in every address of the page, also when the server
    # had to take another one, and the browser would open the other session's picture.
    Bonito.configure_server!(listen_port=port, listen_url="127.0.0.1")
    _bonito_configured[] = true
    @info "SMLMView display configured on port $port (the next free one if it is taken)"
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
