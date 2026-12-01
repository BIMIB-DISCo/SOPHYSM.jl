# API Reference

SOPHYSM exposes a GUI entry point, a programmatic segmentation/simulation pipeline and lower-level helpers used by the interactive application.

The recommended API for non-GUI image-to-simulation workflows is `run_pipeline` together with `pipeline_config` or `PipelineConfig`.

## GUI entry point

```@docs
SOPHYSM.start_GUI
```

## Pipeline API

### Main execution and result

```@docs
SOPHYSM.run_pipeline
SOPHYSM.PipelineResult
```

### Configuration constructors and types

```@docs
SOPHYSM.pipeline_config
SOPHYSM.PipelineConfig
SOPHYSM.SophysmParams
SOPHYSM.JSpaceConfig
SOPHYSM.JSpaceParams
```

### Adjacency matrix utility

```@docs
SOPHYSM.read_adjacency
```

## GUI and interactive helpers

These functions are exported, but they are primarily intended for GUI integration. For a standalone, non-GUI image-to-simulation workflow, prefer `run_pipeline`.

```@docs
SOPHYSM.run_segmentation_pure
SOPHYSM.start_async_job
SOPHYSM.check_job_status
SOPHYSM.start_tessellation
```
