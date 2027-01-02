const _EXPORT_PAPER_FILLED_PERIOD_COLORS = [
    "#ffffff",
    "#fff3b0", "#b7e4c7", "#9ad1d4", "#a9def9", "#d0bdf4", "#f7b267",
    "#f79d84", "#f4845f", "#f25c54", "#84a59d", "#90be6d", "#6d597a",
]
const _EXPORT_PAPER_GRAYSCALE_COLORS = ["#111827", "#374151", "#6b7280", "#9ca3af", "#d1d5db"]
const _EXPORT_PAPER_COLOR_COLORS = ["#00224e", "#274c77", "#4f772d", "#90a955", "#dda15e", "#bc6c25"]
const _EXPORT_PAPER_FILLED_LYAPUNOV_STOPS = [0.0, 0.16, 0.32, 0.48, 0.5, 0.52, 0.68, 0.84, 1.0]
const _EXPORT_PAPER_FILLED_LYAPUNOV_COLORS = ["#12355b", "#2f6690", "#6fa3c8", "#d9e7f5", "#ffffff", "#fff3e6", "#f7b267", "#f4845f", "#d1495b"]
const _EXPORT_PAPER_FILLED_OVERFLOW = "#6b7280"
const _WORKBENCH_BACKEND_EXPORT_MAX_WIDTH = 8000
const _WORKBENCH_BACKEND_EXPORT_MAX_HEIGHT = 8000
const _WORKBENCH_BACKEND_EXPORT_MAX_SCALE = 6.0

function _optional_float(value)
    isnothing(value) && return nothing
    value isa AbstractString && isempty(strip(String(value))) && return nothing
    return try
        _as_float(value)
    catch
        nothing
    end
end

function _export_requested_label(raw_labels, key::AbstractString, fallback::AbstractString="")
    raw_labels isa AbstractDict || return fallback
    value = get(raw_labels, key, fallback)
    return _as_string(value, fallback)
end

function _workbench_export_controls(payload::AbstractDict{<:AbstractString, <:Any}, session::WorkbenchSession)
    raw_labels = get(payload, "labels", Dict{String, Any}())
    layout = _plot_layout_payload(session)
    width = clamp(_as_int(get(payload, "width", 1800), 1800), 400, _WORKBENCH_BACKEND_EXPORT_MAX_WIDTH)
    height = clamp(_as_int(get(payload, "height", 1000), 1000), 300, _WORKBENCH_BACKEND_EXPORT_MAX_HEIGHT)
    scale = clamp(_as_float(get(payload, "scale", 2.0), 2.0), 1.0, _WORKBENCH_BACKEND_EXPORT_MAX_SCALE)
    return Dict{String, Any}(
        "format" => lowercase(_as_string(get(payload, "format", "png"), "png")),
        "theme" => lowercase(_as_string(get(payload, "theme", "light"), "light")),
        "stylePreset" => lowercase(_as_string(get(payload, "stylePreset", "screen"), "screen")),
        "heatmapView" => lowercase(_as_string(get(payload, "heatmapView", "period"), "period")),
        "width" => width,
        "height" => height,
        "scale" => scale,
        "pixelWidth" => round(Int, width * scale),
        "pixelHeight" => round(Int, height * scale),
        "title" => _export_requested_label(raw_labels, "title", _as_string(get(layout, "title", session.system_label), session.system_label)),
        "xlabel" => _export_requested_label(raw_labels, "x", _as_string(get(layout, "xTitle", "x"), "x")),
        "ylabel" => _export_requested_label(raw_labels, "y", _as_string(get(layout, "yTitle", "y"), "y")),
        "colorbarLabel" => _export_requested_label(raw_labels, "colorbar", ""),
        "fontFamily" => _as_string(get(payload, "fontFamily", "Inter, sans-serif"), "Inter, sans-serif"),
        "titleFontSize" => _as_int(get(payload, "titleFontSize", 18), 18),
        "axisTitleFontSize" => _as_int(get(payload, "axisTitleFontSize", 16), 16),
        "tickFontSize" => _as_int(get(payload, "tickFontSize", 12), 12),
        "colorbarFontSize" => _as_int(get(payload, "colorbarFontSize", 12), 12),
        "lineWidth" => _as_float(get(payload, "lineWidth", 2.1), 2.1),
        "showLegend" => _as_bool(get(payload, "showLegend", true), true),
        "logX" => _as_bool(get(payload, "logX", false), false),
        "logY" => _as_bool(get(payload, "logY", false), false),
        "lyapunovColorMin" => _optional_float(get(payload, "lyapunovColorMin", nothing)),
        "lyapunovColorMax" => _optional_float(get(payload, "lyapunovColorMax", nothing)),
        "lyapunovMaskXBelow" => _optional_float(get(payload, "lyapunovMaskXBelow", nothing)),
    )
end

function _backend_export_available(session::WorkbenchSession, controls::AbstractDict{<:AbstractString, <:Any})
    _plot_payload(session)["kind"] in ("heatmap", "adaptiveHeatmap") || return false
    get(controls, "format", "png") == "png" || return false
    return session.analysis_type in ("basins", "bifurcation_map", "lyapunov_field", "codim2_curves")
end

function _backend_adaptive_category_colors(rows, controls)
    theme = _as_string(get(controls, "theme", "light"), "light")
    style_preset = _as_string(get(controls, "stylePreset", "screen"), "screen")
    max_period = maximum((_as_int(get(row, "period", 0), 0) for row in rows); init=1)
    period_colors = _export_period_color_vector(max_period, style_preset)
    unknown_color = theme == "dark" ? "#626b76" : "#82888f"
    max_code = maximum((_as_int(get(row, "code", 0), 0) for row in rows); init=0)
    colors = Any[unknown_color for _ in 0:max_code]
    for row in rows
        code = _as_int(get(row, "code", 0), 0)
        category = _as_string(get(row, "statusCategory", "unknown"), "unknown")
        period = _as_int(get(row, "period", 0), 0)
        color = if category == "periodic" && period > 0
            period_colors isa AbstractVector ?
                period_colors[min(period + 1, length(period_colors))] :
                get(period_colors, period / max(max_period, 1))
        elseif category == "aperiodic"
            theme == "dark" ? "#e8a33c" : "#8f5a00"
        elseif category in ("diverged", "integration_failed", "invalid_state")
            theme == "dark" ? "#e05c5c" : "#c22f2f"
        elseif category == "insufficient_crossings"
            theme == "dark" ? "#6b7280" : "#9ca3af"
        else
            unknown_color
        end
        colors[code + 1] = color
    end
    return colors
end

function _backend_adaptive_heatmap_plot(result::AdaptiveMapResult,
                                        controls::AbstractDict{<:AbstractString, <:Any})
    raster = _adaptive_raster_payload(
        result;
        max_width=_as_int(get(controls, "pixelWidth", 1800), 1800),
        max_height=_as_int(get(controls, "pixelHeight", 1000), 1000),
    )
    isnothing(raster) && error("Adaptive result has no leaf cells to export.")
    rows = raster["z"]
    z = reduce(vcat, (permutedims(Int.(row)) for row in rows))
    categories = raster["categoryTable"]
    codes = Int[_as_int(row["code"], 0) for row in categories]
    labels = String[_as_string(row["label"], "") for row in categories]
    colors = _backend_adaptive_category_colors(categories, controls)
    requested_colorbar = strip(_as_string(get(controls, "colorbarLabel", ""), ""))
    p = heatmap(
        raster["x"],
        raster["y"],
        z;
        color=cgrad(colors, categorical=true),
        clims=(-0.5, max(maximum(codes; init=0), 1) + 0.5),
        colorbar=true,
        colorbar_ticks=(codes, labels),
        colorbar_title=isempty(requested_colorbar) ? "Classification" : requested_colorbar,
        _base_export_plot_kwargs(controls)...,
    )

    segments = result.boundary_segments
    if !isempty(segments)
        xs = Vector{Float64}(undef, length(segments) * 3)
        ys = similar(xs)
        for (idx, segment) in enumerate(segments)
            offset = (idx - 1) * 3 + 1
            xs[offset] = segment.a0
            xs[offset + 1] = segment.a1
            xs[offset + 2] = NaN
            ys[offset] = segment.b0
            ys[offset + 1] = segment.b1
            ys[offset + 2] = NaN
        end
        theme = _export_theme_colors(
            _as_string(get(controls, "stylePreset", "screen"), "screen"),
            _as_string(get(controls, "theme", "light"), "light"),
        )
        plot!(
            p, xs, ys;
            color=theme.foreground,
            linewidth=max(0.5, _as_float(get(controls, "lineWidth", 2.1), 2.1)),
            label="",
        )
    end
    return p
end

function _export_period_color_vector(max_period::Int, style_preset::AbstractString)
    if style_preset == "paper_filled"
        return [
            period == 0 ? first(_EXPORT_PAPER_FILLED_PERIOD_COLORS) :
            (period < length(_EXPORT_PAPER_FILLED_PERIOD_COLORS) ? _EXPORT_PAPER_FILLED_PERIOD_COLORS[period + 1] : _EXPORT_PAPER_FILLED_OVERFLOW)
            for period in 0:max_period
        ]
    elseif style_preset == "paper_grayscale"
        return [_EXPORT_PAPER_GRAYSCALE_COLORS[mod1(period + 1, length(_EXPORT_PAPER_GRAYSCALE_COLORS))] for period in 0:max_period]
    elseif style_preset == "paper_color"
        return [_EXPORT_PAPER_COLOR_COLORS[mod1(period + 1, length(_EXPORT_PAPER_COLOR_COLORS))] for period in 0:max_period]
    end
    return cgrad(:tab10, max(max_period + 1, 2), categorical=true)
end

function _export_period_ticks(max_period::Int;
                              zero_label::AbstractString="Unresolved / high-period")
    periods = collect(0:max_period)
    labels = [period == 0 ? String(zero_label) : "Period $(period)" for period in periods]
    return (periods, labels)
end

function _mask_lyapunov_columns(exponents::AbstractMatrix{<:Real},
                                x_values::AbstractVector{<:Real},
                                threshold::Union{Nothing, Float64})
    isnothing(threshold) && return Matrix{Float64}(exponents)
    masked = Matrix{Float64}(exponents)
    for (idx, x) in enumerate(x_values)
        x < threshold || continue
        masked[:, idx] .= NaN
    end
    return masked
end

function _finite_matrix_absmax(matrix::AbstractMatrix{<:Real}, floor::Float64=1e-6)
    result = floor
    for value in matrix
        value_f = Float64(value)
        isfinite(value_f) || continue
        result = max(result, abs(value_f))
    end
    return result
end

function _export_theme_colors(style_preset::AbstractString, theme::AbstractString)
    if style_preset in ("paper_color", "paper_grayscale", "paper_filled")
        return (paper="#ffffff", plot="#ffffff", foreground="#111827")
    elseif theme == "dark"
        return (paper="#020617", plot="#020617", foreground="#e2e8f0")
    end
    return (paper="#ffffff", plot="#ffffff", foreground="#0f172a")
end

function _base_export_plot_kwargs(controls::AbstractDict{<:AbstractString, <:Any}; show_legend::Bool=false)
    theme = _export_theme_colors(_as_string(get(controls, "stylePreset", "screen"), "screen"), _as_string(get(controls, "theme", "light"), "light"))
    return (
        size=(Int(get(controls, "pixelWidth", 1800)), Int(get(controls, "pixelHeight", 1000))),
        dpi=100,
        xlabel=_as_string(get(controls, "xlabel", "x"), "x"),
        ylabel=_as_string(get(controls, "ylabel", "y"), "y"),
        title=_as_string(get(controls, "title", ""), ""),
        legend=show_legend ? :topright : false,
        framestyle=:box,
        grid=false,
        background_color=theme.paper,
        background_color_inside=theme.plot,
        foreground_color_subplot=theme.foreground,
        foreground_color_text=theme.foreground,
        fontfamily=_as_string(get(controls, "fontFamily", "Inter, sans-serif"), "Inter, sans-serif"),
        titlefontsize=_as_int(get(controls, "titleFontSize", 18), 18),
        guidefontsize=_as_int(get(controls, "axisTitleFontSize", 16), 16),
        tickfontsize=_as_int(get(controls, "tickFontSize", 12), 12),
        xscale=_as_bool(get(controls, "logX", false), false) ? :log10 : :identity,
        yscale=_as_bool(get(controls, "logY", false), false) ? :log10 : :identity,
    )
end

function _backend_heatmap_period_plot(result::Union{BifurcationMapResult, BasinsResult},
                                      controls::AbstractDict{<:AbstractString, <:Any})
    x_values = result isa BifurcationMapResult ? result.a_grid : result.x_grid
    y_values = result isa BifurcationMapResult ? result.b_grid : result.y_grid
    max_period = result.max_period
    style_preset = _as_string(get(controls, "stylePreset", "screen"), "screen")
    period_grid = result.periodicity'
    period_colors = _export_period_color_vector(max_period, style_preset)
    color = period_colors isa AbstractVector ? cgrad(period_colors, categorical=true) : period_colors
    ticks = _export_period_ticks(max_period)
    plot_kwargs = _base_export_plot_kwargs(controls)
    requested_colorbar = strip(_as_string(get(controls, "colorbarLabel", ""), ""))
    p = heatmap(x_values, y_values, period_grid;
        color=color,
        colorbar=true,
        clims=(-0.5, max_period + 0.5),
        colorbar_ticks=ticks,
        colorbar_title=isempty(requested_colorbar) ? "Classification" : requested_colorbar,
        plot_kwargs...)
    if style_preset == "paper_filled" && max_period >= 1
        contour!(p, x_values, y_values, period_grid;
            levels=collect(0.5:1.0:max(0.5, max_period - 0.5)),
            linewidth=1.15,
            color=:black,
            label="")
    end
    return p
end

function _backend_heatmap_lyapunov_plot(result::BifurcationMapResult,
                                        controls::AbstractDict{<:AbstractString, <:Any})
    isnothing(result.lyapunov) && error("This heatmap does not have a co-computed Lyapunov field to export.")
    return _backend_heatmap_lyapunov_plot(result.lyapunov, controls; x_values=result.a_grid, y_values=result.b_grid)
end

function _backend_heatmap_lyapunov_plot(field::LyapunovFieldResult,
                                        controls::AbstractDict{<:AbstractString, <:Any};
                                        x_values::AbstractVector=field.a_grid,
                                        y_values::AbstractVector=field.b_grid)
    style_preset = _as_string(get(controls, "stylePreset", "screen"), "screen")
    requested_view = _as_string(get(controls, "heatmapView", "lyapunov"), "lyapunov")
    heatmap_view = requested_view == "lyapunov_zero_contour" ? "lyapunov_zero_contour" : "lyapunov"
    exponents = _mask_lyapunov_columns(field.exponents', x_values, get(controls, "lyapunovMaskXBelow", nothing))
    max_abs = max(_finite_matrix_absmax(exponents, 1e-6), field.neutral_tolerance)
    min_clamp = get(controls, "lyapunovColorMin", nothing)
    max_clamp = get(controls, "lyapunovColorMax", nothing)
    color_min = isnothing(min_clamp) ? -max_abs : Float64(min_clamp)
    color_max = isnothing(max_clamp) ? max_abs : Float64(max_clamp)
    color_min < color_max || ((color_min, color_max) = (-max_abs, max_abs))
    color = if style_preset == "paper_filled"
        cgrad(_EXPORT_PAPER_FILLED_LYAPUNOV_COLORS, _EXPORT_PAPER_FILLED_LYAPUNOV_STOPS)
    elseif style_preset == "paper_grayscale"
        cgrad(_EXPORT_PAPER_GRAYSCALE_COLORS)
    elseif style_preset == "paper_color"
        cgrad(:cividis)
    else
        cgrad(:balance)
    end
    plot_kwargs = _base_export_plot_kwargs(controls)
    p = heatmap(x_values, y_values, exponents;
        color=color,
        colorbar=true,
        clims=(color_min, color_max),
        colorbar_title=_as_string(get(controls, "colorbarLabel", "Largest Lyapunov exponent"), "Largest Lyapunov exponent"),
        plot_kwargs...)
    if heatmap_view == "lyapunov_zero_contour" || style_preset == "paper_filled"
        contour!(p, x_values, y_values, exponents;
            levels=[0.0],
            linewidth=max(2.0, _as_float(get(controls, "lineWidth", 2.1), 2.1)),
            color=:black,
            label="")
    end
    return p
end

function _backend_codim2_overlay!(p, curves::AbstractVector{Codim2CurveResult}, line_width::Float64)
    palette = [:black, :darkcyan, :darkorange3, :purple4]
    dashes = [:solid, :dash, :dot, :dashdot]
    for (idx, curve) in enumerate(curves)
        label = _codim2_curve_label(curve)
        for run in _codim2_valid_runs(curve)
            plot!(p,
                curve.primary_values[run],
                curve.secondary_values[run];
                color=palette[mod1(idx, length(palette))],
                linestyle=dashes[mod1(idx, length(dashes))],
                linewidth=max(1.5, line_width + 0.4),
                label=label)
            label = ""
        end
    end
    return p
end

function _build_backend_heatmap_export_plot(session::WorkbenchSession,
                                            controls::AbstractDict{<:AbstractString, <:Any};
                                            log::Union{Nothing, Function}=nothing)
    log = isnothing(log) ? (_ -> nothing) : log
    style_preset = _as_string(get(controls, "stylePreset", "screen"), "screen")
    if session.analysis_type == "basins"
        log("[PHASE] Building basins heatmap")
        return _backend_heatmap_period_plot(session.data["basins"], controls)
    elseif session.analysis_type == "lyapunov_field"
        log("[PHASE] Building Lyapunov-field heatmap")
        return _backend_heatmap_lyapunov_plot(session.data["lyapunov_field"], controls)
    elseif session.analysis_type == "bifurcation_map"
        if haskey(session.data, "adaptive_map") &&
           session.data["adaptive_map"] isa AdaptiveMapResult
            log("[PHASE] Building full-data adaptive classification map")
            return _backend_adaptive_heatmap_plot(session.data["adaptive_map"], controls)
        end
        result = session.data["bifurcation_map"]
        if get(controls, "heatmapView", "period") != "period" && !isnothing(result.lyapunov)
            log("[PHASE] Building Lyapunov heatmap")
            return _backend_heatmap_lyapunov_plot(result, controls)
        end
        log("[PHASE] Building periodicity heatmap")
        return _backend_heatmap_period_plot(result, controls)
    elseif session.analysis_type == "codim2_curves"
        result = session.data["bifurcation_map"]
        if get(controls, "heatmapView", "period") != "period" && !isnothing(result.lyapunov)
            log("[PHASE] Building Lyapunov heatmap with codim-2 overlays")
            p = _backend_heatmap_lyapunov_plot(result, controls)
        else
            log("[PHASE] Building periodicity heatmap with codim-2 overlays")
            p = _backend_heatmap_period_plot(result, controls)
        end
        plot!(p; legend=get(controls, "showLegend", true) ? :topright : false)
        _backend_codim2_overlay!(p, get(session.data, "codim2_curves", Codim2CurveResult[]), _as_float(get(controls, "lineWidth", 2.1), 2.1))
        return p
    end
    error("Backend PNG export is currently available only for heatmap analyses.")
end

function _backend_export_file_stem(session::WorkbenchSession, controls::AbstractDict{<:AbstractString, <:Any})
    normalized_label = Unicode.normalize(session.system_label; stripmark=true)
    safe_label = lowercase(normalized_label)
    safe_label = replace(safe_label, r"[^a-z0-9]+" => "_")
    safe_label = strip(safe_label, '_')
    isempty(safe_label) && (safe_label = "workbench")
    suffix = get(controls, "heatmapView", "period") == "period" ? "period" : String(get(controls, "heatmapView", "period"))
    return "$(safe_label)_$(session.analysis_type)_$(suffix)"
end

# GR would otherwise fork a window process, and the next matrix factorization can then hang (OpenBLAS 0.3.30
# in Julia 1.13). GR is closed afterwards so that plots in the same Julia session open their window again.
function _backend_export_png_bytes(p)
    return withenv("GKSwstype" => "100") do
        try
            _png_bytes(p)
        finally
            closeall()
        end
    end
end

function _png_bytes(p)
    io = IOBuffer()
    try
        png(p, io)
        return take!(io)
    catch err
        if err isa MethodError
            return mktempdir() do temp_dir
                file_path = joinpath(temp_dir, "export.png")
                savefig(p, file_path)
                read(file_path)
            end
        end
        rethrow()
    end
end

function _run_backend_heatmap_export(session::WorkbenchSession,
                                     payload::AbstractDict{<:AbstractString, <:Any};
                                     on_active::Union{Nothing, Function}=nothing)
    controls = _workbench_export_controls(payload, session)
    _backend_export_available(session, controls) || error("Backend PNG export is currently available only for heatmap-style basins, 2D maps, and codim-2 map overlays.")
    get(controls, "format", "png") == "png" || error("Backend export currently supports PNG only.")

    log_file = isnothing(session.log_file) || isempty(session.log_file) ? _workbench_log_path(session.id, "export", session.system_key) : session.log_file
    log = _workbench_logger(log_file)
    _begin_workbench_active_log(log_file) || throw(WorkbenchBusyError("Another workbench task is already running. Wait for it to finish before starting a backend export."))
    started_ns = time_ns()
    try
        !isnothing(on_active) && on_active()
        log("[PHASE] Starting backend export")
        log("Starting backend PNG export for session='$(session.id)' analysis='$(session.analysis_type)' style='$(get(controls, "stylePreset", "screen"))'.")
        log("Using stored workbench session data; no analysis is rerun.")
        _check_workbench_abort()
        p = _build_backend_heatmap_export_plot(session, controls; log=log)
        _check_workbench_abort()
        log("[PHASE] Writing PNG")
        bytes = _backend_export_png_bytes(p)
        _check_workbench_abort()
        runtime_ms = round((time_ns() - started_ns) / 1.0e6, digits=2)
        log("[PHASE] Finalising")
        log("Backend export complete in $(runtime_ms) ms")
        filename = _backend_export_file_stem(session, controls) * ".png"
        return HTTP.Response(200, [
            "Content-Type" => "image/png",
            "Content-Disposition" => "attachment; filename=\"$(filename)\"",
        ], bytes)
    catch err
        if err isa WorkbenchAbortedError
            log("[PHASE] Aborted")
            log("Backend export aborted by user after $(round((time_ns() - started_ns) / 1.0e6, digits=2)) ms")
            return _api_response(Dict("aborted" => true))
        end
        bt = catch_backtrace()
        log("ERROR: $(sprint(io -> showerror(io, err, bt)))")
        throw(ErrorException("$(sprint(showerror, err)) See log: $(log_file)"))
    finally
        _clear_workbench_active_log(log_file)
        _reset_workbench_abort()
    end
end
