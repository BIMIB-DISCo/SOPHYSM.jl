# imaging/CellposeJL/CellposeJLSegmentation.jl

module CellposeJLSegmentation

using Cellpose
using Images, FileIO, Colors, PNGFiles, CSV, JSON
using Logging

include("../Cellpose/CellposeGraph.jl")
using .CellposeGraph

export start_segmentation_SOPHYSM_cellpose_jl

# Luxor stores drawing states in a Dict indexed by Threads.threadid(),
# but initializes it only for 1:Threads.nthreads(). When an "interactive"
# thread exists (the default in recent Julia versions), regular thread IDs
# range from 2 to nthreads()+1. As a result, a task running on the highest-
# numbered thread triggers `KeyError: key N not found` in Luxor._current_drawing()
function _luxor_safe(f::Function)
    Threads.threadid() <= Threads.nthreads() && return f()
    return fetch(Threads.@spawn :interactive f())
end

"""
    start_segmentation_SOPHYSM_cellpose_jl(input_path, output_path; kwargs...)
Run segmentation using native Cellpose.jl. The output is compatible
with the SOPHYSM pipeline.

`use_gpu` e `segment_kwargs` (niter, cellprob_threshold, flow_threshold, min_size,
max_size) are forwarded to `Cellpose.segment`.
"""
function start_segmentation_SOPHYSM_cellpose_jl(
    input_path::String,
    output_path::String;
    min_threshold::Float32=50.0f0,
    max_threshold::Float32=1000.0f0,
    diameter::Union{Float64, Nothing}=nothing,
    pretrained_model::Union{AbstractString, Nothing}=nothing,
    # Parameters retained for UI compatibility but currently ignored by Cellpose.jl
    flow_threshold::Float64=0.4,
    cellprob_threshold::Float64=0.0,
    augment::Bool=false,
    invert::Bool=false,
    min_size::Int=15,
    use_gpu::Bool=false,
    segment_kwargs::NamedTuple=(;)
)
    try
        @info "[CELLPOSE_JL] Loading image: $input_path"

        # model_path check
        model_path = if pretrained_model === nothing || isempty(pretrained_model)
            error("Cellpose.jl requires a valid ONNX model path. Please set 'cellpose_pretrained_model' in Settings to the path of your .onnx model file.")
        else
            String(pretrained_model)
        end

        if !isfile(model_path)
            error("Model file not found: $model_path")
        end

        diam_val = diameter === nothing ? 0.0 : Float64(diameter)

        @info "[CELLPOSE_JL] Running segmentation | model: $model_path | diameter: $(diam_val == 0.0 ? "auto" : string(diam_val))px"

        # Call the public Cellpose.jl API
        masks = Cellpose.segment(input_path, model_path;
                                 diameter=diam_val, use_gpu=use_gpu, segment_kwargs...)

        masks_int = Int.(masks)
        base_path = splitext(output_path)[1]
        # Prefix without "_seg", for files intended for J-Space
        graph_base = endswith(base_path, "_seg") ? base_path[1:end-4] : base_path

        # 1) Save segmented PNG
        CellposeGraph.save_segmented_png_from_masks(masks_int, output_path)

        # 2) Save used parameters (reproducibility)
        try
            open(base_path * "_cellpose_jl_params.json", "w") do io
                JSON.print(io, Dict(
                    "model_path" => model_path,
                    "diameter" => diam_val,
                    "use_gpu" => use_gpu,
                    "segment_kwargs" => Dict(string(k) => v for (k, v) in pairs(segment_kwargs)),
                    "min_threshold" => min_threshold,
                    "max_threshold" => max_threshold,
                    "note" => "flow_threshold/cellprob_threshold/min_size/niter are forwarded only through segment_kwargs; otherwise hardcoded in Cellpose.jl internals"
                ))
            end
        catch e
            @warn "Failed to save cellpose_jl params" exception=(e, catch_backtrace())
        end

        # 3) DataFrames & Graph (reuse CellposeGraph)
        df_cells, df_noisy, df_total = CellposeGraph.cellpose_masks_to_dataframes(
            masks_int; min_threshold=min_threshold, max_threshold=max_threshold
        )

        CSV.write(base_path * "_dataframe_labels.csv", df_cells)
        CSV.write(base_path * "_dataframe_total_labels.csv", df_total)
        CSV.write(base_path * "_dataframe_noisy_labels.csv", df_noisy)

        h, w = size(masks_int)

        # Node metadata (centroid)
        CellposeGraph.save_node_metadata(
            df_total,
            graph_base * "_node_metadata.csv";
            image_height = h,
            image_width = w,
        )

        df_edges, edges = CellposeGraph.build_graph_from_tessellation_cellpose(
            df_cells, df_noisy, df_total, h, w,
            base_path * "_total_tessellation.png", base_path * "_cell_tessellation.png"
        )
        CSV.write(base_path * "_dataframe_edges.csv", df_edges)

        mat = CellposeGraph.adjacency_from_edges_weight(df_total, df_edges, edges)
        CellposeGraph.save_adjacency_matrix(mat, base_path * ".txt")

        # BINARY matrix (0/1, symmetric, zero diagonal) for J-Space
        CellposeGraph.save_jspace_adjacency_matrix(df_total, df_edges,
                                                   graph_base * "_jspace_adj.txt")

        # 4) Overlay images
        vertex_png, edges_png = CellposeGraph.graph_overlay_paths(output_path)
        _luxor_safe() do
            CellposeGraph.render_graph_overlay_images(
                output_path, base_path * "_dataframe_edges.csv",
                base_path * "_dataframe_total_labels.csv", vertex_png, edges_png
            )
        end

        edges_orig_png = CellposeGraph.graph_edges_overlay_path_original(output_path)
        _luxor_safe() do
            CellposeGraph.render_edges_overlay_on_original(
                input_path, base_path * "_dataframe_edges.csv",
                base_path * "_dataframe_total_labels.csv", edges_orig_png
            )
        end

        voronoi_orig_png = CellposeGraph.voronoi_overlay_path_original(output_path)
        _luxor_safe() do
            CellposeGraph.render_voronoi_overlay_image(input_path, df_total, voronoi_orig_png)
        end

        @info "[CELLPOSE_JL] Segmentation completed: $output_path (found $(maximum(masks_int)) cells)"
        return output_path

    catch e
        @error "[CELLPOSE_JL] Segmentation failed" exception=(e, catch_backtrace())
        rethrow()
    end
end

end # module
