using Documenter
using SOPHYSM

makedocs(
    modules = [SOPHYSM],
    sitename = "SOPHYSM.jl Documentation",
    authors = "SOPHYSM developers",
    format = Documenter.HTML(
        prettyurls = get(ENV, "CI", "false") == "true",
    ),
    pages = [
        "Home" => "index.md",
        "Getting Started" => "getting-started.md",
        "User Guide" => [
            "GUI Workflow" => "gui-workflow.md",
            "Pipeline API" => "pipeline-api.md",
            "Pipeline Configuration" => "pipeline-configuration.md",
            "Outputs" => "outputs.md",
            "Troubleshooting" => "troubleshooting.md",
        ],
        "Examples" => [
            "End-to-end Image-to-Simulation" => "examples/end-to-end.md",
            "Segmentation-only and Simulation-only" => "examples/pipeline-modes.md",
        ],
        "API Reference" => "api.md",
    ],
    # Keep this at :none initially. Switch to :exports after the source
    # docstrings listed in docstrings-to-add.md have been added and checked.
    checkdocs = :none,
)
