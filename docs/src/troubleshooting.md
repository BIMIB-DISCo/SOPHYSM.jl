# Troubleshooting

## ONNX model not found

The native Cellpose.jl pipeline requires an existing ONNX model file. Set `SophysmParams.model_path` (or the flat `model_path` keyword in `pipeline_config`) to the correct `.onnx` path.

## CUDA or GPU errors

Start with `use_gpu = false` to test the CPU path. Enable GPU execution only when a compatible NVIDIA GPU, CUDA libraries and the installed Cellpose.jl stack are configured correctly.

## J-Space does not start after segmentation

Check the returned `PipelineResult`:

```julia
result.jspace_ok
result.jspace_error
result.adjacency_path
result.n_nodes
```

A J-Space-stage error is captured in `jspace_error`; the segmentation may still have completed successfully. Check that the adjacency matrix exists and that `Config.toml` and `Parameters.toml` are valid.

## Conflicting graph paths

When `run_sophysm = true`, SOPHYSM generates the graph and sets `Config.Path_to_Graph` to that output. Do not supply a different `JSpaceConfig.Path_to_Graph` override. When `run_sophysm = false`, specify an existing graph path in the base Config TOML or as a `Path_to_Graph` override.

## Disconnected graph warning

If the generated adjacency matrix contains multiple connected components, SOPHYSM reports `n_components` and emits a warning. This is not necessarily a pipeline failure, but a simulation seeded in one component cannot spread into the other disconnected components.

## Optional Cellpose keywords are ignored

Cellpose-specific options such as `niter`, `cellprob_threshold`, `flow_threshold`, `min_size` and `max_size` are forwarded only if the installed Cellpose.jl API accepts them. If not, SOPHYSM logs a warning and continues without those options. Check the installed Cellpose.jl version and the pipeline log.

## ART and sequencing outputs are missing

The SOPHYSM pipeline defaults `Single_cell_noise` and `Alignment` to zero when those fields are not specified in the base Config TOML. Enable the appropriate J-Space output settings explicitly if sequencing/alignment outputs are required. ART is an external executable and must also be installed and available to the J-Space process.
