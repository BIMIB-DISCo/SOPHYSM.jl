module SimulationViewer

using CSV
using DataFrames
using Plots
using Statistics
using JSON

"""Return a column symbol by case-insensitive candidate matching."""
function _find_column(df::AbstractDataFrame, candidates::Vector{String})
    lookup = Dict(lowercase(String(n)) => Symbol(n) for n in names(df))
    for candidate in candidates
        key = lowercase(candidate)
        haskey(lookup, key) && return lookup[key]
    end
    throw(ArgumentError("None of the expected columns $(candidates) was found. Available columns: $(names(df))"))
end

function _safe_float_vector(values)
    return Float64[Float64(v) for v in values if !ismissing(v)]
end

function _visualization_dir(output_dir::AbstractString)
    dir = joinpath(abspath(output_dir), "visualization")
    mkpath(dir)
    return dir
end

function _time_tag(time::Real)
    return replace(string(Float64(time)), "." => "p", "-" => "m")
end

function _spatial_plot_path(output_dir::AbstractString, time::Real)
    return joinpath(_visualization_dir(output_dir), "spatial_snapshot_t$(_time_tag(time)).png")
end

"""
    simulation_viewer_info(output_dir, node_metadata_path) -> String

Return JSON metadata describing the files available to the SOPHYSM simulation
results viewer. The expected J-Space files are `spatial_snapshots.csv` and
`subpop_counts.csv`; the Cellpose-derived metadata file must contain
`node_id`, `x`, `y` and `area` columns.
"""
function simulation_viewer_info(output_dir::AbstractString,
                                node_metadata_path::AbstractString)::String
    outdir = abspath(output_dir)
    metadata = abspath(node_metadata_path)
    snapshots = joinpath(outdir, "spatial_snapshots.csv")
    counts = joinpath(outdir, "subpop_counts.csv")

    times = Float64[]
    n_nodes = 0
    metadata_ok = isfile(metadata)
    snapshots_ok = isfile(snapshots)
    counts_ok = isfile(counts)

    if metadata_ok
        dfm = CSV.read(metadata, DataFrame)
        for col in (:node_id, :x, :y, :area)
            col in propertynames(dfm) ||
                throw(ArgumentError("Node metadata file is missing column '$col': $metadata"))
        end
        n_nodes = nrow(dfm)
    end

    if snapshots_ok
        dfs = CSV.read(snapshots, DataFrame)
        time_col = _find_column(dfs, ["Time", "time"])
        times = sort!(unique(_safe_float_vector(dfs[!, time_col])))
    end

    first_spatial = (metadata_ok && n_nodes > 0 && snapshots_ok && !isempty(times)) ? _spatial_plot_path(outdir, first(times)) : ""
    population_plot = joinpath(_visualization_dir(outdir), "population_dynamics.png")
    isfile(population_plot) || (population_plot = "")
    isfile(first_spatial) || (first_spatial = "")

    payload = Dict(
        "ok" => true,
        "output_dir" => outdir,
        "node_metadata_path" => metadata,
        "spatial_snapshots_path" => snapshots,
        "population_counts_path" => counts,
        "visualization_dir" => _visualization_dir(outdir),
        "first_spatial_plot_path" => first_spatial,
        "population_plot_path" => population_plot,
        "has_node_metadata" => metadata_ok,
        "has_spatial" => metadata_ok && n_nodes > 0 && snapshots_ok && !isempty(times),
        "has_population" => counts_ok,
        "times" => times,
        "n_nodes" => n_nodes,
        "message" => ""
    )
    return JSON.json(payload)
end

"""
    render_spatial_snapshot(output_dir, node_metadata_path, time) -> String

Render the requested J-Space snapshot using the original Cellpose centroid
coordinates. `node_id` is the row index used by the adjacency-matrix exporter,
so the metadata and snapshot rows are joined by this stable identifier.

The output is a PNG in `output_dir/visualization/`.
"""
function render_spatial_snapshot(output_dir::AbstractString,
                                 node_metadata_path::AbstractString,
                                 requested_time::Real)::String
    outdir = abspath(output_dir)
    metadata_path = abspath(node_metadata_path)
    snapshots_path = joinpath(outdir, "spatial_snapshots.csv")

    isfile(metadata_path) || throw(ArgumentError("Node metadata file not found: $metadata_path"))
    isfile(snapshots_path) || throw(ArgumentError("Spatial snapshots file not found: $snapshots_path"))

    raw_meta = CSV.read(metadata_path, DataFrame)
    raw_snap = CSV.read(snapshots_path, DataFrame)

    node_col = _find_column(raw_meta, ["node_id"])
    x_col = _find_column(raw_meta, ["x", "centroid_x"])
    y_col = _find_column(raw_meta, ["y", "centroid_y"])
    area_col = _find_column(raw_meta, ["area", "cell_area"])

    snap_node_col = _find_column(raw_snap, ["node_id"])
    time_col = _find_column(raw_snap, ["Time", "time"])
    type_col = _find_column(raw_snap, ["cell_type", "celltype", "phenotype"])

    times = Float64.(raw_snap[!, time_col])
    rows = findall(t -> isapprox(t, Float64(requested_time); atol=1e-8, rtol=0), times)
    isempty(rows) && throw(ArgumentError("No spatial snapshot at time $(requested_time). Available times: $(sort!(unique(times)))"))

    meta = DataFrame(
        node_id = Int.(raw_meta[!, node_col]),
        x = Float64.(raw_meta[!, x_col]),
        y = Float64.(raw_meta[!, y_col]),
        area = Float64.(raw_meta[!, area_col])
    )
    state = DataFrame(
        node_id = Int.(raw_snap[rows, snap_node_col]),
        cell_type = String.(coalesce.(raw_snap[rows, type_col], "Empty"))
    )

    length(unique(meta.node_id)) == nrow(meta) ||
        throw(ArgumentError("Duplicate node_id values in $metadata_path"))
    length(unique(state.node_id)) == nrow(state) ||
        throw(ArgumentError("Duplicate node_id values in $snapshots_path at time $requested_time"))

    merged = leftjoin(meta, state; on=:node_id)
    cell_types = String[ismissing(v) ? "Empty" : String(v) for v in merged.cell_type]
    sizes = clamp.(sqrt.(max.(merged.area, 1.0)) ./ 3.0, 2.5, 9.0)

    xmin, xmax = extrema(merged.x)
    ymin, ymax = extrema(merged.y)
    xpad = max(5.0, (xmax - xmin) * 0.03)
    ypad = max(5.0, (ymax - ymin) * 0.03)

    p = Plots.plot(
        xlabel="Image x (pixels)",
        ylabel="Image y (pixels)",
        title="Spatial configuration at t = $(Float64(requested_time))",
        aspect_ratio=:equal,
        yflip=true,
        xlims=(xmin - xpad, xmax + xpad),
        ylims=(ymin - ypad, ymax + ypad),
        legend=:topright,
        grid=false,
        framestyle=:box,
        background_color=:white,
        foreground_color=:black,
        left_margin=5Plots.mm,
        size=(1100, 850),
        dpi=140
    )

    for (cell_type, color, label) in (("Healthy", :seagreen3, "Healthy"),
                                      ("Tumor", :firebrick2, "Tumor"),
                                      ("Empty", :gray65, "Empty"))
        idx = findall(==(cell_type), cell_types)
        isempty(idx) && continue
        Plots.scatter!(p, merged.x[idx], merged.y[idx];
            markercolor=color,
            markerstrokecolor=color,
            markerstrokewidth=0.25,
            markersize=sizes[idx],
            label=label,
            alpha=0.9)
    end

    # Any unrecognized cell type remains visible rather than being silently dropped.
    known = Set(["Healthy", "Tumor", "Empty"])
    other_idx = findall(v -> !(v in known), cell_types)
    if !isempty(other_idx)
        Plots.scatter!(p, merged.x[other_idx], merged.y[other_idx];
            markercolor=:dodgerblue3, markersize=sizes[other_idx], label="Other")
    end

    outfile = _spatial_plot_path(outdir, requested_time)
    Plots.savefig(p, outfile)
    return outfile
end

"""
    render_population_dynamics(output_dir) -> String

Create a line plot from `subpop_counts.csv`. The CSV must contain time and
healthy/tumor population columns (case-insensitive). A total-population curve
is added when both subpopulation columns are present.
"""
function render_population_dynamics(output_dir::AbstractString)::String
    outdir = abspath(output_dir)
    counts_path = joinpath(outdir, "subpop_counts.csv")
    isfile(counts_path) || throw(ArgumentError("Population-count file not found: $counts_path"))

    df = CSV.read(counts_path, DataFrame)
    time_col = _find_column(df, ["Time", "time"])
    healthy_col = _find_column(df, ["Healthy", "n_healthy", "healthy_count"])
    tumor_col = _find_column(df, ["Tumor", "n_tumor", "tumor_count"])

    t = Float64.(df[!, time_col])
    healthy = Float64.(df[!, healthy_col])
    tumor = Float64.(df[!, tumor_col])
    total = healthy .+ tumor

    p = Plots.plot(t, healthy;
        label="Healthy", linewidth=2.5, color=:seagreen3,
        xlabel="Simulation time", ylabel="Cell count",
        title="Population dynamics", legend=:topleft,
        left_margin=5Plots.mm,
        bottom_margin=2Plots.mm,
        grid=true, size=(1100, 650), dpi=140)
    Plots.plot!(p, t, tumor; label="Tumor", linewidth=2.5, color=:firebrick2)
    Plots.plot!(p, t, total; label="Total", linewidth=1.8, linestyle=:dash, color=:gray45)

    outfile = joinpath(_visualization_dir(outdir), "population_dynamics.png")
    Plots.savefig(p, outfile)
    return outfile
end

"""
    prepare_initial_visualizations(output_dir, node_metadata_path) -> NamedTuple

Pre-render the population plot and the first available spatial snapshot after a
simulation finishes. This work should be called from the background simulation
job, not from the QML event handler.
"""
function prepare_initial_visualizations(output_dir::AbstractString,
                                        node_metadata_path::AbstractString)
    info = JSON.parse(simulation_viewer_info(output_dir, node_metadata_path))
    population_plot = nothing
    spatial_plot = nothing
    errors = String[]

    if info["has_population"]
        try
            population_plot = render_population_dynamics(output_dir)
        catch err
            push!(errors, "Population plot: " * sprint(showerror, err))
        end
    end

    if info["has_spatial"]
        try
            first_time = first(info["times"])
            spatial_plot = render_spatial_snapshot(output_dir, node_metadata_path, first_time)
        catch err
            push!(errors, "Spatial plot: " * sprint(showerror, err))
        end
    end

    return (population_plot=population_plot, spatial_plot=spatial_plot, errors=errors)
end

end # module SimulationViewer
