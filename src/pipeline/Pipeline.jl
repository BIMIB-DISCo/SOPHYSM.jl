### Pipeline.jl

import J_Space
using TOML

export PipelineResult, run_pipeline, read_adjacency

# ===========================================================================
# 1) Field-to-struct mapping -> TOML section
# ===========================================================================

const _CONFIG_SECTIONS = Dict(
    "Config" => (:seed, :generate_reference, :path_reference, :path_to_save_files,
                 :path_to_save_plot, :Path_to_Graph,
                 :Tree_Driver_Configure, :edgelist_treedriver, :driver_birth_rates, 
                 :Initial_tumor_nodes),
    "OutputGT" => (:Tree_Newick, :Final_configuration, :Driver_list, :Driver_Tree),
    "FileOutputExperiments" => (:Single_cell_fasta, :Single_cell_noise, :VAF_GT,
                                :Bulk_noise, :Alignment),
    "FileOutputPlot" => (:Time_of_sampling, :Graph_configuration),
)

const _PARAM_SECTIONS = Dict(
    "Graph" => (:N_starting_cells,),                    
    "Dynamic" => (:Model, :Max_time, :rate_birth, :rate_birth_tumor, :rate_death, :rate_migration,
                  :drive_mut_rate, :average_driver_mut_rate, :std_driver_mut_rate,
                  :t_bottleneck, :ratio_bottleneck, :subpopulation_dt),
    "Sampling" => (:Random_sampling, :num_cell, :pos_center, :radius_sampling),
    "MolecularEvolution" => (:length_genome, :prob_base, :type_isa, :neut_mut_rate,
                             :approx_snv_indel, :sub_model, :indel_size,
                             :lavalette_par, :indel_rate, :params, :mut_rate_avg,
                             :used_sign, :vector_change_points, :vector_activities,
                             :ratio_background_signature),
    "BulkExperiment" => (:coverage, :FP, :FN),
    "ART" => (:command, :profile, :len_read, :tot_num_reads, :outfile_prefix,
              :paired_end, :mean_fragsize, :std_fragsize, :mate_pair),
)

# Guard: if a field is added to JSpaceConfig/JSpaceParams without updating
# the mapping, the error is raised here rather than silently ignoring an override.
function _check_section_maps()
    for (T, map) in ((JSpaceConfig, _CONFIG_SECTIONS), (JSpaceParams, _PARAM_SECTIONS))
        fields = Set(fieldnames(T))
        mapped = Set(Iterators.flatten(values(map)))
        fields == mapped ||
            error("Fields of $T do not match the section mapping: " *
                  "$(collect(symdiff(fields, mapped)))")
    end
    return nothing
end

# ===========================================================================
# 2) Utility TOML
# ===========================================================================


function _jspace_form_toml_paths()
    jroot = pkgdir(J_Space)

    default_ppath = joinpath(jroot, "Parameters.toml")
    default_cpath = joinpath(jroot, "Config.toml")

    # propmap è una variabile globale del modulo SOPHYSM,
    # inizializzata in SOPHYSM.jl.
    pm = isdefined(@__MODULE__, :propmap) ?
         getfield(@__MODULE__, :propmap) :
         nothing

    # Recupera un percorso personalizzato, se presente.
    # Se la chiave manca o contiene una stringa vuota,
    # utilizza il percorso predefinito.
    function configured_path(pm, key, fallback)
        pm === nothing && return fallback

        value = get(pm, key, fallback)
        value === nothing && return fallback

        path = strip(String(value))
        return isempty(path) ? fallback : path
    end

    ppath = configured_path(pm, "jspace_param_toml", default_ppath)
    cpath = configured_path(pm, "jspace_config_toml", default_cpath)

    return abspath(ppath), abspath(cpath)
end


function _first_toml_table(toml::AbstractDict, section::String)
    value = get(toml, section, Dict{String,Any}())

    if value isa AbstractVector
        isempty(value) && return Dict{String,Any}()

        first(value) isa AbstractDict ||
            throw(ArgumentError("TOML section '$section' is not a table"))

        return first(value)
    end

    return value isa AbstractDict ? value : Dict{String,Any}()
end


function get_jspace_form_defaults_json()
    ppath, cpath = _jspace_form_toml_paths()

    isfile(ppath) ||
        error("J-Space Parameters.toml not found: $ppath")

    isfile(cpath) ||
        error("J-Space Config.toml not found: $cpath")

    p = TOML.parsefile(ppath)
    c = TOML.parsefile(cpath)

    parameter_sections = (
        "Graph",
        "Dynamic",
        "Sampling",
        "MolecularEvolution",
        "BulkExperiment",
        "ART",
    )

    config_sections = (
        "Config",
        "OutputGT",
        "FileOutputExperiments",
        "FileOutputPlot",
    )

    defaults = Dict{String,Any}(
        "Parameters" => Dict(
            section => _first_toml_table(p, section)
            for section in parameter_sections
        ),
        "Config" => Dict(
            section => _first_toml_table(c, section)
            for section in config_sections
        ),
    )

    return JSON.json(defaults)
end

# J-Space TOML files use arrays of tables ([[Section]]): dict[section] = [Dict(...)]
function _set!(dict::AbstractDict, section::AbstractString, key::AbstractString, value)
    tbl = get!(dict, section) do
        Any[Dict{String,Any}()]
    end
    tbl[1][key] = value
    return dict
end

function _apply_struct!(dict::AbstractDict, sections, opts)
    for (section, fields) in sections, f in fields
        v = getfield(opts, f)
        v === nothing && continue
        _set!(dict, section, String(f), v)
    end
    return dict
end

# Write the TOML file and read it back: if TOML.print does not reproduce the dictionary,
# execution stops
function _write_toml(path::AbstractString, dict::AbstractDict)
    open(path, "w") do io
        TOML.print(io, dict)
    end
    TOML.parsefile(path) == dict ||
        error("Round-trip TOML differs from the original dictionary: $path")
    return path
end

# Relative TOML paths -> absolute paths, BEFORE changing directory to the J-Space folder.
# Output paths must end with a separator (J-Space concatenates file names to them).
function _normalize_paths!(Conf::AbstractDict)
    c = Conf["Config"][1]
    for key in ("path_to_save_files", "path_to_save_plot")
        haskey(c, key) || continue
        d = abspath(String(c[key]))
        mkpath(d)
        c[key] = joinpath(d, "")
    end
    for key in ("path_reference", "edgelist_treedriver", "driver_birth_rates", "Path_to_Graph")
        v = get(c, key, "")
        (v isa AbstractString && !isempty(v)) && (c[key] = abspath(String(v)))
    end
    return Conf
end

# ===========================================================================
# 3) Adjacency matrix
# ===========================================================================

"""
    read_adjacency(path; weighted=false) -> Matrix{Int}

Read a text adjacency matrix (rows of space-separated integers) and normalize it:
symmetric, zero diagonal, binary values (0/1).

- `weighted=false` (binary matrix, e.g. `_jspace_adj.txt`): an edge is defined as value > 0.
- `weighted=true` (SOPHYSM weight matrix, `<prefix>.txt`): -1 = no edge; an edge
  may have a weight of 0 (two regions with the same area), so an edge is defined as value >= 0.
"""
function read_adjacency(path::AbstractString; weighted::Bool=false)::Matrix{Int}
    rows = Vector{Vector{Int}}()
    for line in eachline(path)
        s = strip(line)
        isempty(s) && continue
        push!(rows, parse.(Int, split(s)))
    end
    n = length(rows)
    all(r -> length(r) == n, rows) ||
        throw(ArgumentError("non-square matrix in $path"))
    A = zeros(Int, n, n)
    for i in 1:n, j in 1:n
        v = rows[i][j]
        A[i, j] = (weighted ? v >= 0 : v > 0) ? 1 : 0
    end
    A = max.(A, A')
    for i in 1:n
        A[i, i] = 0
    end
    return A
end

function _write_adjacency(path::AbstractString, A::AbstractMatrix{<:Integer})
    open(path, "w") do io
        for i in 1:size(A, 1)
            println(io, join(@view(A[i, :]), " "))
        end
    end
    return path
end

function _count_components(A::AbstractMatrix{Int})
    n = size(A, 1)
    seen = falses(n)
    ncomp = 0
    stack = Int[]
    for s in 1:n
        seen[s] && continue
        ncomp += 1
        seen[s] = true
        push!(stack, s)
        while !isempty(stack)
            u = pop!(stack)
            for v in 1:n
                if A[u, v] != 0 && !seen[v]
                    seen[v] = true
                    push!(stack, v)
                end
            end
        end
    end
    return ncomp
end

# ===========================================================================
# 4) Result
# ===========================================================================

"""
    PipelineResult

Segmentation-related fields are `nothing` if `run_sophysm = false`; J-Space-related
fields are `nothing` if `run_jspace = false`. A J-Space error does not invalidate
the segmentation: `jspace_ok = false` and `jspace_error` contains the details.
"""

"""
    PipelineResult

Summary returned by `run_pipeline`.

- `segmentation_png`: segmentation image path, or `nothing` if segmentation was skipped (`run_sophysm = false`).
- `adjacency_path`: generated binary adjacency-matrix path, or `nothing` if segmentation was skipped.
- `adjacency`: normalized adjacency matrix, or `nothing` if segmentation was skipped.
- `n_nodes`, `n_edges`, `n_components`: graph size and connectivity summary.
- `jspace_ok`: `true` on success, `false` when the J-Space stage fails, or `nothing` when J-Space was skipped (`run_jspace = false`).
- `jspace_error`: error details when the J-Space stage fails.
- `jspace_dir`: J-Space output directory when available.
- `seconds`: total elapsed pipeline time.

Input-validation and segmentation failures throw exceptions. A failure confined to the J-Space stage is captured in `jspace_ok` and `jspace_error`.
"""
struct PipelineResult
    segmentation_png::Union{String,Nothing}
    adjacency_path::Union{String,Nothing}
    adjacency::Union{Matrix{Int},Nothing}
    n_nodes::Union{Int,Nothing}
    n_edges::Union{Int,Nothing}
    n_components::Union{Int,Nothing}
    jspace_ok::Union{Bool,Nothing}
    jspace_error::Union{String,Nothing}
    jspace_dir::Union{String,Nothing}
    seconds::Float64
end

#
# Conversion helpers for dialog
#

function _convert_form_value(value, field_type::Type)
    T = Base.nonmissingtype(field_type)
    value === nothing && return nothing

    if T === String
        return String(value)
    elseif T === Bool
        return Bool(value)
    elseif T <: Integer
        return Int(round(value))
    elseif T <: AbstractFloat
        return Float64(value)
    elseif T <: AbstractVector
        E = eltype(T)
        return E.(value)
    else
        return convert(T, value)
    end
end

function _apply_form_section!(target, section_values, fields)
    section_values isa AbstractDict || return target
    for field in fields
        key = String(field)
        haskey(section_values, key) || continue
        value = section_values[key]
        value === nothing && continue
        T = fieldtype(typeof(target), field)
        setfield!(target, field, _convert_form_value(value, T))
    end
    return target
end

function _apply_jspace_form_json!(cfg::PipelineConfig, settings_json::AbstractString)
    isempty(strip(settings_json)) && return cfg
    settings = JSON.parse(settings_json)
    pvalues = get(settings, "Parameters", Dict{String,Any}())
    cvalues = get(settings, "Config", Dict{String,Any}())

    for (section, fields) in _PARAM_SECTIONS
        _apply_form_section!(cfg.jspace_params,
            get(pvalues, section, Dict{String,Any}()), fields)
    end
    for (section, fields) in _CONFIG_SECTIONS
        _apply_form_section!(cfg.jspace_config,
            get(cvalues, section, Dict{String,Any}()), fields)
    end
    return cfg
end

# ===========================================================================
# 5) Validation
# ===========================================================================

function _validate(cfg::PipelineConfig)
    (cfg.run_sophysm || cfg.run_jspace) ||
        throw(ArgumentError("run_sophysm e run_jspace are both false: no excecution"))
    sp = cfg.sophysm
    if cfg.run_sophysm
        isfile(sp.img_path) ||
            throw(ArgumentError("sophysm.img_path not found: \"$(sp.img_path)\""))
        isempty(sp.output_path) &&
            throw(ArgumentError("sophysm.output_path empty: segmentation PNG required (e.g. .../slide_seg.png)"))
        isfile(sp.model_path) ||
            throw(ArgumentError("sophysm.model_path (.onnx) missing or does not exist: \"$(sp.model_path)\""))
    end
    if cfg.run_jspace
        for (name, p) in (("config_toml_path", cfg.config_toml_path),
                          ("param_toml_path", cfg.param_toml_path))
            isfile(p) || throw(ArgumentError("$name not found: \"$p\""))
        end
        if !cfg.run_sophysm
            jc = cfg.jspace_config
            jc.Path_to_Graph !== nothing && !isfile(jc.Path_to_Graph) &&
                throw(ArgumentError("jspace_config.Path_to_Graph not found: \"$(jc.Path_to_Graph)\""))
        end
    end
    return nothing
end

# ===========================================================================
# 6) Segmentation (Cellpose.jl)
# ===========================================================================

# Cellpose.jl parameters that differ from the defaults (the ones in Cellpose.segment):
# only these parameters are forwarded.
function _segment_kwargs(sp::SophysmParams)
    kw = Dict{Symbol,Any}()
    sp.niter != 200 && (kw[:niter] = sp.niter)
    sp.cellprob_threshold != 0.0 && (kw[:cellprob_threshold] = sp.cellprob_threshold)
    sp.flow_threshold != 0.0 && (kw[:flow_threshold] = sp.flow_threshold)
    sp.min_size === nothing || (kw[:min_size] = sp.min_size)
    sp.max_size === nothing || (kw[:max_size] = sp.max_size)
    return (; kw...)
end

const _WRAPPER_FN = CellposeJLSegmentation.start_segmentation_SOPHYSM_cellpose_jl

_wrapper_updated() = hasmethod(_WRAPPER_FN, Tuple{String,String}, (:use_gpu, :segment_kwargs))

_cellpose_accepts(names::Tuple) =
    isempty(names) || hasmethod(CellposeJLSegmentation.Cellpose.segment,
                                Tuple{String,String}, names)

function _run_segmentation(cfg::PipelineConfig, seg_png::String, adj_path::String)
    sp = cfg.sophysm
    img = abspath(sp.img_path)

    base = splitext(seg_png)[1]                       
    graph_base = endswith(base, "_seg") ? base[1:end-4] : base
    bin_path = graph_base * "_jspace_adj.txt"         
    rm(bin_path; force = true)                        

    kw = (min_threshold    = sp.min_threshold,
          max_threshold    = sp.max_threshold,
          diameter         = sp.diameter <= 0 ? nothing : sp.diameter,
          pretrained_model = abspath(sp.model_path))

    extra = _segment_kwargs(sp)
    if !isempty(extra) && !_cellpose_accepts(keys(extra))
        @warn "Cellpose.jl does not expose these parameters: Ignored" parametri = collect(keys(extra))
        extra = (;)
    end

    if _wrapper_updated()
        kw = merge(kw, (use_gpu = sp.use_gpu, segment_kwargs = extra))
    elseif sp.use_gpu || !isempty(extra)
        @warn "CellposeJLSegmentation.jl not updated: use_gpu e Cellpose parameters ignored"
    end

    @info "[PIPELINE] Segmentation: Cellpose.jl (ONNX)"
    CellposeJLSegmentation.start_segmentation_SOPHYSM_cellpose_jl(img, seg_png; kw...)

    A = isfile(bin_path) ? read_adjacency(bin_path) :
                           read_adjacency(base * ".txt"; weighted = true)
    _write_adjacency(adj_path, A)
    return A
end

# ===========================================================================
# 7) J-Space
# ===========================================================================

# Return the directory of the J-Space output
function _run_jspace(cfg::PipelineConfig, adj_path::Union{String,Nothing}, 
    n_nodes::Union{Int,Nothing} = nothing)
    jc, jp = cfg.jspace_config, cfg.jspace_params

    Par  = TOML.parsefile(abspath(cfg.param_toml_path))
    Conf = TOML.parsefile(abspath(cfg.config_toml_path))
    _apply_struct!(Par,  _PARAM_SECTIONS,  jp)
    _apply_struct!(Conf, _CONFIG_SECTIONS, jc)

    # Automatically synchronize the number of starting cells
    # with the number of nodes in the generated adjacency matrix.
    if n_nodes !== nothing
        _set!(Par, "Graph", "N_starting_cells", n_nodes)
        @info "[PIPELINE] J-Space N_starting_cells synchronized with graph" n_nodes
    end

    if cfg.run_sophysm
        # J-Space read the matrix wrote by SOPHYSM
        if jc.Path_to_Graph !== nothing && abspath(jc.Path_to_Graph) != adj_path
            throw(ArgumentError(
                "With run_sophysm = true, jspace_config.Path_to_Graph must match " *
                "sophysm.adj_matrix_out_path (or remain nothing).\n" *
                "  Path_to_Graph       = $(jc.Path_to_Graph)\n" *
                "  adj_matrix_out_path = $adj_path"))
        end
        _set!(Conf, "Config", "Path_to_Graph", adj_path)
    end

    _normalize_paths!(Conf)

    graph_path = get(Conf["Config"][1], "Path_to_Graph", "")
    (graph_path isa AbstractString && isfile(graph_path)) ||
        error("Adjacency matrix for J-Space not found: \"$graph_path\" " *
              "(Path_to_Graph in Config.toml o jspace_config.Path_to_Graph)")


    # This way every simulation will have N_starting_cells = n_nodes of the graph
    # Add an if check if the behavior expected changes
    if n_nodes === nothing
        A = read_adjacency(graph_path)
        n_nodes = size(A, 1)
    end

    _set!(Par, "Graph", "N_starting_cells", n_nodes)

    # TOML files actually used, saved alongside the outputs
    files_dir = Conf["Config"][1]["path_to_save_files"]
    pfile = _write_toml(joinpath(files_dir, "Parameters_used.toml"), Par)
    cfile = _write_toml(joinpath(files_dir, "Config_used.toml"), Conf)

    jspace_log = joinpath(files_dir, "JSpace.log")

    # cwd = J-Space repository: required for relative paths written in J-Space (./utility/...).
    # Note: J-Space writes Reference.fasta to cwd, i.e. the package directory.
    root = pkgdir(J_Space)
    root === nothing && (root = dirname(dirname(pathof(J_Space))))
    @info "[PIPELINE] Run J-Space" parameters = pfile config = cfile matrice = graph_path

    takes_adj = hasmethod(J_Space.Start_J_Space_new, Tuple{String,String}, (:adjacency_path,))
    cd(root) do
        if takes_adj
            # J_Space.Start_J_Space_new(pfile, cfile, graph_path)
            open(jspace_log, "w") do log_io
                println(log_io, "=== J-Space simulation started ===")
                println(log_io, "Parameters: ", pfile)
                println(log_io, "Configuration: ", cfile)
                println(log_io, "Adjacency matrix: ", graph_path)
                flush(log_io)

                try
                    with_logger(SimpleLogger(log_io)) do
                        redirect_stdout(log_io) do
                            redirect_stderr(log_io) do
                                cd(root) do
                                    J_Space.Start_J_Space_new(
                                        pfile,
                                        cfile,
                                        graph_path
                                    )
                                end
                            end
                        end
                    end

                    println(log_io, "\n=== J-Space simulation completed ===")

                catch err
                    println(log_io, "\n=== J-Space simulation failed ===")
                    showerror(log_io, err, catch_backtrace())
                    println(log_io)
                    rethrow()
                end
            end
        else
            # J_Space.Start_J_Space_new(pfile, cfile)
            open(jspace_log, "w") do log_io
                println(log_io, "=== J-Space simulation started ===")
                println(log_io, "Parameters: ", pfile)
                println(log_io, "Configuration: ", cfile)
                flush(log_io)

                try
                    with_logger(SimpleLogger(log_io)) do
                        redirect_stdout(log_io) do
                            redirect_stderr(log_io) do
                                cd(root) do
                                    J_Space.Start_J_Space_new(
                                        pfile,
                                        cfile
                                    )
                                end
                            end
                        end
                    end

                    println(log_io, "\n=== J-Space simulation completed ===")

                catch err
                    println(log_io, "\n=== J-Space simulation failed ===")
                    showerror(log_io, err, catch_backtrace())
                    println(log_io)
                    rethrow()
                end
            end
        end
    end
    return files_dir
end

# Exception handler
struct PipelineStageError <: Exception
    stage::String
    detail::String
end

Base.showerror(io::IO, err::PipelineStageError) = print(io, err.detail)

# ===========================================================================
# 8) API
# ===========================================================================


"""
    run_pipeline(cfg::PipelineConfig) -> PipelineResult

Execute the requested SOPHYSM and J-Space stages.

- If `cfg.run_sophysm` is true, run native Cellpose.jl segmentation and generate a normalized binary adjacency matrix.
- If `cfg.run_jspace` is true, merge non-`nothing` J-Space overrides with the base TOML files and call J-Space.

The function is synchronous. Validation and segmentation errors are thrown. A J-Space-stage error is captured in the returned `PipelineResult` (`jspace_ok == false`, `jspace_error` contains the diagnostic), so completed segmentation outputs remain available.
"""
function run_pipeline(cfg::PipelineConfig)::PipelineResult
    try
        _check_section_maps()
        _validate(cfg)
    catch err
        throw(PipelineStageError(
            "validation",
            sprint(showerror, err, catch_backtrace())
        ))
    end


    t0 = time()
    sp = cfg.sophysm

    seg_png = nothing
    adj_path = nothing
    A = nothing
    n_nodes = nothing
    n_edges = nothing
    n_comp = nothing

    if cfg.run_sophysm
        seg_png  = abspath(sp.output_path)
        adj_path = abspath(sp.adj_matrix_out_path)
        mkpath(dirname(seg_png))
        mkpath(dirname(adj_path))

        try 
            A = _run_segmentation(cfg, seg_png, adj_path)
            n_nodes = size(A, 1)
            n_edges = sum(A) ÷ 2
            n_comp  = _count_components(A)
            @info "[PIPELINE] Graph: $n_nodes nodes, $n_edges edges, $n_comp connetcted components"

            n_nodes == 0 && @warn "No region over the min_threshold: the graph is empty"
            n_comp > 1 &&
                @warn "Not connected graph: growth remains confined to the founder cell's connected component"
                
        catch err
            throw(PipelineStageError("segmentation", sprint(showerror, err, catch_backtrace())))
        end
    end

    jspace_ok = nothing
    jspace_err = nothing
    jspace_dir = nothing
    if cfg.run_jspace
        try
            jspace_dir = _run_jspace(cfg, adj_path, n_nodes)
            jspace_ok = true
        catch e
            jspace_ok = false
            jspace_err = sprint(showerror, e, catch_backtrace())
            @warn "J-Space fallito" errore = first(split(jspace_err, '\n'))
        end
    end

    return PipelineResult(seg_png, adj_path, A, n_nodes, n_edges, n_comp,
                          jspace_ok, jspace_err, jspace_dir, time() - t0)
end

### end of file -- Pipeline.jl

