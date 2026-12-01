# Example: Image-to-Simulation Pipeline

This example shows the programmatic path from an input histological image to a J-Space simulation.

## Input files

Prepare:

- a histological image, for example `data/slide.tif`;
- a Cellpose.jl-compatible ONNX model, for example `models/cpsam.onnx`;
- the J-Space `Parameters.toml` and `Config.toml` templates.

## Build and run the pipeline

```julia
using SOPHYSM

cfg = pipeline_config(
    run_sophysm = true,
    run_jspace = true,
    img_path = "data/slide.tif",
    model_path = "models/cpsam.onnx",
    output_path = "results/slide_seg.png",
    adj_matrix_out_path = "results/slide_jspace_adj.txt",
    param_toml_path = "Parameters.toml",
    config_toml_path = "Config.toml",
    use_gpu = false,
    diameter = 0.0,
    min_threshold = 50.0f0,
    max_threshold = 1000.0f0,
    Model = "hvoter",
    Max_time = 1000.0,
    rate_birth = 0.2,
)

result = run_pipeline(cfg)
```

The J-Space options in this example override only `Model`, `Max_time` and `rate_birth`. Other J-Space fields remain as defined in the base TOML templates.

## Inspect the pipeline result

```julia
if result.jspace_ok === true
    println("J-Space output: ", result.jspace_dir)
elseif result.jspace_ok === false
    @error "J-Space stage failed" result.jspace_error
else
    println("J-Space was not requested")
end

println("Detected graph nodes: ", result.n_nodes)
println("Detected graph edges: ", result.n_edges)
```

The effective J-Space configuration copies are saved in the J-Space files output directory and can be inspected after execution.
