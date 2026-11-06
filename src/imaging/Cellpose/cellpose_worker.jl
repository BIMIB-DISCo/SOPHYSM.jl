# cellpose_worker.jl
using JSON
using Dates
using CSV

using CellposeWrapper
using J_Space

include("CellposeGraph.jl")
using .CellposeGraph

# J-Space Configuration

# Overrides applied to the COPY of Config.toml.
# Format: (section, key, value TOML). Missing keys are ignored.
# For the first test, ART is disabled: when Single_cell_noise != 0, J-Space calls
# `art_illumina` (external binary, which must be in PATH) and fails if it is missing.
# Clear the list to use Config.toml as is.
const JSPACE_CONFIG_OVERRIDES = [
    ("FileOutputExperiments", "Single_cell_noise", "0"),
    ("FileOutputExperiments", "Alignment",         "0"),
]

function _jspace_toml_string(value::AbstractString)
    escaped = replace(
        String(value),
        "\\" => "\\\\",
        "\"" => "\\\"",
        "\n" => "\\n",
        "\r" => "\\r"
    )
    return "\"" * escaped * "\""
end

# required=false: if the key is missing, it is not considered an error.
function _jspace_set_toml_key!(
    lines::Vector{String},
    section::AbstractString,
    key::AbstractString,
    value_literal::AbstractString;
    required::Bool = true
)
    current_section = ""
    found = false

    header_regex = r"^\s*\[{1,2}([^\[\]]+)\]{1,2}\s*(?:#.*)?$"
    key_regex = Regex("^\\s*" * String(key) * "\\s*=")

    for i in eachindex(lines)
        header = match(header_regex, lines[i])

        if header !== nothing
            current_section = strip(header.captures[1])
            continue
        end

        if current_section == section && occursin(key_regex, lines[i])
            lines[i] = String(key) * " = " * String(value_literal)
            found = true
            break
        end
    end

    if !found && required
        error("Key '$key' not found in the section [$section] of Config.toml")
    end

    return lines
end

"""
    run_jspace_simulation(jspace_adj_path, base_path, jlog) -> String

Create copies of Parameters.toml / Config.toml (with Config's Path_to_Graph
pointing to the SOPHYSM binary matrix) and run `Start_J_Space`.
Return the output directory. Errors raise an exception.
`jlog` is a function `String -> nothing` used for progress messages.
"""
function run_jspace_simulation(jspace_adj_path::AbstractString,
                               base_path::AbstractString,
                               jlog::Function)
    jspace_root = pkgdir(J_Space)
    if jspace_root === nothing
        jspace_root = dirname(dirname(pathof(J_Space)))
    end

    parameters_source = joinpath(jspace_root, "Parameters.toml")
    config_source     = joinpath(jspace_root, "Config.toml")

    isfile(parameters_source) || error("Parameters.toml not found: $parameters_source")
    isfile(config_source)     || error("Config.toml not found: $config_source")

    adj = abspath(jspace_adj_path)
    isfile(adj) || error("Adjacency Matrix for J-Space not found: $adj")

    out_dir  = abspath(base_path * "_jspace_output")
    plot_dir = abspath(base_path * "_jspace_plot")
    cfg_dir  = abspath(base_path * "_jspace_config")
    for d in (out_dir, plot_dir, cfg_dir)
        mkpath(d)
    end

    parameters_file = joinpath(cfg_dir, "Parameters.toml")
    config_file     = joinpath(cfg_dir, "Config.toml")

    Base.cp(parameters_source, parameters_file; force = true)

    config_lines = readlines(config_source)

    # J-Space must load the SOPHYSM matrix instead of generating a grid
    # _jspace_set_toml_key!(config_lines, "Config", "Generate_graph", "0")
    _jspace_set_toml_key!(config_lines, "Config", "Path_to_Graph",
                          _jspace_toml_string(adj))

    # J-Space appends file names to the path: a trailing separator is required
    _jspace_set_toml_key!(config_lines, "Config", "path_to_save_files",
                          _jspace_toml_string(joinpath(out_dir, "")))
    _jspace_set_toml_key!(config_lines, "Config", "path_to_save_plot",
                          _jspace_toml_string(joinpath(plot_dir, "")))

    for (section, key, literal) in JSPACE_CONFIG_OVERRIDES
        _jspace_set_toml_key!(config_lines, section, key, literal; required = false)
    end

    open(config_file, "w") do io
        write(io, join(config_lines, "\n"))
        write(io, "\n")
    end

    jlog("J-Space Configuration prepared.")
    jlog("Adjacency matrix: $adj ($(countlines(adj)) nodes)")
    jlog("Parameters file: $parameters_file")
    jlog("Configuration file: $config_file")
    jlog("Directory output: $out_dir")
    jlog("Directory plot: $plot_dir")
    jlog("Start J-Space simulation.")

    # cwd = J-Space repository: required for relative paths (./utility/...).
    # Note: J-Space writes Reference.fasta to cwd, i.e. the package directory.
    cd(jspace_root) do
        J_Space.Start_J_Space_new(parameters_file, config_file)
    end

    jlog("J-Space simulation completed successfully.")
    return out_dir
end


# Utility

function write_json_atomic(path::String, obj)
  tmp = path * ".tmp"
  open(tmp, "w") do io
    JSON.print(io, obj)
  end
  mv(tmp, path; force=true)
end

# Main

function main()
  if length(ARGS) < 5
    println("Usage: julia cellpose_worker.jl <input> <output_png> <status_json> <done_json> <params_json>")
    exit(2)
  end

  input_path = ARGS[1]
  output_path = ARGS[2]
  status_path = ARGS[3]
  done_path = ARGS[4]
  params_path = ARGS[5]

  try
    write_json_atomic(status_path, Dict(
      "state" => "starting",
      "time" => string(now()),
      "msg" => "Loading params + initializing Cellpose/Python..."
    ))

    p = JSON.parsefile(params_path)

    minT = Float32(get(p, "min_threshold", 50.0))
    maxT = Float32(get(p, "max_threshold", 1000.0))

    run_jspace = Bool(get(p, "run_jspace", true))

    cp_opts = get(p, "cellpose", Dict{String,Any}())

    diam_val = get(cp_opts, "diameter", nothing)
    diameter = (diam_val === nothing) ? nothing : Float64(diam_val)

    pretrained = strip(String(get(cp_opts, "pretrained_model", "")))
    pretrained_model = (pretrained == "") ? nothing : pretrained

    flow_threshold = Float64(get(cp_opts, "flow_threshold", 0.4))
    cellprob_threshold = Float64(get(cp_opts, "cellprob_threshold", 0.0))
    augment = Bool(get(cp_opts, "augment", false))
    invert = Bool(get(cp_opts, "invert", false))
    min_size = Int(get(cp_opts, "min_size", 15))
    cache_models = Bool(get(cp_opts, "cache_models", true))
    max_cached_models = Int(get(cp_opts, "max_cached_models", 2))

    CellposeWrapper.init!()

    write_json_atomic(status_path, Dict(
      "state" => "running",
      "time" => string(now()),
      "msg" => "Running segmentation..."
    ))

    res = CellposeWrapper.segment_image(
      input_path;
      return_flows=false,
      diameter=diameter,
      pretrained_model=pretrained_model,
      flow_threshold=flow_threshold,
      cellprob_threshold=cellprob_threshold,
      augment=augment,
      invert=invert,
      min_size=min_size,
      cache_models=cache_models,
      max_cached_models=max_cached_models
    )

    masks = Int.(res.masks)

    # segmented image (output_path)
    CellposeGraph.save_segmented_png_from_masks(masks, output_path)

    base_path = splitext(output_path)[1]
    if endswith(base_path, "_seg")
        base_path = base_path[1:end-4]
    end

    # save effective params
    try
      open(base_path * "_cellpose_params.json", "w") do io
        JSON.print(io, res.params)
      end
    catch
    end

    # pipeline CSV + edges + adjacency
    df_cells, df_noisy, df_total = CellposeGraph.cellpose_masks_to_dataframes(
      masks; min_threshold=minT, max_threshold=maxT
    )

    labels_csv = base_path * "_dataframe_labels.csv"
    total_labels_csv = base_path * "_dataframe_total_labels.csv"
    noisy_labels_csv = base_path * "_dataframe_noisy_labels.csv"
    edges_csv = base_path * "_dataframe_edges.csv"
    adj_txt = base_path * ".txt"

    CSV.write(labels_csv, df_cells)
    CSV.write(total_labels_csv, df_total)
    CSV.write(noisy_labels_csv, df_noisy)

    h, w = size(masks)
    df_edges, edges = CellposeGraph.build_graph_from_tessellation_cellpose(
      df_cells, df_noisy, df_total,
      h, w,
      base_path * "_total_tessellation.png",
      base_path * "_cell_tessellation.png"
    )
    CSV.write(edges_csv, df_edges)

    # BINARY matrix (0/1, symmetric, zero diagonal) in the format expected by J-Space
    jspace_adj_path = base_path * "_jspace_adj.txt"
    CellposeGraph.save_jspace_adjacency_matrix(df_total, df_edges, jspace_adj_path)

    # Weight matrix (-1 = no edge)
    mat = CellposeGraph.adjacency_from_edges_weight(df_total, df_edges, edges)
    CellposeGraph.save_adjacency_matrix(mat, adj_txt)

    # Overlay images (vertices + edges) on the segmented image
    vertex_png, edges_png = CellposeGraph.graph_overlay_paths(output_path)
    CellposeGraph.render_graph_overlay_images(
      output_path,
      edges_csv,
      total_labels_csv,
      vertex_png,
      edges_png
    )

    # Overlay on the ORIGINAL image
    edges_orig_png = CellposeGraph.graph_edges_overlay_path_original(output_path)
    CellposeGraph.render_edges_overlay_on_original(
      input_path,
      edges_csv,
      total_labels_csv,
      edges_orig_png
    )

    voronoi_orig_png = CellposeGraph.voronoi_overlay_path_original(output_path)
    CellposeGraph.render_voronoi_overlay_image(
      input_path,
      df_total,
      voronoi_orig_png
    )

    jspace_ok = nothing
    jspace_error = nothing
    jspace_dir = nothing

    if run_jspace
      jspace_log_path = abspath(base_path * "_jspace.log")

      function jlog(message::AbstractString)
        timestamp = string(now())
        open(jspace_log_path, "a") do io
          println(io, "[", timestamp, "] ", message)
        end
        write_json_atomic(status_path, Dict(
          "state" => "running",
          "time"  => timestamp,
          "msg"   => String(message)
        ))
      end

      jlog("SOPHYSM completed. Preparation of the J-Space simulation...")

      try
        jspace_dir = run_jspace_simulation(jspace_adj_path, base_path, jlog)
        jspace_ok = true
      catch je
        jspace_ok = false
        jspace_error = sprint(showerror, je)
        open(base_path * "_jspace_error.log", "a") do io
          println(io, "\n--- ERRORE J-SPACE ", now(), " ---")
          println(io, sprint(showerror, je, catch_backtrace()))
        end
        println("[J-SPACE ERROR] ", jspace_error)
      end
    end

    write_json_atomic(done_path, Dict(
      "ok" => true,
      "output" => output_path,
      "vertex_png" => vertex_png,
      "edges_png" => edges_png,
      "edges_orig_png" => edges_orig_png,
      "voronoi_orig_png" => voronoi_orig_png,
      "jspace_ok" => jspace_ok,
      "jspace_error" => jspace_error,
      "jspace_dir" => jspace_dir,
      "time" => string(now())
    ))

    write_json_atomic(status_path, Dict(
      "state" => "done",
      "time" => string(now()),
      "msg" => "Completed."
    ))

    exit(0)

  catch e

    bt = catch_backtrace()
    error_text = sprint(showerror, e, bt)

    error_log_path = splitext(output_path)[1] * "_worker_error.log"

    open(error_log_path, "a") do io
        println(io, "\n--- ERRORE WORKER ", now(), " ---")
        println(io, error_text)
        flush(io)
    end

    write_json_atomic(done_path, Dict(
      "ok" => false,
      "error" => sprint(showerror, e),
      "time" => string(now())
    ))

    write_json_atomic(status_path, Dict(
      "state" => "error",
      "time" => string(now()),
      "msg" => sprint(showerror, e)
    ))

    exit(1)
  end
end

main()
