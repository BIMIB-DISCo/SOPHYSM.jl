# SOPHYSM.jl Documentation

SOPHYSM (SOlid tumors PHYlogentic Spatial Modeller) is a Julia application for processing histological images and using the resulting cell-level spatial information to initialize tumor simulations with [J-Space.jl](https://github.com/BIMIB-DISCo/J-Space.jl).

The package provides two complementary ways to use the software:

- **Graphical user interface (GUI):** workspace and project management, image loading, segmentation, tessellation and simulation controls.
- **Programmatic pipeline API:** a Julia API to run segmentation and J-Space simulation in one call, to run only one of the two stages, and to override selected segmentation and J-Space parameters while preserving unspecified values from the existing TOML configuration files.

## Documentation map

```@contents
Pages = [
    "getting-started.md",
    "gui-workflow.md",
    "pipeline-api.md",
    "pipeline-configuration.md",
    "outputs.md",
    "troubleshooting.md",
    "examples/end-to-end.md",
    "examples/pipeline-modes.md",
    "api.md",
]
Depth = 2
```

## Main components

| Component | Responsibility |
|---|---|
| SOPHYSM GUI | Workspace, project and image workflow. |
| Image segmentation | Graph-based segmentation, JNet, Cellpose and Cellpose.jl workflows available in the application. |
| Pipeline API | Orchestrates native Cellpose.jl segmentation, adjacency-matrix preparation and J-Space execution. |
| J-Space.jl | Spatial clonal dynamics, sampling, phylogenetic reconstruction and molecular evolution. |
| JHistint.jl | A dependency integrated in the wider SOPHYSM application; see the implementation note in [Pipeline API](pipeline-api.md) for the exact components used by `run_pipeline`. |

## Related projects

- [J-Space.jl](https://github.com/BIMIB-DISCo/J-Space.jl) — tumor growth and molecular evolution simulator.
- [JHistint.jl](https://github.com/niccolo99mandelli/JHistint.jl) — image-processing and histological-image integration package.
- [Documenter.jl](https://documenter.juliadocs.org/stable/) — documentation generator used to build this site.
