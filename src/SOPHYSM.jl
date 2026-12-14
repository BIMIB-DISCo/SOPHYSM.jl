### SOPHYSM-- SOlid tumors PHYlogentic Spatial Modeller
### SOPHYSM.jl
module SOPHYSM

### Packages
using QML
using Observables
using JSON
using JHistint
using Base.Threads
using FileIO
using ImageIO
using Colors
using PNGFiles
using SHA
using FixedPointNumbers

### Included modules
include("Workspace.jl")
include("SOPHYSMLogger.jl")
include("imaging/JNet/JNet.jl")
include("imaging/Threshold/ThresholdSegmentation.jl")
include("imaging/Cellpose/CellposeSegmentation.jl")
include("imaging/CellposeJL/CellposeJLSegmentation.jl")

include("pipeline/PipelineStructs.jl")
include("pipeline/Pipeline.jl")
include("visualization/SimulationViewer.jl")

### Exported functions
export start_GUI, run_segmentation_pure, start_tessellation, start_async_job, check_job_status

# For package app
function (@main)(args)
    start_GUI()
end

const LAST_PIPELINE_RESULT = Ref{Union{Nothing,PipelineResult}}(nothing)
const LAST_PIPELINE_OUTPUT_PATH = Ref{String}("")
const LAST_PIPELINE_METADATA_PATH = Ref{String}("")
const LAST_PIPELINE_LOCK = ReentrantLock()
const LAST_PIPELINE_FAILURE = Ref{Any}(nothing)


### Constants
const workspace_dir = Observable(Workspace.get_workspace_dir())

# --- Job state (UI <-> worker) ---
const JOB_RESULT = Ref{String}("")   # path / "ERROR" / "ERROR_TIMEOUT"
const IS_BUSY = Threads.Atomic{Bool}(false)
const JOB_LOCK = ReentrantLock()

# watchdog
const JOB_START_NS = Threads.Atomic{Int}(0)  # time_ns() at job start, 0 if none
const JOB_TIMEOUT_S = 999999                  # seconds

# track current spawned task (graph/jnet)
const JOB_TASK = Ref{Union{Task,Nothing}}(nothing)

# method tracking
const JOB_METHOD = Ref{String}("")  # "graph" / "jnet" / "cellpose"
const JOB_KIND = Ref{String}("")    # "spawn" / "cellpose_worker"

const DEBUG_LOGS = Ref(false)

const _LAST_JOB_STATE = Ref{String}("") # per log-on-change
const _LAST_POLL_LOG_NS = Ref{Int}(0)   # per rate-limit
const POLL_LOG_EVERY_S = 2.0            # each 2s in DEBUG

# (optional) avoid qmlfunction re-registration errors if you restart GUI in same Julia session
const _QML_FUNCS_REGISTERED = Ref(false)


const SNAPSHOT_RENDER_BUSY = Threads.Atomic{Bool}(false)
const SNAPSHOT_RENDER_RESULT = Ref{String}("")
const SNAPSHOT_RENDER_LOCK = ReentrantLock()

const LAST_SIMULATION_VIEWER_INFO = Ref{Any}(nothing)

function _simulation_viewer_manifest_path(output_path::AbstractString)

    output = normalize_file_path(output_path)

    base = splitext(output)[1]

    # Remove the segmentation suffix.
    if endswith(base, "_seg")
        base = base[1:end-4]
    end

    manifest_dir = joinpath(dirname(base), ".sophysm")

    return joinpath(
        manifest_dir,
        basename(base) * "_last_simulation.json"
    )
end


function _remember_simulation_viewer_info!(
    result,
    output_path::AbstractString,
    input_image_path::AbstractString
)

    # Store only successful J-Space runs.
    hasproperty(result, :jspace_ok) &&
        result.jspace_ok === true || return nothing

    # Retrieve J-Space output directory.
    output_dir = hasproperty(result, :jspace_dir) ?
        something(result.jspace_dir, "") : ""

    isempty(output_dir) && return nothing

    # Normalize segmentation output path.
    segmentation_output = normpath(abspath(String(output_path)))

    # Remove extension and trailing "_seg".
    segmentation_base = splitext(segmentation_output)[1]

    if endswith(segmentation_base, "_seg")
        segmentation_base = segmentation_base[1:end-4]
    end

    # CellposeJLSegmentation metadata file.
    metadata_path = segmentation_base * "_node_metadata.csv"

    # Build result information for this specific image.
    info = Dict{String,Any}(
        "available" => true,
        "output_dir" => normpath(abspath(String(output_dir))),
        "node_metadata_path" => normpath(abspath(metadata_path)),
        "input_image_path" => normpath(abspath(String(input_image_path))),
        "segmentation_output_path" => segmentation_output
    )

    # Update in-memory reference.
    LAST_SIMULATION_VIEWER_INFO[] = info

    # Persist the result in the image-specific manifest.
    manifest = _simulation_viewer_manifest_path(segmentation_output)

    try
        mkpath(dirname(manifest))

        open(manifest, "w") do io
            JSON.print(io, info)
        end

        @info "[SIMULATION VIEWER] Simulation result registered" manifest=manifest

    catch err
        @warn "[SIMULATION VIEWER] Could not persist simulation result" exception=(
            err, catch_backtrace()
        )
    end

    return nothing
end

function _invalidate_simulation_viewer_info!(output_path::AbstractString)

    manifest = _simulation_viewer_manifest_path(output_path)

    if !isempty(manifest) && isfile(manifest)
        rm(manifest; force = true)
        @info "[SIMULATION VIEWER] Previous result invalidated: $manifest"
    end

    # Clear the in-memory reference
    LAST_SIMULATION_VIEWER_INFO[] = nothing

    return nothing
end

function get_last_simulation_result_info_json(output_path::AbstractString)

    # Resolve the manifest associated with the selected image.
    manifest = _simulation_viewer_manifest_path(output_path)

    # No simulation manifest for this image.
    if isempty(manifest) || !isfile(manifest)
        LAST_SIMULATION_VIEWER_INFO[] = nothing
        return JSON.json(Dict("available" => false))
    end

    try
        # Always read the manifest associated with this image.
        # Do not use the global last-result pointer as the source of truth.
        info = JSON.parsefile(manifest)

        output_dir = String(get(info, "output_dir", ""))
        metadata_path = String(get(info, "node_metadata_path", ""))
        input_image = String(get(info, "input_image_path", ""))

        isempty(output_dir) && return JSON.json(
            Dict("available" => false)
        )

        # Check which result types are actually available.
        has_spatial =
            isfile(joinpath(output_dir, "spatial_snapshots.csv")) &&
            isfile(metadata_path)

        has_population =
            isfile(joinpath(output_dir, "subpop_counts.csv"))

        available =
            isdir(output_dir) &&
            (has_spatial || has_population)

        if !available
            LAST_SIMULATION_VIEWER_INFO[] = nothing
            return JSON.json(Dict("available" => false))
        end

        # Update the in-memory cache only after reading the
        # manifest belonging to the requested image.
        LAST_SIMULATION_VIEWER_INFO[] = info

        return JSON.json(Dict(
            "available" => true,
            "output_dir" => output_dir,
            "node_metadata_path" => metadata_path,
            "input_image_path" => input_image,
            "has_spatial" => has_spatial,
            "has_population" => has_population
        ))

    catch err
        LAST_SIMULATION_VIEWER_INFO[] = nothing

        @warn "[SIMULATION VIEWER] Could not read simulation result manifest" exception=(
            err, catch_backtrace()
        )

        return JSON.json(Dict("available" => false))
    end
end

function get_last_pipeline_result_json()
    lock(LAST_PIPELINE_LOCK) do
        res = LAST_PIPELINE_RESULT[]
        res === nothing && return JSON.json(Dict("available" => false))
        return JSON.json(Dict(
            "available" => true,
            "jspace_ok" => res.jspace_ok,
            "segmentation_png" => res.segmentation_png,
            "jspace_error" => res.jspace_error,
            "jspace_dir" => res.jspace_dir,
            "adjacency_path" => res.adjacency_path,
            "node_metadata_path" => LAST_PIPELINE_METADATA_PATH[],
            "n_nodes" => res.n_nodes,
            "n_edges" => res.n_edges,
            "n_components" => res.n_components,
            "seconds" => res.seconds,
        ))
    end
end

get_simulation_viewer_info(output_dir, metadata_path) =
    SimulationViewer.simulation_viewer_info(String(output_dir), String(metadata_path))

render_population_dynamics(output_dir) =
    SimulationViewer.render_population_dynamics(String(output_dir))

function start_spatial_snapshot_render(output_dir, metadata_path, time_value)
    Threads.atomic_xchg!(SNAPSHOT_RENDER_BUSY, true) && return "BUSY"
    lock(SNAPSHOT_RENDER_LOCK) do
        SNAPSHOT_RENDER_RESULT[] = ""
    end
    Threads.@spawn begin
        result = try
            path = SimulationViewer.render_spatial_snapshot(
                String(output_dir), String(metadata_path), Float64(time_value))
            JSON.json(Dict("ok" => true, "path" => path, "time" => Float64(time_value), "error" => ""))
        catch err
            JSON.json(Dict("ok" => false, "path" => "", "time" => Float64(time_value),
                           "error" => sprint(showerror, err, catch_backtrace())))
        end
        lock(SNAPSHOT_RENDER_LOCK) do
            SNAPSHOT_RENDER_RESULT[] = result
        end
        SNAPSHOT_RENDER_BUSY[] = false
    end
    return "STARTED"
end

function check_spatial_snapshot_render_status()
    SNAPSHOT_RENDER_BUSY[] && return ""
    return lock(SNAPSHOT_RENDER_LOCK) do
        result = SNAPSHOT_RENDER_RESULT[]
        SNAPSHOT_RENDER_RESULT[] = ""
        result
    end
end


function _node_metadata_path(output_path::AbstractString)
    base = splitext(abspath(output_path))[1]
    endswith(base, "_seg") && (base = base[1:end-4])
    return base * "_node_metadata.csv"
end


# validate the path for the onnx model for cellpose.jl
function validate_cellpose_jl_model_path(model_path)

    path = strip(String(model_path))

    if isempty(path)
        return JSON.json(Dict(
            "valid" => false,
            "message" => "No Cellpose.jl ONNX model has been selected."
        ))
    end

    path = normalize_file_path(path)

    if !isfile(path)
        return JSON.json(Dict(
            "valid" => false,
            "message" => "The selected ONNX model does not exist:\n$path"
        ))
    end

    if lowercase(splitext(path)[2]) != ".onnx"
        return JSON.json(Dict(
            "valid" => false,
            "message" => "The selected model must be an ONNX (.onnx) file."
        ))
    end

    return JSON.json(Dict(
        "valid" => true,
        "message" => "",
        "path" => path
    ))
end

"""
    perform_warmup()
    Performs JIT warmup by running a dummy segmentation in a background thread.
"""
function perform_warmup()
    s_log_message("@info", "[WARMUP] Starting warmup JIT compilation...")
    Threads.@spawn begin
        try
            run_segmentation_pure("graph", "dummy", "dummy_in", "dummy_out")
        catch
        end
    end
end

"""
    run_segmentation_pure(method_arg, model_arg, img_arg, output_arg) -> String
    Segmentation runner for pure (synchronous) calls.
    Returns:
    - output path if successful
    - "ERROR" if an error occurred
"""
function run_segmentation_pure(method_arg, model_arg, img_arg, output_arg)
    # micro sleep per cedere il timeslice durante warmup
    sleep(0.05)

    try
        m_str = String(method_arg)
        mod_str = normalize_file_path(model_arg)
        i_str = normalize_file_path(img_arg)
        o_str = normalize_file_path(output_arg)

        # Skip if dummy input (WARMUP)
        if i_str == "dummy_in"
            return ""
        end

        if m_str == "jnet"
            s_log_message("@info", "[THREAD-$(Threads.threadid())] JNet Start...")
            model = JNet.load_model(mod_str)
            img = JNet.load_input(i_str; rsize=(512, 512))
            img = reshape(img, size(img)..., 1)
            pred = JNet.prediction(model, img)
            JNet.save_prediction(pred, o_str)

        elseif m_str == "graph"
            tGray = 0.5
            tMarker = 0.3
            minT = 50.0
            maxT = 1000.0

            s_log_message("@info", "[THREAD-$(Threads.threadid())] Graph Algorithm Start...")
            ThresholdSegmentation.start_segmentation_SOPHYSM_graph(
                i_str, o_str, Float64(tGray), Float64(tMarker), Float32(minT), Float32(maxT)
            )

        elseif m_str == "cellpose"
            s_log_message("@info", "[THREAD-$(Threads.threadid())] Cellpose (direct) Start...")
            CellposeSegmentation.start_segmentation_SOPHYSM_cellpose(i_str, o_str)

        elseif m_str == "cellpose_jl"
            s_log_message("@info", "[THREAD-$(Threads.threadid())] Cellpose.jl (Native) Start...")

            do_sim = Bool(get(propmap, "run_jspace_after_segmentation", true))
            res = run_pipeline(config_from_propmap(do_sim ? "both" : "segment", i_str, o_str))

            # Come nel worker: un errore di J-Space non invalida la segmentazione
            if res.jspace_ok === false
                s_log_message("@error", "[J-SPACE] Simulazione fallita: " *
                            first(split(String(res.jspace_error), '\n')))
            elseif res.jspace_ok === true
                s_log_message("@info", "[J-SPACE] Completata: $(res.jspace_dir)")
            end
        else
            error("Unknown segmentation method: $m_str")
        end

        s_log_message("@info", "[THREAD-$(Threads.threadid())] Saving: $o_str")
        sleep(0.1) # flush I/O
        GC.gc()
        return o_str

    catch e
        if img_arg != "dummy_in"
            s_log_message("@error", "[THREAD ERROR] $e")
            showerror(stdout, e, catch_backtrace())
        end
        return "ERROR"
    end
end

"""
    start_async_job(method, model, img, output) -> Int
    Starts an asynchronous segmentation job.
    - method: "graph", "jnet", "cellpose"
    - model: path to model (for jnet)
    - img: input image path
    - output: output path
"""
function start_async_job(method, model, img, output)
    # rifiuto veloce
    if IS_BUSY[]
        s_log_message("@warn", "[UI] Job Refused, system is already busy.")
        _log_state_change("refused_busy")
        return -1
    end

    # atomic race condition check+set
    if Threads.atomic_xchg!(IS_BUSY, true)
        s_log_message("@warn", "[UI] Job Refused (race), system is already busy.")
        _log_state_change("refused_race")
        return -1
    end

    # init job state
    JOB_METHOD[] = String(method)
    JOB_KIND[] = ""
    JOB_TASK[] = nothing
    JOB_START_NS[] = time_ns()

    lock(JOB_LOCK) do
        JOB_RESULT[] = ""
    end

    s_log_message("@info", "[UI] Starting job async. method=$(JOB_METHOD[])")
    _log_state_change("started")

    # Cellpose via worker process
    if JOB_METHOD[] == "cellpose"
        JOB_KIND[] = "cellpose_worker"
        s_log_message("@info", "[UI] Starting Cellpose via Julia worker process.")

        minT = Float32(get(propmap, "min_threshold", 50.0))
        maxT = Float32(get(propmap, "max_threshold", 1000.0))

        diameter = Float64(get(propmap, "cellpose_diameter", 0.0))
        flow_th = Float64(get(propmap, "cellpose_flow_threshold", 0.4))
        cellprob = Float64(get(propmap, "cellpose_cellprob_threshold", 0.0))
        min_size = Int(round(get(propmap, "cellpose_min_size", 15.0)))

        invert = Bool(get(propmap, "cellpose_invert", false))
        augment = Bool(get(propmap, "cellpose_augment", false))

        cache_models = Bool(get(propmap, "cellpose_cache_models", true))
        max_cached = Int(round(get(propmap, "cellpose_max_cached", 2.0)))

        pretrained = strip(String(get(propmap, "cellpose_pretrained", "")))
        if pretrained != ""
            pretrained = normalize_file_path(pretrained)
        end

        rc = CellposeSegmentation.start_cellpose_job(
            String(img), String(output);
            min_threshold=minT,
            max_threshold=maxT,
            diameter=(diameter <= 0 ? nothing : diameter),
            flow_threshold=flow_th,
            cellprob_threshold=cellprob,
            invert=invert,
            augment=augment,
            min_size=min_size,
            pretrained_model=(pretrained == "" ? nothing : pretrained),
            cache_models=cache_models,
            max_cached_models=max_cached
        )

        if rc != 0
            s_log_message("@error", "[UI] Failed to start cellpose worker.")
            lock(JOB_LOCK) do
                JOB_RESULT[] = "ERROR"
            end
            IS_BUSY[] = false
            JOB_START_NS[] = 0
            JOB_METHOD[] = ""
            JOB_KIND[] = ""
            _log_state_change("error_start_cellpose")
            return -1
        end

        _log_state_change("running")  # initial running state
        return 0
    end

    # Graph / JNet via Threads.@spawn
    JOB_KIND[] = "spawn"
    s_log_message("@info", "[UI] Spawning background task for $(JOB_METHOD[]).")
    _log_state_change("running")

    JOB_TASK[] = Threads.@spawn begin
        try
            path = run_segmentation_pure(method, model, img, output)
            lock(JOB_LOCK) do
                JOB_RESULT[] = path
            end
        catch err
            s_log_message("@error", "[SPAWN ERROR] $err")
            lock(JOB_LOCK) do
                JOB_RESULT[] = "ERROR"
            end
        finally
            IS_BUSY[] = false
            JOB_START_NS[] = 0
            JOB_METHOD[] = ""
            JOB_KIND[] = ""
            s_log_message("@info", "[THREAD] Job finished. Result ready.")
        end
    end

    return 0
end

# JSpaceConfig / JSpaceParams fields are read from propmap["js_<NomeCampo>"].
# empty = nothing = use TOML.
function _fill_from_propmap!(obj, prefix::String)
    T = typeof(obj)
    for f in fieldnames(T)
        v = get(propmap, prefix * String(f), nothing)
        (v === nothing || (v isa AbstractString && isempty(v))) && continue
        setfield!(obj, f, convert(fieldtype(T, f), v))
    end
    return obj
end

# mode: "segment" | "simulate" | "both"
function config_from_propmap(mode::String, img::String, output::String, settings_json::String = "")
    base = splitext(output)[1]
    endswith(base, "_seg") && (base = base[1:end-4])
    jroot = pkgdir(J_Space)

    cfg = PipelineConfig(
        run_sophysm      = mode in ("segment", "both"),
        run_jspace       = mode in ("simulate", "both"),
        param_toml_path  = String(get(propmap, "jspace_param_toml",
                                      joinpath(jroot, "Parameters.toml"))),
        config_toml_path = String(get(propmap, "jspace_config_toml",
                                      joinpath(jroot, "Config.toml"))))

    sp = cfg.sophysm
    sp.img_path            = img
    sp.output_path         = output
    sp.adj_matrix_out_path = base * "_jspace_adj.txt"
    onnx = strip(String(get(propmap, "cellpose_jl_onnx_path", "")))
    sp.model_path          = isempty(onnx) ? "" : normalize_file_path(onnx)
    sp.diameter            = Float64(get(propmap, "cellpose_diameter", 0.0))
    sp.min_threshold       = Float32(get(propmap, "min_threshold", 50.0))
    sp.max_threshold       = Float32(get(propmap, "max_threshold", 1000.0))

    _fill_from_propmap!(cfg.jspace_config, "js_")
    _fill_from_propmap!(cfg.jspace_params, "js_")

    _apply_jspace_form_json!(cfg, settings_json)

    jc = cfg.jspace_config
    jc.path_to_save_files === nothing && (jc.path_to_save_files = base * "_jspace_output")
    jc.path_to_save_plot  === nothing && (jc.path_to_save_plot  = base * "_jspace_plot")
    # come nel worker: niente ART (eseguibile esterno) di default
    jc.Single_cell_noise === nothing && (jc.Single_cell_noise = 0)
    jc.Alignment         === nothing && (jc.Alignment = 0)
    mode == "simulate" && (jc.Path_to_Graph = sp.adj_matrix_out_path)
    return cfg
end

function start_pipeline_job(mode, img, output, settings_json = "")
    if IS_BUSY[] || Threads.atomic_xchg!(IS_BUSY, true)
        s_log_message("@warn", "[UI] Job Refused, system is already busy.")
        return -1
    end

    mode_s = String(mode)
    img_s = normalize_file_path(img)
    out_s = normalize_file_path(output)
    settings_s = String(settings_json)

    # Read the GUI form and propmap before spawning: the task gets a stable config.
    local cfg
    try
        cfg = config_from_propmap(mode_s, img_s, out_s, settings_s)
    catch err
        IS_BUSY[] = false
        s_log_message("@error", "[PIPELINE CONFIG ERROR] $err")
        return -1
    end

    JOB_METHOD[] = "pipeline_" * mode_s
    JOB_KIND[] = "spawn"
    JOB_TASK[] = nothing
    JOB_START_NS[] = time_ns()
    lock(JOB_LOCK) do
        JOB_RESULT[] = ""
    end
    lock(LAST_PIPELINE_LOCK) do
        LAST_PIPELINE_RESULT[] = nothing
        LAST_PIPELINE_FAILURE[] = nothing
        LAST_PIPELINE_OUTPUT_PATH[] = out_s
        LAST_PIPELINE_METADATA_PATH[] = _node_metadata_path(out_s)
    end

    if mode_s in ("segment", "both")
        _invalidate_simulation_viewer_info!(out_s)
    end

    JOB_TASK[] = Threads.@spawn begin
        try
            res = run_pipeline(cfg)
            if res.jspace_ok
                _remember_simulation_viewer_info!(res, out_s, img_s)
            end
            lock(LAST_PIPELINE_LOCK) do
                LAST_PIPELINE_RESULT[] = res
            end

            if res.jspace_ok === true && res.jspace_dir !== nothing
                try
                    vis = SimulationViewer.prepare_initial_visualizations(
                        res.jspace_dir, LAST_PIPELINE_METADATA_PATH[])
                    foreach(msg -> s_log_message("@warn", "[VIEWER] " * msg), vis.errors)
                catch viserr
                    s_log_message("@warn", "[VIEWER] Initial rendering failed: " * sprint(showerror, viserr))
                end
            end

            lock(JOB_LOCK) do
                JOB_RESULT[] = res.jspace_ok === false ? "ERROR_JSPACE" : out_s
            end
        catch err

            detail = sprint(showerror, err, catch_backtrace())

            stage = err isa PipelineStageError ? err.stage : "pipeline"

            lock(LAST_PIPELINE_LOCK) do
                LAST_PIPELINE_FAILURE[] = (
                    stage = stage,
                    error = detail
                )
            end

            s_log_message("@error", "[PIPELINE ERROR][$stage] $detail " * sprint(showerror, err, catch_backtrace()))
            lock(JOB_LOCK) do
                JOB_RESULT[] = "ERROR"
            end
        finally
            IS_BUSY[] = false
            JOB_START_NS[] = 0
            JOB_METHOD[] = ""
            JOB_KIND[] = ""
        end
    end
    return 0
end


"""
    check_job_status() -> String
    Checks the status of the current job.
    Behavior:
    - If there's result ready, returns it and consumes it (JOB_RESULT="").
    - If job still running, returns "".
    - If timeout occurs, sets JOB_RESULT="ERROR_TIMEOUT" (only once) but does NOT kill the job.
"""
function check_job_status()
    # 0) if busy, log running status (only if it changes) + debug rate-limited
    if IS_BUSY[]
        _log_state_change("running")

        t0 = JOB_START_NS[]
        if t0 != 0
            elapsed_s = (time_ns() - t0) / 1e9
            _debug_poll_log("method=$(JOB_METHOD[]) kind=$(JOB_KIND[]) elapsed=$(round(elapsed_s, digits=1))s")
        end
    else
        _log_state_change("idle")
    end

    # 1) poll cellpose worker (only if active)
    if IS_BUSY[] && JOB_KIND[] == "cellpose_worker"
        r = CellposeSegmentation.poll_cellpose_job()
        if r != ""
            # r is path or "ERROR"
            lock(JOB_LOCK) do
                JOB_RESULT[] = r
            end
            IS_BUSY[] = false
            JOB_START_NS[] = 0
            JOB_METHOD[] = ""
            JOB_KIND[] = ""
        end
    end

    # 2) watchdog timeout (only once)
    if IS_BUSY[]
        t0 = JOB_START_NS[]
        if t0 != 0
            elapsed_s = (time_ns() - t0) / 1e9
            if elapsed_s > JOB_TIMEOUT_S
                lock(JOB_LOCK) do
                    if JOB_RESULT[] == ""
                        s_log_message("@error", "[UI] Job timeout after $(round(elapsed_s, digits=1))s.")
                        JOB_RESULT[] = "ERROR_TIMEOUT"
                        _log_state_change("timeout")
                    end
                end
            end
        end
    end

    # 3) if there's a result ready, return it and log ONCE (event)
    lock(JOB_LOCK) do
        res = JOB_RESULT[]
        if res != ""
            JOB_RESULT[] = ""

            if res == "ERROR"
                s_log_message("@error", "[UI] Job failed.")
                _log_state_change("error")
            elseif res == "ERROR_TIMEOUT"
                # già loggato sopra, ma teniamo stato coerente
                _log_state_change("timeout")
            else
                s_log_message("@info", "[UI] Job completed: $res")
                _log_state_change("completed")
            end

            return res
        end
        return ""
    end
end


"""
    async_download_single_slide_from_collection(args...) -> Int
    Placeholder async function for downloading a single slide from a collection.
    Currently just logs a message and returns 0.
"""
function async_download_single_slide_from_collection(args...)
    s_log_message("@info", "[INFO] Download mock.")
    return 0
end

"""
    create_project_dir(name) -> String
    Creates a new project directory with the given name inside the workspace.
        - name: String or QStringAllocated (QML)
    Returns the path of the created directory.
"""
function create_project_dir(name)
    name_str = String(name)
    # Assicura che la workspace_dir non contenga file://
    wd = normalize_file_path(workspace_dir[])
    path = joinpath(wd, name_str)
    mkpath(path)
    s_log_message("@info", "Project created: $path")
    return path
end

"""
    scan_project_images(proj_path) -> Vector{String}
    Scans the given project directory for image files and returns their paths.
    - proj_path: String or QStringAllocated (QML)
    Supported image formats: PNG, JPG, JPEG, TIFF, BMP (case-insensitive)
"""
function scan_project_images(proj_path)
    path_str = normalize_file_path(proj_path)
    images = String[]

    # Previene ENOENT se la cartella è inesistente
    if !isdir(path_str)
        return images
    end

    for f in readdir(path_str)
        if endswith(lowercase(f), r"\.(png|jpg|jpeg|tif|tiff|bmp)$")
            push!(images, joinpath(path_str, f))
        end
    end
    return images
end

"""
    get_base_output_path(img_path, suffix) -> String
    Given an image path and a suffix, returns the base output path by removing the original extension and appending the suffix.
    - img_path: String or QStringAllocated (QML)
    - suffix: String or QStringAllocated (QML), e.g. "_seg.png"
"""
function get_base_output_path(img_path, suffix)
    img_str = normalize_file_path(img_path)
    suffix_str = String(suffix)
    base = splitext(img_str)[1]
    return base * suffix_str
end

"""
    normalize_file_path(path) -> String
    Normalizes a file path or file URI, handling paths provided by QML/GUI components across different operating systems.
    - path: String or QStringAllocated (QML)
    Removes the `file://` URI prefix and any query string. On Windows, also converts `/C:/...` paths to `C:/...` and normalizes path separators.
    Returns the normalized file path.
"""
function normalize_file_path(path)
    path = String(path)

    if startswith(path, "file:///")
        path = path[9:end]
    elseif startswith(path, "file://")
        path = path[8:end]
    end

    query_index = findfirst('?', path)
    if query_index !== nothing
        path = path[1:(query_index-1)]
    end

    if Sys.iswindows()
        if startswith(path, "/") && length(path) >= 3 && path[3] == ':'
            path = path[2:end]
        end
        path = replace(path, '\\' => '/')
    else
        # Fix macOS/Linux: ripristina lo slash root assoluto
        if !startswith(path, "/") && !isempty(path)
            path = "/" * path
        end
    end

    return path
end


# version using the normalize_file_path function 

"""
    copy_image_to_project(image_path, project_dir) -> String
    Copies an image file to the given project directory, handling potential name conflicts by appending a counter.
    - image_path: String or QStringAllocated (QML)
    - project_dir: String or QStringAllocated (QML)
    Returns the path of the copied image in the project directory.
"""
function copy_image_to_project(image_path, project_dir)
    img_path = normalize_file_path(image_path)
    proj_dir = normalize_file_path(project_dir)

    mkpath(proj_dir)

    filename = basename(img_path)
    dest_path = joinpath(proj_dir, filename)

    if isfile(dest_path)
        base, ext = splitext(filename)
        counter = 1

        while isfile(dest_path)
            new_name = "$(base)_$(counter)$(ext)"
            dest_path = joinpath(proj_dir, new_name)
            counter += 1
        end
    end

    cp(img_path, dest_path; force=false)

    s_log_message("@info", "Image copied to project: $dest_path")

    return dest_path
end

"""
    resolve_image_for_qml(image_path::AbstractString) -> String
    Ensures the given image path is in PNG format for QML display.
    If the input image is not a PNG, it attempts to convert it to PNG and cache the result.
    Caching is based on a hash of the original path and its modification time, stored in a .sophysm_cache subdirectory.
    If conversion fails, it returns the original path, allowing QML to attempt loading it natively (which may or may not work).
"""
function resolve_image_for_qml(image_path::AbstractString)

    path = normalize_file_path(image_path)

    s_log_message("@debug", "[resolve_image_for_qml] Input: $path")

    if endswith(lowercase(path), ".png")
        s_log_message("@debug", "[resolve_image_for_qml] Already PNG, returning as-is")
        return path
    end

    if !isfile(path)
        s_log_message("@error", "[resolve_image_for_qml] File not found: $path")
        return path     # fallback, QML will handle error display
    end

    cache_dir = joinpath(dirname(path), ".sophysm_cache")
    mkpath(cache_dir)

    path_hash = bytes2hex(sha256(path))[1:16]
    source_mtime = mtime(path)
    mtime_int = floor(Int, source_mtime)
    cache_path = joinpath(cache_dir, "$(path_hash)_$(mtime_int).png")

    s_log_message("@debug", "[resolve_image_for_qml] Cache path: $cache_path")

    if isfile(cache_path) && mtime(cache_path) >= source_mtime
        s_log_message("@debug", "[resolve_image_for_qml] Using cached: $cache_path")
        return cache_path
    end

    try
        s_log_message("@info", "[resolve_image_for_qml] Converting: $path")

        img = load(path)
        s_log_message("@debug", "[resolve_image_for_qml] Loaded, size: $(size(img)), eltype: $(eltype(img))")

        # Conversion to RGBA{N0f8} for QML compatibility
        img_rgba = convert.(RGBA{N0f8}, img)
        s_log_message("@debug", "[resolve_image_for_qml] Converted to RGBA{N0f8}")

        # Saving PNG
        save(cache_path, img_rgba)

        if isfile(cache_path) && filesize(cache_path) > 0
            s_log_message("@info", "[resolve_image_for_qml] ✅ Saved: $cache_path ($(filesize(cache_path)) bytes)")
            return cache_path
        else
            s_log_message("@error", "[resolve_image_for_qml] ❌ Failed to save PNG: $cache_path")
            return path  # Fallback
        end

    catch e
        s_log_message("@error", "[resolve_image_for_qml] ❌ Conversion error: $e")
        showerror(stdout, e, catch_backtrace())
        return path  # Fallback, QML will handle error display
    end
end

"""
    get_image_for_expanded_view(image_path::AbstractString) -> String
    Function called by QML when an image is requested for the expanded view.
    It logs the request, resolves the image for QML (ensuring PNG format), and logs the result before returning it.
"""
function get_image_for_expanded_view(image_path::AbstractString)
    s_log_message("@info", "[EXPAND] Requested for: $image_path")
    result = resolve_image_for_qml(image_path)
    s_log_message("@info", "[EXPAND] Returning: $result")
    return result
end

"""
    check_existing_outputs(img_path::AbstractString) -> Dict{String, String}
    Given an input image path, checks for the existence of expected output files (segmentation, graph vertices, edges, overlay, voronoi).
    Returns a dictionary mapping output types to their paths if they exist.
    Expected output suffixes:
        - "_seg.png" for segmentation
        - "_graph_vertex.png" for graph vertices
        - "_graph_edges.png" for graph edges
        - "_graph_edges_orig.png" for overlay
        - "_voronoi_orig.png" for voronoi diagram
    This allows the UI to quickly determine which outputs are already available for a given input image.
"""
function check_existing_outputs(img_path::AbstractString)
    base = splitext(normalize_file_path(img_path))[1]
    outputs = Dict{String,String}()

    suffixes = Dict(
        "segmented" => "_seg.png",
        "graphVertex" => "_graph_vertex.png",
        "graphEdges" => "_graph_edges.png",
        "overlay" => "_graph_edges_orig.png",
        "voronoi" => "_voronoi_orig.png",
        "jspaceAdj" => "_jspace_adj.txt" # NEW
    )

    for (key, suffix) in suffixes
        candidate = base * suffix
        if isfile(candidate)
            outputs[key] = candidate
            s_log_message("@debug", "Found existing output: $candidate")
        end
    end

    return outputs
end

function has_jspace_adjacency(img_path::AbstractString)
    base = splitext(normalize_file_path(img_path))[1]
    return isfile(base * "_jspace_adj.txt")

    @show img_path
    @show base
    @show base * "_jspace_adj.txt"
    @show isfile(base * "_jspace_adj.txt")
end


"""
    start_GUI()
    Starts the SOPHYSM graphical user interface.
"""
function start_GUI()
    s_open_logger()

    n_threads = Threads.nthreads()
    s_log_message("@info", "Start GUI (Available threads: $n_threads)")

    @info "Julia version: $VERSION"
    @info "CPU threads: $(Sys.CPU_THREADS)"
    @info "Default pool: $(Threads.nthreads(:default))"
    @info "Interactive pool: $(Threads.nthreads(:interactive))"

    Workspace.set_environment()

    qmlfile = joinpath(@__DIR__, "qml", "SOPHYSM.qml")

    # register QML functions once per Julia session (avoids error if GUI reopened)
    if !_QML_FUNCS_REGISTERED[]
        qmlfunction("download_single_slide_from_collection", async_download_single_slide_from_collection)
        qmlfunction("log_message", s_log_message)
        qmlfunction("start_async_job", start_async_job)
        qmlfunction("check_job_status", check_job_status)
        qmlfunction("start_tessellation", start_tessellation)

        qmlfunction("create_project_dir", create_project_dir)
        qmlfunction("scan_project_images", scan_project_images)
        qmlfunction("get_base_output_path", get_base_output_path)
        qmlfunction("copy_image_to_project", copy_image_to_project)
        qmlfunction("resolve_image_for_qml", resolve_image_for_qml)
        qmlfunction("get_image_for_expanded_view", get_image_for_expanded_view)
        qmlfunction("check_existing_outputs", check_existing_outputs)
        qmlfunction("has_jspace_adjacency", has_jspace_adjacency)

        qmlfunction("validate_cellpose_jl_model_path", validate_cellpose_jl_model_path)

        qmlfunction("start_pipeline_job", start_pipeline_job)

        qmlfunction("get_jspace_form_defaults_json", get_jspace_form_defaults_json)
        qmlfunction("get_last_pipeline_result_json", get_last_pipeline_result_json)
        qmlfunction("get_simulation_viewer_info", get_simulation_viewer_info)
        qmlfunction("render_population_dynamics", render_population_dynamics)
        qmlfunction("start_spatial_snapshot_render", start_spatial_snapshot_render)
        qmlfunction("check_spatial_snapshot_render_status", check_spatial_snapshot_render_status)

        qmlfunction("get_last_simulation_result_info_json", get_last_simulation_result_info_json)
        _QML_FUNCS_REGISTERED[] = true
    end

    global propmap = JuliaPropertyMap()
    propmap["workspace_dir"] = workspace_dir
    propmap["selected_image_path"] = ""
    propmap["segmentation_update_text"] = ""
    propmap["model_bson_path"] = ""
    propmap["segmentation_method"] = ""
    propmap["threshold_gray"] = 0.5
    propmap["threshold_marker"] = 0.3
    propmap["min_threshold"] = 50.0
    propmap["max_threshold"] = 1000.0

    # Cellpose params (default values)
    propmap["cellpose_diameter"] = 0.0
    propmap["cellpose_flow_threshold"] = 0.4
    propmap["cellpose_cellprob_threshold"] = 0.0
    propmap["cellpose_min_size"] = 15.0
    propmap["cellpose_invert"] = false
    propmap["cellpose_augment"] = false

    # propmap["cellpose_cache_models"] = true
    # propmap["cellpose_max_cached_models"] = 2.0
    # propmap["cellpose_pretrained_model"] = ""

    # Cellpose Python
    propmap["cellpose_cache_models"] = true
    propmap["cellpose_max_cached"] = 2.0
    propmap["cellpose_pretrained"] = ""

    # Cellpose.jl native
    propmap["cellpose_jl_onnx_path"] = ""

    # J_Space
    propmap["run_jspace_after_segmentation"] = false


    on(workspace_dir) do x
        Workspace.set_workspace_dir(x)
        s_log_message("@info", "WS Changed to $x")
    end

    ENV["QT_QUICK_CONTROLS_STYLE"] = "Basic"
    loadqml(qmlfile, propmap=propmap)

    perform_warmup()

    exec_async()
    s_log_message("@info", "Close GUI")
    s_close_logger()
end

"""
    start_tessellation(img_path::AbstractString, output_path::AbstractString)

Run the GUI graph/tessellation segmentation helper for an image and save the associated outputs.

This helper reads segmentation thresholds from the GUI `propmap`; it is intended for the interactive application after GUI initialization, not as a standalone replacement for `run_pipeline`.
"""
function start_tessellation(img_path::AbstractString, output_path::AbstractString)
    try
        img_path_str = normalize_file_path(img_path)
        output_path_str = normalize_file_path(output_path)


        s_log_message("@info", "Starting tessellation...")

        tGray = get(propmap, "threshold_gray", 0.5)
        tMarker = get(propmap, "threshold_marker", 0.3)
        minT = get(propmap, "min_threshold", 50.0)
        maxT = get(propmap, "max_threshold", 1000.0)

        ThresholdSegmentation.start_segmentation_SOPHYSM_graph(
            img_path_str, output_path_str,
            Float64(tGray), Float64(tMarker), Float32(minT), Float32(maxT)
        )
        s_log_message("@info", "Tessellation completed.")
    catch e
        s_log_message("@error", string("Tessellation error: ", e))
    end
end

"""
    _log_state_change(new_state)
    Logs job state changes (only if different from last).
"""
function _log_state_change(new_state::String)
    if new_state != _LAST_JOB_STATE[]
        s_log_message("@info", "[JOB] state=$new_state method=$(JOB_METHOD[]) kind=$(JOB_KIND[])")
        _LAST_JOB_STATE[] = new_state
    end
end

"""
    _debug_poll_log(msg)
    Logs debug poll messages rate-limited.
"""
function _debug_poll_log(msg::String)
    DEBUG_LOGS[] || return
    now_ns = time_ns()
    last = _LAST_POLL_LOG_NS[]
    if last == 0 || (now_ns - last) / 1e9 >= POLL_LOG_EVERY_S
        s_log_message("@info", "[POLL] $msg")
        _LAST_POLL_LOG_NS[] = now_ns
    end
end

end # module SOPHYSM
