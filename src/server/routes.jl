function _api_error(message::AbstractString; status::Int=400)
    HTTP.Response(status, ["Content-Type" => "application/json"], JSON3.write(Dict("error" => String(message))))
end

_api_response(data; status::Int=200) = HTTP.Response(status, ["Content-Type" => "application/json"], JSON3.write(_json_safe(data)))

function _asset_mime_type(path::AbstractString)
    endswith(path, ".html") && return "text/html; charset=utf-8"
    endswith(path, ".js") && return "application/javascript; charset=utf-8"
    endswith(path, ".css") && return "text/css; charset=utf-8"
    endswith(path, ".json") && return "application/json; charset=utf-8"
    endswith(path, ".svg") && return "image/svg+xml"
    return "text/plain; charset=utf-8"
end

const _WORKBENCH_HASHED_ASSET_DIR = joinpath(_WORKBENCH_ASSET_DIR, "assets") * "/"

function _asset_cache_control(resolved::AbstractString)
    # Bundles under assets/ are content-hashed; index.html names them and must
    # revalidate or a rebuild keeps serving the previous bundle from cache.
    startswith(resolved, _WORKBENCH_HASHED_ASSET_DIR) && return "public, max-age=31536000, immutable"
    return "no-cache"
end

function _static_asset_response(path::AbstractString)
    relative = isempty(path) || path == "/" ? "index.html" : lstrip(path, '/')
    relative = relative == "favicon.ico" ? "favicon.svg" : relative
    # The built app keeps Vite's layout: index.html + favicon.svg at the root
    # and hashed bundles under assets/ — the tree is served as-is.
    candidate = normpath(joinpath(_WORKBENCH_ASSET_DIR, relative))
    startswith(candidate, _WORKBENCH_ASSET_DIR) || return HTTP.Response(403, "Forbidden")
    isfile(candidate) || return HTTP.Response(404, "Not found")
    headers = [
        "Content-Type" => _asset_mime_type(candidate),
        "Cache-Control" => _asset_cache_control(candidate),
        "Content-Security-Policy" => "frame-ancestors 'none'",
    ]
    HTTP.Response(200, headers, read(candidate))
end

const _IP_ADDRESS_RE = r"^(\[[0-9a-f:.]+\]|\d{1,3}(\.\d{1,3}){3})$"

function _is_workbench_authority(authority::AbstractString, configured_host::AbstractString)
    hostname = replace(lowercase(authority), r":\d+$" => "")
    return hostname in ("localhost", lowercase(configured_host)) || occursin(_IP_ADDRESS_RE, hostname)
end

function _is_json_request(req::HTTP.Request)
    media_type = first(split(HTTP.header(req, "Content-Type", ""), ';'))
    return lowercase(strip(media_type)) == "application/json"
end

function _request_refusal(req::HTTP.Request, configured_host::AbstractString)
    authority = HTTP.header(req, "Host", "")
    if !_is_workbench_authority(authority, configured_host)
        return "Open the workbench at localhost, an IP address or the host name it was started with."
    end
    own_origin = "http://" * lowercase(authority)
    if any(origin -> lowercase(origin) != own_origin, HTTP.headers(req, "Origin"))
        return "Requests from other web pages are not accepted."
    end
    if !(req.method in ("GET", "HEAD")) && !_is_json_request(req)
        return "Send the request with Content-Type: application/json."
    end
    return nothing
end

function _session_from_path(parts)
    length(parts) >= 3 || error("Session id missing from request path.")
    session_id = parts[3]
    lock(_WORKBENCH_LOCK) do
        haskey(_WORKBENCH_SESSIONS, session_id) || error("Unknown session '$session_id'.")
        return _WORKBENCH_SESSIONS[session_id]
    end
end

function _api_handler(req::HTTP.Request)
    try
        path = HTTP.URIs.URI(req.target).path
        path == "/api/health" && return _api_response(Dict("ok" => true))
        path == "/api/analyses" && return _api_response(Dict(
            "items" => _workbench_analysis_specs(),
            "optionSchema" => _workbench_analysis_option_schema(),
            "computeCapabilities" => _workbench_compute_capabilities()
        ))
        path == "/api/systems" && return _api_response(Dict("items" => _workbench_system_specs()))
        if req.method == "GET" && path == "/api/runs/active-progress"
            return _api_response(_workbench_active_progress())
        end
        if req.method == "GET" && path == "/api/cache/stats"
            return _api_response(_workbench_cache_stats())
        end
        if req.method == "GET" && path == "/api/sessions"
            return _api_response(Dict("items" => _list_workbench_sessions()))
        end
        if req.method == "POST" && path == "/api/sessions/delete"
            payload = isempty(req.body) ? Dict{String, Any}() : _plain(JSON3.read(String(req.body)))
            _delete_workbench_session(_as_string(get(payload, "filePath", ""), ""))
            return _api_response(Dict("deleted" => true, "items" => _list_workbench_sessions()))
        end
        if req.method == "POST" && path == "/api/runs/abort"
            aborted = _request_workbench_abort()
            return _api_response(Dict("requested" => aborted))
        end

        parts = split(path, '/'; keepempty=false)
        if req.method == "POST" && path == "/api/systems/import"
            payload = isempty(req.body) ? Dict{String, Any}() : _plain(JSON3.read(String(req.body)))
            imported = _register_imported_systems(payload)
            systems = Vector{Any}(get(imported, "systems", Any[]))
            return _api_response(Dict(
                "system" => first(systems),
                "systems" => systems,
                "errors" => get(imported, "errors", Dict{String, Any}[]),
                "importedCount" => _as_int(get(imported, "importedCount", length(systems)), length(systems)),
                "skippedCount" => _as_int(get(imported, "skippedCount", 0), 0),
                "items" => _workbench_system_specs()
            ))
        elseif req.method == "POST" && path == "/api/systems/import-upload"
            payload = isempty(req.body) ? Dict{String, Any}() : _plain(JSON3.read(String(req.body)))
            imported = _register_uploaded_system(payload)
            systems = Vector{Any}(get(imported, "systems", Any[]))
            return _api_response(Dict(
                "system" => first(systems),
                "systems" => systems,
                "errors" => get(imported, "errors", Dict{String, Any}[]),
                "importedCount" => _as_int(get(imported, "importedCount", length(systems)), length(systems)),
                "skippedCount" => _as_int(get(imported, "skippedCount", 0), 0),
                "items" => _workbench_system_specs()
            ))
        elseif req.method == "POST" && path == "/api/cache/clear"
            payload = isempty(req.body) ? Dict{String, Any}() : _plain(JSON3.read(String(req.body)))
            scope = _as_string(get(payload, "scope", "matching"), "matching")
            request_payload = _plain(get(payload, "payload", Dict{String, Any}()))
            cleared = _clear_workbench_cache(request_payload; scope=scope)
            return _api_response(Dict("cleared" => cleared))
        elseif req.method == "POST" && path == "/api/suggestions/skeleton-params"
            payload = isempty(req.body) ? Dict{String, Any}() : _plain(JSON3.read(String(req.body)))
            suggestion = _suggest_skeleton_params_from_payload(payload)
            return _api_response(Dict("suggestion" => suggestion))
        elseif req.method == "POST" && path == "/api/sessions/load"
            payload = isempty(req.body) ? Dict{String, Any}() : _plain(JSON3.read(String(req.body)))
            file_path = _as_string(get(payload, "filePath", ""), "")
            isempty(file_path) && error("Provide a file path to load a persisted session.")
            session = _load_workbench_session(file_path)
            lock(_WORKBENCH_LOCK) do
                _WORKBENCH_SESSIONS[session.id] = session
            end
            display_started_ns = time_ns()
            isnothing(session.log_file) || _append_workbench_log(session.log_file, "[PHASE] Preparing display")
            response_payload = _session_payload(session)
            isnothing(session.log_file) || _append_workbench_log(
                session.log_file,
                "Display payload ready in $(round((time_ns() - display_started_ns) / 1.0e6, digits=2)) ms.",
            )
            isnothing(session.log_file) || _append_workbench_log(session.log_file, "[PHASE] Ready")
            _start_atlas_enrichment!(session)
            return _api_response(Dict("session" => response_payload))
        elseif req.method == "POST" && path == "/api/runs"
            payload = isempty(req.body) ? Dict{String, Any}() : _plain(JSON3.read(String(req.body)))
            local session
            try
                session = _run_workbench_analysis(payload)
            catch err
                # Clean abort: no partial session is stored and the previous session
                # (if any) is left untouched on the client.
                err isa WorkbenchAbortedError && return _api_response(Dict("aborted" => true))
                rethrow()
            end
            lock(_WORKBENCH_LOCK) do
                _WORKBENCH_SESSIONS[session.id] = session
            end
            display_started_ns = time_ns()
            isnothing(session.log_file) || _append_workbench_log(session.log_file, "[PHASE] Preparing display")
            response_payload = _session_payload(session)
            _store_workbench_display_cache!(session, response_payload["plot"]; async=true)
            isnothing(session.log_file) || _append_workbench_log(
                session.log_file,
                "Display payload ready in $(round((time_ns() - display_started_ns) / 1.0e6, digits=2)) ms.",
            )
            isnothing(session.log_file) || _append_workbench_log(session.log_file, "[PHASE] Ready")
            _start_atlas_enrichment!(session)
            return _api_response(Dict("session" => response_payload))
        elseif req.method == "GET" && length(parts) == 5 && parts[1] == "api" &&
               parts[2] == "runs" && parts[4] == "evidence"
            session = _session_from_path(parts)
            return _api_response(Dict(
                "session" => _certificate_evidence_session_payload(session, parts[5]),
            ))
        elseif req.method == "GET" && length(parts) == 4 && parts[1] == "api" &&
               parts[2] == "runs" && parts[4] == "regime-boundary"
            session = _session_from_path(parts)
            query = HTTP.queryparams(HTTP.URIs.URI(req.target))
            return _api_response(Dict("view" => _regime_boundary_route_payload(session, query)))
        elseif req.method == "GET" && length(parts) == 4 && parts[1] == "api" &&
               parts[2] == "runs" && parts[4] == "cloud"
            session = _session_from_path(parts)
            query = HTTP.queryparams(HTTP.URIs.URI(req.target))
            return _api_response(Dict("cloud" => _workbench_cloud_payload(session, query)))
        elseif req.method == "POST" && length(parts) == 4 && parts[1] == "api" &&
               parts[2] == "runs" && parts[4] == "mode-assimilation"
            session = _session_from_path(parts)
            payload = isempty(req.body) ? Dict{String, Any}() :
                _plain(JSON3.read(String(req.body)))
            return _api_response(Dict(
                "view" => _mode_assimilation_route_payload(session, payload),
            ))
        elseif req.method == "GET" && length(parts) == 4 && parts[1] == "api" && parts[2] == "runs" && parts[4] == "cache-status"
            session = _session_from_path(parts)
            rf = session.result_file
            entry = isnothing(rf) ? nothing : _reported_cache_write_status(rf)
            status_str = if !isnothing(entry)
                String(entry.status)
            elseif isnothing(rf)
                "none"
            elseif isfile(rf)
                "complete"
            else
                "failed"
            end
            return _api_response(Dict(
                "status" => status_str,
                "error" => isnothing(entry) && status_str == "failed" ?
                    "Cache artifact is unavailable." :
                    (isnothing(entry) ? nothing : entry.error_message),
                "fileSize" => isnothing(entry) ?
                    (!isnothing(rf) && isfile(rf) ? filesize(rf) : nothing) :
                    entry.file_size,
                "durationMs" => isnothing(entry) || isnothing(entry.completed_at) ?
                    nothing :
                    (entry.completed_at - entry.queued_at) * 1000,
                "resultFile" => rf
            ))
        elseif req.method == "GET" && length(parts) == 4 && parts[1] == "api" &&
               parts[2] == "runs" && parts[4] == "enrichment-status"
            session = _session_from_path(parts)
            return _api_response(Dict("enrichment" => _atlas_enrichment_status(session)))
        elseif req.method == "GET" && length(parts) == 4 && parts[1] == "api" && parts[2] == "runs" && parts[4] == "adaptive-view"
            session = _session_from_path(parts)
            session.analysis_type == "bifurcation_map" || error("adaptive-view is only available for bifurcation_map sessions.")
            haskey(session.data, "adaptive_map") && session.data["adaptive_map"] isa AdaptiveMapResult ||
                error("adaptive-view requires an adaptive session (mapSamplingMode: adaptive).")
            query = HTTP.queryparams(HTTP.URIs.URI(req.target))
            raw_limit = get(query, "boundaryLimit", nothing)
            n_total = length(session.data["adaptive_map"].boundary_segments)
            boundary_limit = if isnothing(raw_limit) || isempty(raw_limit)
                _ADAPTIVE_BOUNDARY_CAP
            else
                parsed = tryparse(Int, String(raw_limit))
                isnothing(parsed) && error("boundaryLimit must be a positive integer.")
                parsed < 1 && error("boundaryLimit must be >= 1.")
                min(max(1, parsed), n_total)
            end
            return _api_response(Dict(
                "plot" => _adaptive_heatmap_plot_payload(session; boundary_limit=boundary_limit)
            ))
        elseif req.method == "GET" && length(parts) == 4 && parts[1] == "api" && parts[2] == "runs" && parts[4] == "export-plot"
            session = _session_from_path(parts)
            query = HTTP.queryparams(HTTP.URIs.URI(req.target))
            format = lowercase(_as_string(get(query, "format", "png"), "png"))
            format in ("png", "svg", "csv") || throw(ArgumentError(
                "Export plot format must be png, svg, or csv."))
            function export_dimension(name::String, default::Int)
                raw = get(query, name, nothing)
                isnothing(raw) && return default
                value = tryparse(Int, String(raw))
                isnothing(value) && throw(ArgumentError("$name must be a whole number."))
                200 <= value <= 8000 || throw(ArgumentError("$name must be in 200:8000."))
                return value
            end
            width = export_dimension("width", 1600)
            height = export_dimension("height", 1000)
            boundary_limit = format == "svg" ? _ADAPTIVE_BOUNDARY_CAP : typemax(Int)
            return _api_response(Dict(
                "plot" => _plot_payload(
                    session;
                    for_export=true,
                    boundary_limit=boundary_limit,
                    export_width=width,
                    export_height=height,
                )
            ))
        elseif req.method == "GET" && length(parts) == 3 && parts[1] == "api" && parts[2] == "runs"
            session = _session_from_path(parts)
            return _api_response(Dict("session" => _session_payload(session)))
        elseif req.method == "POST" && length(parts) == 4 && parts[1] == "api" && parts[2] == "runs" && parts[4] == "save"
            payload = isempty(req.body) ? Dict{String, Any}() : _plain(JSON3.read(String(req.body)))
            name = _as_string(get(payload, "name", ""), "")
            isempty(name) && error("Provide a session name for the save operation.")
            file_path = _workbench_session_path_for_name(name)
            session = _session_from_path(parts)
            session.ui_state = _jsonish_dict(get(payload, "uiState", session.ui_state))
            _save_workbench_session(session, file_path)
            _write_workbench_session_sidecar(session, file_path)
            return _api_response(Dict("session" => _session_payload(session)))
        elseif req.method == "POST" && length(parts) == 4 && parts[1] == "api" && parts[2] == "runs" && parts[4] == "export"
            payload = isempty(req.body) ? Dict{String, Any}() : _plain(JSON3.read(String(req.body)))
            session = _session_from_path(parts)
            return _run_backend_heatmap_export(session, payload)
        elseif req.method == "POST" && length(parts) == 4 && parts[1] == "api" && parts[2] == "runs" && parts[4] == "resolve-branch-metadata"
            session = _session_from_path(parts)
            !isnothing(session.current_snapshot) && _resolve_snapshot_branch_metadata!(session, session.current_snapshot)
            !isnothing(session.preview_snapshot) && _resolve_snapshot_branch_metadata!(session, session.preview_snapshot)
            return _api_response(Dict("session" => _session_payload(session)))
        elseif req.method == "POST" && length(parts) == 4 && parts[1] == "api" && parts[2] == "runs" && parts[4] == "clear-branch-metadata"
            session = _session_from_path(parts)
            _clear_branch_metadata!(session)
            return _api_response(Dict("session" => _session_payload(session)))
        elseif req.method == "POST" && length(parts) == 4 && parts[1] == "api" && parts[2] == "runs" && parts[4] == "preview"
            payload = isempty(req.body) ? Dict{String, Any}() : _plain(JSON3.read(String(req.body)))
            session = _session_from_path(parts)
            preview_started_ns = time_ns()
            local preview
            try
                preview = _create_preview_snapshot(session, payload)
            catch err
                # Clean abort: no preview is stored and the previous session
                # state is left untouched on the client, matching POST /api/runs.
                err isa WorkbenchAbortedError && return _api_response(Dict("aborted" => true))
                rethrow()
            end
            lock(_WORKBENCH_LOCK) do
                session.preview_snapshot = preview
                _record_preview_runtime!(session, (time_ns() - preview_started_ns) / 1.0e6)
            end
            return _api_response(Dict("session" => _session_payload(session; omit_current_snapshot=true)))
        elseif req.method == "POST" && length(parts) == 4 && parts[1] == "api" && parts[2] == "runs" && parts[4] == "restore"
            payload = isempty(req.body) ? Dict{String, Any}() : _plain(JSON3.read(String(req.body)))
            snapshot_id = _as_string(get(payload, "snapshotId", ""), "")
            isempty(snapshot_id) && error("Select a snapshot to restore.")
            session = _session_from_path(parts)
            lock(_WORKBENCH_LOCK) do
                _restore_snapshot!(session, snapshot_id)
            end
            return _api_response(Dict("session" => _session_payload(session)))
        elseif req.method == "POST" && length(parts) == 5 && parts[1] == "api" && parts[2] == "runs" && parts[4] == "preview" && parts[5] == "apply"
            session = _session_from_path(parts)
            isnothing(session.preview_snapshot) && error("No preview is available to apply.")
            !isnothing(session.log_file) && _append_workbench_log(session.log_file, "Applying preview snapshot '$(session.preview_snapshot.label)' to current state.")
            lock(_WORKBENCH_LOCK) do
                _apply_preview_snapshot!(session)
                _persist_applied_preview_result!(session; log=isnothing(session.log_file) ? nothing : _workbench_logger(session.log_file))
            end
            return _api_response(Dict("session" => _session_payload(session)))
        elseif req.method == "POST" && length(parts) == 5 && parts[1] == "api" && parts[2] == "runs" && parts[4] == "preview" && parts[5] == "discard"
            session = _session_from_path(parts)
            !isnothing(session.log_file) && !isnothing(session.preview_snapshot) && _append_workbench_log(session.log_file, "Discarded preview snapshot '$(session.preview_snapshot.label)'.")
            lock(_WORKBENCH_LOCK) do
                _discard_preview_snapshot!(session)
            end
            return _api_response(Dict("session" => _session_payload(session)))
        end

        return HTTP.Response(404, "Not found")
    catch err
        bt = catch_backtrace()
        detailed = sprint(io -> showerror(io, err, bt))
        # Best-effort: when the URL identifies a session, append the error to
        # that session's per-run log so it remains the authoritative
        # progress/failure trail. The logging path must never mask the original error.
        try
            path = HTTP.URIs.URI(req.target).path
            parts = split(path, '/'; keepempty=false)
            if length(parts) >= 3 && parts[1] == "api" && parts[2] == "runs"
                session_id = String(parts[3])
                session = lock(_WORKBENCH_LOCK) do
                    get(_WORKBENCH_SESSIONS, session_id, nothing)
                end
                if !isnothing(session) && !isnothing(session.log_file)
                    _append_workbench_log(session.log_file, "ERROR: $(detailed)")
                end
            end
        catch
        end
        status = err isa WorkbenchBusyError ? 409 : 500
        return _api_error(sprint(showerror, err); status=status)
    end
end

function _workbench_handler(req::HTTP.Request; configured_host::AbstractString="127.0.0.1")
    refusal = _request_refusal(req, configured_host)
    isnothing(refusal) || return _api_error(refusal; status=403)
    path = HTTP.URIs.URI(req.target).path
    if startswith(path, "/api/")
        return _api_handler(req)
    end
    return _static_asset_response(path)
end

function _open_browser(url::String)
    cmd = if Sys.isapple()
        `open $(url)`
    elseif Sys.iswindows()
        `cmd /c start "" $(url)`
    else
        `xdg-open $(url)`
    end
    try
        run(cmd)
    catch
        nothing
    end
end

"""
    launch_workbench(; host="127.0.0.1", port=9384, open_browser=true, async=true)

Launch the local browser workbench for interactive brute-force/continuation runs and
manual branch refinement previews.
"""
function launch_workbench(; host::AbstractString="127.0.0.1",
                          port::Integer=9384,
                          open_browser::Bool=true,
                          async::Bool=true,
                          verbose::Bool=false)
    url = "http://$(host):$(port)"
    open_browser && @async _open_browser(url)
    handler = req -> _workbench_handler(req; configured_host=host)
    if async
        return HTTP.serve!(handler, host, port; verbose=verbose)
    end
    return HTTP.serve(handler, host, port; verbose=verbose)
end
