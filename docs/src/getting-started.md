# Getting Started

This guide describes how to install SOPHYSM and its required source dependencies from scratch, prepare the Cellpose.jl ONNX model, start the graphical interface and run a segmentation or simulation workflow.

The installation procedure uses local checkouts of SOPHYSM, J-Space and Cellpose.jl. This ensures that SOPHYSM uses the package versions and interfaces expected by the integrated workflow.

## Requirements

Before starting, install the following software:

- **Julia 1.11 or newer**, recommended for the current development environment.
    
- **Git**, to clone the SOPHYSM and dependency repositories.
    
- **Python** (optional), only if you intend to export the ONNX model using the Cellpose.jl conversion script. Python is not required to run the native Cellpose.jl segmentation pipeline.
    
- A compatible **ONNX model file**, required for Cellpose.jl segmentation.
    
- An NVIDIA GPU and a compatible CUDA/cuDNN installation (optional). CPU execution is supported.
    
- **ART** (optional), if the selected J-Space configuration requires the generation of simulated sequencing reads.
    

## Get the source code

Create a directory in which to keep the three repositories. The following commands create a workspace containing the SOPHYSM application and its two main dependencies:

```bash
mkdir SOPHYSM-workspace
cd SOPHYSM-workspace

git clone --branch development --single-branch https://github.com/BIMIB-DISCo/SOPHYSM.jl.git

git clone --branch fix/optimization --single-branch https://github.com/BIMIB-DISCo/J-Space.jl.git

git clone --branch main --single-branch https://github.com/diegocividini/Cellpose.jl.git
```

The resulting directory structure should be:

```
SOPHYSM-workspace/
├── SOPHYSM.jl/
├── J-Space.jl/
└── Cellpose.jl/
```

**Important:** use the `fix/optimization` branch of J-Space for the current SOPHYSM integration. The workflow relies on the `Start_J_Space_new` interface. Do not replace this branch with another J-Space version unless compatibility with the pipeline has been verified.

The Cellpose.jl repository provides the native Julia implementation used by the SOPHYSM segmentation workflow.

## Configure and instantiate the SOPHYSM environment

SOPHYSM declares `Cellpose` and `J_Space` as direct dependencies. To ensure that Julia uses the local repositories cloned above, register them in the SOPHYSM environment with `Pkg.develop`.

Move into the SOPHYSM repository.

Start Julia with the SOPHYSM project active:

```bash
julia --project=.
```

or

```bash
julia
```
and 

```julia
pkg> activate .
```

Then in the Julia REPL, enter the Julia package manager by typing ], and execute:

```julia
# Use the local J-Space checkout
pkg> develop ../J-Space.jl
```
```julia
# Use the local Cellpose.jl checkout
pkg> develop ../Cellpose.jl
```
```julia
# Install and resolve all SOPHYSM dependencies
pkg> instantiate
```

These commands register the two local repositories as dependencies of SOPHYSM and install their required Julia packages in the active SOPHYSM environment.

You do not need to activate and instantiate the J-Space and Cellpose.jl projects separately when using them through SOPHYSM.

To check that the dependencies can be loaded:

```julia
using SOPHYSM
using J_Space
using Cellpose

@show pkgdir(J_Space)
@show pkgdir(Cellpose)
```

The displayed package directories should point to the local `J-Space.jl` and `Cellpose.jl` checkouts.

## Prepare the Cellpose.jl ONNX model

Cellpose.jl requires a compatible ONNX model to perform segmentation.

**The pretrained model is not included in the Cellpose.jl repository**, because of its size. Cloning the repository and instantiating its Julia dependencies is therefore not sufficient: the model file must also be obtained separately.

There are two possibilities.

### Option A: Export a model using the provided script

If Python is installed, install the official Cellpose Python package in the Python environment used for model conversion:

```bash
python -m pip install cellpose
```

Move to the Cellpose.jl repository:

```bash
cd ../Cellpose.jl
```

Run the provided conversion script:

```bash
python scripts/py_to_onnx.py --model cpsam --output models/
```

The script generates the ONNX model, normally:

```
Cellpose.jl/
└── models/
    ├── cpsam.onnx
    └── cpsam.onnx.data
```

The `.onnx.data` file is generated when required by the exported model and must remain alongside the corresponding ONNX file.

### Option B: Use an existing ONNX model

A compatible ONNX model can also be supplied directly. Place it in a directory of your choice and ensure that it has the output expected by Cellpose.jl (`flows_and_probs`, with shape `(1, 3, H, W)`).

### Configure the model path in SOPHYSM

The `model_path` parameter must point to an existing ONNX model file.

Its default value is an empty string, so the user must explicitly specify the location of the model before starting segmentation.

For example, on Windows:

```
model_path = raw"C:\path\to\SOPHYSM-workspace\Cellpose.jl\models\cpsam.onnx"
```

On Linux:

```
model_path = "/path/to/SOPHYSM-workspace/Cellpose.jl/models/cpsam.onnx"
```

The same path must be provided in the GUI or in the `SophysmParams` configuration when using the pipeline API.

## Optional: Configure GPU acceleration

Cellpose.jl supports CPU and NVIDIA GPU execution.

CPU execution does not require a CUDA installation and can be selected with:

```
use_gpu = false
```

For GPU execution, a compatible NVIDIA environment is required:

- CUDA Toolkit 11.8 or newer.
    
- cuDNN 8.9 or newer.
    
- A compatible NVIDIA GPU and driver.
    

GPU execution can be selected with:

```
use_gpu = true
```

For additional GPU configuration details, consult the [Cellpose.jl repository](https://github.com/diegocividini/Cellpose.jl).

## Optional: Install ART for sequencing-read simulation

J-Space can use ART to generate synthetic sequencing reads.

ART is an external executable and is not required for the basic spatial simulation workflow. Install it only when the selected J-Space configuration enables outputs that require ART, such as simulated single-cell sequencing reads.

Download and install ART from the [official ART website](https://www.niehs.nih.gov/research/resources/software/biostatistics/art/index.cfm), following the installation instructions for your operating system.

Make sure that the ART executable (for example, `art_illumina`) is available through the system `PATH`.

## Start the GUI from Julia

Return to the SOPHYSM repository:

```
cd ../SOPHYSM.jl
```

Start Julia with the SOPHYSM project active:

```
julia --project=.
```

Then launch the graphical interface:

```julia
using SOPHYSM
start_GUI()
```

The GUI is the recommended entry point for interactive workspace/project management, image inspection, segmentation and simulation.

See [GUI Workflow](gui-workflow.md) for instructions on using the application.

## Run SOPHYSM as a Julia application

The repository also declares a Julia application named `sophysm`. For a local development checkout, activate the SOPHYSM environment and register the application:

```julia
]
activate .
app develop .
```

Add Julia's application executable directory to the user `PATH` if necessary. On Windows this is commonly under:

```
C:\Users\<user>\.julia\bin\
```

Then launch the application from PowerShell:

```bash
sophysm
```

If SOPHYSM or its dependencies change, return to the SOPHYSM project and update the environment with `instantiate` (and, when needed, `update` or the appropriate `add`/`dev` command) before launching the application again.

## Choose a usage mode

|Goal|Recommended entry point|
|---|---|
|Open the interactive application, segment and inspect an image|`start_GUI()`|
|Segment an image and run J-Space in one Julia call|`run_pipeline` with `run_sophysm=true`, `run_jspace=true`|
|Generate segmentation and adjacency data only|`run_pipeline` with `run_sophysm=true`, `run_jspace=false`|
|Run J-Space using an existing adjacency matrix|`run_pipeline` with `run_sophysm=false`, `run_jspace=true`|

The combined **Segment and Simulate** workflow currently supports only the native `Cellpose.jl` segmentation method.

See [Pipeline API](pipeline-api.md) for the non-GUI workflow.

## Further information

The Getting Started guide provides the installation steps required to run SOPHYSM and its integrated workflows. For more detailed information about the underlying packages, consult their repositories:

- [J-Space.jl](https://github.com/BIMIB-DISCo/J-Space.jl)
    
- [Cellpose.jl](https://github.com/diegocividini/Cellpose.jl)
    
- [SOPHYSM.jl](https://github.com/BIMIB-DISCo/SOPHYSM.jl)