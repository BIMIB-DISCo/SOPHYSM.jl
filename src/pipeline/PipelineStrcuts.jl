### PipelineStructs.jl

using TOML

export SophysmParams, JSpaceConfig, JSpaceParams, PipelineConfig, pipeline_config

# ==============================================================================
# SOPHYSM (Cellpose.jl) PARAMETERS
# ==============================================================================
"""
    SophysmParams

- `img_path`: immagine da segmentare.
- `model_path`: file `.onnx` del modello (obbligatorio).
- `output_path`: PNG della segmentazione (es. `.../slide_seg.png`). Gli altri file
  (CSV, overlay, matrici) prendono lo stesso prefisso.
- `adj_matrix_out_path`: dove la pipeline scrive la matrice di adiacenza binaria
  (0/1) che J-Space legge come `Path_to_Graph`.
- `diameter`: 0.0 = stima automatica.
- `use_gpu`: richiede GPU NVIDIA + CUDA.
- `niter`, `cellprob_threshold`, `flow_threshold`, `min_size`, `max_size`: oggi sono
  fissi dentro `Cellpose.segment`. Hanno effetto solo se Cellpose.jl espone questi
  argomenti (patch in PATCHES.md §1); altrimenti la pipeline li ignora e lo
  segnala con un avviso. Lasciati ai valori di default non cambiano nulla.
- `min_threshold`, `max_threshold`: soglie di area di SOPHYSM. Area <= min:
  regione scartata; tra min e max: nodo marcato "rumore" (`is_cell = false`).
"""
Base.@kwdef mutable struct SophysmParams
    img_path::String = ""
    model_path::String = "C:\\Users\\lucam\\Documents\\GitHub\\BIMIB-DISCo\\diegocividini\\Cellpose.jl\\models\\cpsam.onnx"
    output_path::String = ""
    adj_matrix_out_path::String = "./fileoutput/Example_adj_matrix.txt"

    use_gpu::Bool = false
    diameter::Float64 = 0.0
    min_size::Union{Int,Nothing} = nothing
    max_size::Union{Int,Nothing} = nothing
    cellprob_threshold::Float64 = 0.0
    flow_threshold::Float64 = 0.0
    niter::Int = 200

    min_threshold::Float32 = 50.0f0
    max_threshold::Float32 = 1000.0f0
end

# ==============================================================================
# J-SPACE: OVERRIDE STRUCT FOR Config.toml
# Fields set to `nothing` preserve the values from the base TOML file.
# ==============================================================================
Base.@kwdef mutable struct JSpaceConfig
    # [[Config]]
    seed::Union{Int,Nothing} = nothing
    generate_reference::Union{Int,Nothing} = nothing
    path_reference::Union{String,Nothing} = nothing
    path_to_save_files::Union{String,Nothing} = nothing
    path_to_save_plot::Union{String,Nothing} = nothing
    Path_to_Graph::Union{String,Nothing} = nothing

    Tree_Driver_Configure::Union{Int,Nothing} = nothing
    edgelist_treedriver::Union{String,Nothing} = nothing
    driver_birth_rates::Union{String,Nothing} = nothing

    # [[OutputGT]]
    Tree_Newick::Union{Int,Nothing} = nothing
    Final_configuration::Union{Int,Nothing} = nothing
    Driver_list::Union{Int,Nothing} = nothing
    Driver_Tree::Union{Int,Nothing} = nothing

    # [[FileOutputExperiments]]
    Single_cell_fasta::Union{Int,Nothing} = nothing
    Single_cell_noise::Union{Int,Nothing} = nothing # 0 = off, 1 = SAM, 2 = zero-error SAM (richiede art_illumina)
    VAF_GT::Union{Int,Nothing} = nothing
    Bulk_noise::Union{Int,Nothing} = nothing
    Alignment::Union{Int,Nothing} = nothing

    # [[FileOutputPlot]]
    Time_of_sampling::Union{Vector{Float64},Nothing} = nothing
    Graph_configuration::Union{Int,Nothing} = nothing
end

# ==============================================================================
# J-SPACE: OVERRIDE STRUCT FOR Parameters.toml
# ==============================================================================
Base.@kwdef mutable struct JSpaceParams
    # [[Graph]]
    N_starting_cells::Union{Int,Nothing} = nothing

    # [[Dynamic]]
    Model::Union{String,Nothing} = nothing
    Max_time::Union{Float64,Nothing} = nothing
    rate_birth::Union{Float64,Nothing} = nothing
    rate_death::Union{Float64,Nothing} = nothing
    rate_migration::Union{Float64,Nothing} = nothing
    drive_mut_rate::Union{Float64,Nothing} = nothing
    average_driver_mut_rate::Union{Float64,Nothing} = nothing
    std_driver_mut_rate::Union{Float64,Nothing} = nothing
    t_bottleneck::Union{Vector{Float64},Nothing} = nothing
    ratio_bottleneck::Union{Vector{Float64},Nothing} = nothing

    # [[Sampling]]
    Random_sampling::Union{Int,Nothing} = nothing
    num_cell::Union{Int,Nothing} = nothing
    pos_center::Union{Int,Nothing} = nothing
    radius_sampling::Union{Int,Nothing} = nothing

    # [[MolecularEvolution]]
    length_genome::Union{Int,Nothing} = nothing
    prob_base::Union{Vector{Float64},Nothing} = nothing
    type_isa::Union{Int,Nothing} = nothing
    neut_mut_rate::Union{Float64,Nothing} = nothing
    approx_snv_indel::Union{Int,Nothing} = nothing
    sub_model::Union{String,Nothing} = nothing
    indel_size::Union{Int,Nothing} = nothing
    lavalette_par::Union{Float64,Nothing} = nothing
    indel_rate::Union{Float64,Nothing} = nothing
    params::Union{Vector{Dict{String,Float64}},Nothing} = nothing
    mut_rate_avg::Union{Float64,Nothing} = nothing
    used_sign::Union{Vector{String},Nothing} = nothing
    vector_change_points::Union{Vector{Float64},Nothing} = nothing
    vector_activities::Union{Vector{Vector{Float64}},Nothing} = nothing
    ratio_background_signature::Union{Float64,Nothing} = nothing

    # [[BulkExperiment]]
    coverage::Union{Float64,Nothing} = nothing
    FP::Union{Float64,Nothing} = nothing
    FN::Union{Float64,Nothing} = nothing

    # [[ART]]
    command::Union{String,Nothing} = nothing
    profile::Union{String,Nothing} = nothing
    len_read::Union{Int,Nothing} = nothing
    tot_num_reads::Union{Int,Nothing} = nothing
    outfile_prefix::Union{String,Nothing} = nothing
    paired_end::Union{Int,Nothing} = nothing
    mean_fragsize::Union{Int,Nothing} = nothing
    std_fragsize::Union{Int,Nothing} = nothing
    mate_pair::Union{Int,Nothing} = nothing
end

# ==============================================================================
# MASTER PIPELINE CONFIGURATION STRUCT
# ==============================================================================
"""
    PipelineConfig

- `run_sophysm`: false => salta la segmentazione (J-Space su una matrice esistente).
- `run_jspace`: false => solo segmentazione + matrice di adiacenza.
- `timeout_s`: non usato dal backend Cellpose.jl (che gira nel processo); riservato.
"""
mutable struct PipelineConfig
    run_sophysm::Bool
    run_jspace::Bool
    config_toml_path::String
    param_toml_path::String
    sophysm::SophysmParams
    jspace_config::JSpaceConfig
    jspace_params::JSpaceParams
    timeout_s::Union{Real,Nothing}

    function PipelineConfig(;
        run_sophysm::Bool=true,
        run_jspace::Bool=true,
        config_toml_path::String="Config.toml",
        param_toml_path::String="Parameters.toml",
        sophysm::SophysmParams=SophysmParams(),
        jspace_config::JSpaceConfig=JSpaceConfig(),
        jspace_params::JSpaceParams=JSpaceParams(),
        timeout_s::Union{Real,Nothing}=nothing
    )
        new(run_sophysm, run_jspace, config_toml_path, param_toml_path,
            sophysm, jspace_config, jspace_params, timeout_s)
    end
end

"""
    pipeline_config(; run_sophysm=..., img_path=..., Max_time=..., ...)

Costruttore "piatto": ogni keyword va alla struct che ha un campo con quel nome.
I nomi dei campi devono restare univoci tra le tre struct.
"""
function pipeline_config(; kwargs...)
    cfg = PipelineConfig() # Uses defaults
    for (k, v) in kwargs
        if k === :run_sophysm
            cfg.run_sophysm = v
        elseif k === :run_jspace
            cfg.run_jspace = v
        elseif k === :config_toml_path
            cfg.config_toml_path = v
        elseif k === :param_toml_path
            cfg.param_toml_path = v
        elseif k === :timeout_s
            cfg.timeout_s = v
        elseif hasfield(SophysmParams, k)
            setfield!(cfg.sophysm, k, convert(fieldtype(SophysmParams, k), v))
        elseif hasfield(JSpaceConfig, k)
            setfield!(cfg.jspace_config, k, convert(fieldtype(JSpaceConfig, k), v))
        elseif hasfield(JSpaceParams, k)
            setfield!(cfg.jspace_params, k, convert(fieldtype(JSpaceParams, k), v))
        else
            throw(ArgumentError("Unknown pipeline parameter: $k"))
        end
    end
    return cfg
end

### end of file -- PipelineStructs.jl
