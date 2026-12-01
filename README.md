# SOPHYSM - SOlid tumors PHYlogentic Spatial Modeller

SOPHYSM is a software for spatial phylogenetic modeling of solid tumors. It integrates image-processing functionalities for the segmentation of histological slides, allowing the extraction of spatial and morphological information from microscopic images, thereby providing a better understanding of tumor architecture and cellular interactions in space. The analysis derived from the slides provides valuable input for spatial and phylogenetic simulations. Firstly, the software simulates the spatial dynamics of the cells as a continuous-time multi-type birth-death stochastic process on a graph employing different rules of interaction and an optimized Gillespie algorithm. After mimicking a spatial sampling of the tumor cells, SOPHYSM returns the phylogenetic tree of the sample and simulates the molecular evolution of the genome under the infinite-site models or a set of different substitution models. There is also the possibility to include indels.

## Resources

- The image-processing pipeline and watershed-based functionality is provided by the Julia package `JHistint.jl` available at the following GitHub repository: [JHistint Repository](https://github.com/niccolo99mandelli/JHistint.jl.git).
- The simulation of the spatial growth and the genomic evolution of the cell population and the experiment of sequencing the genome of the sampled cells is provided by the Julia package `J-Space.jl` available at the following GitHub repository at the `fix/optimization` branch: [J-Space Repository](https://github.com/BIMIB-DISCo/J-Space.jl).
- SOPHYSM also integrates the native Julia implementation of Cellpose through the `Cellpose.jl` package. This method provides deep-learning-based cell segmentation using ONNX models and is available at the following GitHub repository: [Cellpose.jl Repository](https://github.com/diegocividini/Cellpose.jl).

## Usage

The software provides a Julia-based graphical user interface (GUI) designed to facilitate the management of projects related to histological analysis and spatial cancer simulation. It offers a comprehensive set of features to streamline the handling of workspace and dedicated projects that store information and results associated with various case studies. The GUI provides a user-friendly interface to build workspace where you can create and manage projects, each dedicated to a specific case study. Projects serve as containers for storing data and results related to histological analysis and cancer spatial simulation.
The interface provides functionalities to upload histological slides to be segmented. Users can define configuration parameters for histological analysis, allowing for tailored and precise image processing. Image segmentation is a core feature, enabling users to extract meaningful regions of interest from uploaded images as cell or nuclei. For further information consult: [Julia Images Documentation - Watershed algorithm](https://juliaimages.org/v0.21/imagesegmentation/).


### Cellpose.jl Segmentation

In addition to the watershed-based segmentation provided by `JHistint.jl`, SOPHYSM integrates `Cellpose.jl`, a native Julia implementation of the Cellpose deep-learning segmentation algorithm.

Cellpose.jl performs cell segmentation using a pretrained ONNX model. Unlike the Python implementation of Cellpose, the segmentation process is executed directly in Julia and does not require Python at runtime.

To use Cellpose.jl from the SOPHYSM GUI:

1. Select `Cellpose.jl` as the segmentation method from the segmentation model selector.
2. Specify the path to a compatible ONNX model file in the Cellpose.jl settings.
3. Configure the segmentation parameters.
4. Start the segmentation process.

The ONNX model path must be explicitly specified by the user. SOPHYSM does not provide a machine-specific default model path, and the default value is an empty string. The selected model file must exist before segmentation can start.

The main Cellpose.jl parameters include:

- `Model path`: Path to the pretrained ONNX model file.
- `Diameter`: Estimated cell diameter in pixels. A value of `0.0` enables automatic diameter estimation.
- `Minimum-noise threshold`: Minimum region area used to distinguish valid cells from smaller noisy detections.
- `Maximum-noise threshold`: Maximum region area used to distinguish cells from larger noisy detections.
- `Use GPU`: Enables NVIDIA GPU acceleration when a compatible CUDA environment is available. CPU execution is supported when GPU acceleration is disabled.

After segmentation, SOPHYSM generates the segmentation image, cell information tables and the adjacency graph used by the spatial simulation pipeline.

For further details about the Cellpose algorithm, ONNX model requirements and advanced segmentation options, consult the [Cellpose.jl Repository](https://github.com/diegocividini/Cellpose.jl).

For watershed-based segmentation, users can define the following configuration parameters:

- `Grayscale-threshold`: Used to define the cutoff threshold for regions determined by the watershed algorithm.
- `Marker-Distance threshold`: Used to determine the maximum distance for generating markers related to nuclei or cells.
- `Minimum-noise threshold`: Used to establish the minimum threshold at which all areas with a surface area smaller than the threshold are eliminated and not considered for defining nuclei or cells.
- `Maximum-noise threshold`: Used to define the maximum threshold at which all areas with a surface area larger than the threshold are associated with nuclei or cells.

After segmentation, the detected regions can be organized into two spatial representations:

- `Graph-Based Segmentation`: This mode involves constructing an adjacency graph and its corresponding matrix using the powerful `JuliaImages` package (`imagesegmentation.jl`). This approach helps identify interconnections within the cell or nuclei.
- `Tessellation-Based Segmentation`: Users can create tessellations, optimizing spatial input according to the simulator's requirements, effectively partitioning the image for further analysis connected to spatial dynamics.

<!-- Once segmentation is complete, the simulation can be initiated to study the spatial distribution of cancerous elements.  -->
Once segmentation is complete, the resulting graph can be used to initialize a J-Space simulation. SOPHYSM provides two simulation workflows, described in the following section.

The results of the simulation are visualized, and users can explore them in a separate window. The Julia REPL terminal will provide tracking of the simulation steps. 

The GUI also provides capabilities for downloading a database of histological images. Image database management features can be accessed conveniently through the navigation bar. Users can define the collection of data to be downloaded based on the cancer type.


### Using Cellpose.jl through the SOPHYSM Pipeline API

Cellpose.jl can also be used programmatically through the SOPHYSM pipeline. In this case, SOPHYSM automatically calls the native Cellpose.jl implementation and generates the segmentation outputs and adjacency matrix.

For example, to perform segmentation without starting a J-Space simulation:

```julia
using SOPHYSM

cfg = pipeline_config(
    run_sophysm = true,
    run_jspace = false,
    img_path = "data/slide.tif",
    model_path = "Cellpose.jl/models/cpsam.onnx",
    output_path = "results/slide_seg.png",
    adj_matrix_out_path = "results/slide_jspace_adj.txt",
)

result = run_pipeline(cfg)
```

To run the combined segmentation and simulation workflow, set `run_jspace = true`. The J-Space configuration and parameter TOML files must also be available and correctly configured.

For more information about the available pipeline parameters, refer to the [Pipeline API documentation](/docs/src/pipeline-api.md).

### Running J-Space simulations from SOPHYSM

SOPHYSM integrates the J-Space simulator into its graphical interface, allowing users to launch spatial tumor simulations directly from a project.

After loading and processing a histological image, users can choose between two simulation workflows:

- **Simulate**: starts a J-Space simulation using the graph generated by the previously completed segmentation, the adjacency matrix of the image must already exist in the working directory.
- **Segment and Simulate**: runs the segmentation pipeline and automatically starts the J-Space simulation using the resulting adjacency graph.

**Important:** The combined `Segment and Simulate` workflow currently supports only the native `Cellpose.jl` segmentation method. Other segmentation methods are not supported by this combined operation.

The `Simulate` workflow can instead be used with an adjacency matrix generated by a previously completed segmentation, without requiring a new segmentation step.

The simulation is initialized through the `Start_J_Space_new` function of J-Space. SOPHYSM automatically prepares the simulation parameters and configuration files using the selected graph and the current project settings, based on the existing `Parameters.toml` and `Config.toml` files in J-Space. Only the parameter values explicitly specified by SOPHYSM are overwritten, while all other settings retain their original values from the existing files.

The initial number of cells (`N_starting_cells`) is automatically synchronized with the number of nodes in the adjacency matrix used for the simulation. Users do not normally need to set this parameter manually.

The effective configuration files are saved as `parameters_used.toml` and `config_used.toml`, allowing users to inspect the parameters used for each simulation.

Simulation outputs are stored in a dedicated folder in the project's working directory, using the format name [imagefilename]_jspace_output, [imagefilename]_jspace_plot and include the results generated by J-Space, such as the final cell configuration, phylogenetic information and molecular evolution data.

For further details about simulation parameters, output files and downstream analysis, refer to the [J-Space documentation](https://github.com/BIMIB-DISCo/J-Space.jl/blob/fix/optimization/README.md).

<table align="center">
    <tr>
      <td align="center">
        <img src="docs/img/sophysm_workspace.PNG" alt="Selecting workspace">
        <br>
        Select workspace Menu
      </td>
    </tr>
    <tr>
      <td align="center">
        <img src="docs/img/sophysm_newproject.PNG" alt="New Project">
        <br>
        New Project Dialog
      </td>
    </tr>
    <tr>
      <td align="center">
        <img src="docs/img/new/main_window_sophysm.PNG" alt="Main Window">
        <br>
        Main Window SOPHYSM
      </td>
    </tr>
    <tr>
      <td align="center">
        <img src="docs/img/new/models_dropdown.PNG" alt="Configuration Parameters">
        <br>
         Dropdown menu for Segmentation Models
      </td>
    </tr>
    <!-- <tr>
      <td align="center">
        <img src="docs/img/sophysm_config.PNG" alt="Configuration Parameters">
        <br>
         Dialog for Segmentation Parameters
      </td>
    </tr> -->
    <tr>
      <td align="center">
        <img src="docs/img/new/Cellposejl_param.png" alt="Selecting workspace">
        <br>
        Dialog for Cellpose.jl Segmentation Parameters
      </td>
    </tr>
    <!-- <tr>
      <td align="center">
        <img src="docs/img/sophysm_graph1.PNG" alt="Main Window - Segmentation Results">
        <br>
        Main Window SOPHYSM - Segmentation Results
      </td>
    </tr> -->
    <tr>
      <td align="center">
        <img src="docs/img/new/Segmentation_cellposejl_results.PNG" alt="Main Window - Segmentation Results">
        <br>
        Main Window SOPHYSM - Segmentation Results
      </td>
    </tr>
    <tr>
      <td align="center">
        <img src="docs/img/new/Spatial_evolution_1.PNG" alt="Main Window - Segmentation Results">
        <br>
         J-Space simulation - Spatial evolution
      </td>
    </tr>
    <tr>
      <td align="center">
        <img src="docs/img/new/Population_dynamics.PNG" alt="Main Window - Segmentation Results">
        <br>
        J-Space simulation - Population Dynamics
      </td>
    </tr>
    <!-- <tr>
      <td align="center">
        <img src="docs/img/sophysm_tessellation.PNG" alt="Main Window - Tessellation Results">
        <br>
        Main Window SOPHYSM - Tessellation Results
      </td>
    </tr> -->
    <!-- <tr>
      <td align="center">
        <img src="docs/img/sophysm_finalt.PNG" alt="Simulation Window - Spatial Dynamic Result">
        <br>
        Simulation Window - Spatial Dynamic Result
      </td>
    </tr> -->
    <!-- <tr>
      <td align="center">
        <img src="docs/img/sophysm_drivertree.PNG" alt="Simulation Window - Driver Tree">
        <br>
        Simulation Window - Driver Tree
      </td>
    </tr> -->
    <!-- <tr>
      <td align="center">
        <img src="docs/img/sophysm_phylotree.PNG" alt="Simulation Window - Phylogenetic Tree">
        <br>
        Simulation Window - Phylogenetic Tree
      </td>
    </tr> -->
    <tr>
      <td align="center">
        <img src="docs/img/new/sophysm_collectionTCGA.PNG" alt="Database Collection - Choose Collection Dialog">
        <br>
        Database Collection - Choose Collection Dialog
      </td>
    </tr>
 </table>

## Installation & Run

### Standard Julia installation

- Step 1 - Clone the SOPHYSM repository and all its required local dependencies.

Create a working directory and clone the following repositories:

```bash
mkdir SOPHYSM-workspace
cd SOPHYSM-workspace

git clone --branch development --single-branch https://github.com/BIMIB-DISCo/SOPHYSM.jl.git

git clone https://github.com/niccolo99mandelli/JHistint.jl.git

git clone --branch fix/optimization --single-branch https://github.com/BIMIB-DISCo/J-Space.jl.git

git clone --branch main --single-branch https://github.com/diegocividini/Cellpose.jl.git
```

The fix/optimization branch of J-Space is used for compatibility with the current SOPHYSM integration.

- Step 2 - go to the `SOPHYSM.jl/` folder where you cloned the repository:

- Step 3 - open Julia and run the following commands from the package manager view:

```julia
(@v1.xx) pkg > activate .
(SOPHYSM) pkg > dev PATH/TO/JHISTINT/Jhistint.jl
(SOPHYSM) pkg> dev PATH/TO/JSPACE/J-Space.jl
(SOPHYSM) pkg> dev PATH/TO/CELLOSEJL/Cellpose.jl
(SOPHYSM) pkg > instantiate
```

These commands link the local copies of JHistint.jl, J-Space.jl and Cellpose.jl to the SOPHYSM Julia environment. Their dependencies are installed through the SOPHYSM project.

- step 4 - return to the julia view and run

```julia
julia > using SOPHYSM
```

- Now SOPHYSM it's available in its environment. You can run the GUI just by typing:

```julia
julia > start_GUI()
```

### Cellpose.jl Model Setup

Cellpose.jl requires a pretrained ONNX model to perform image segmentation. The model is not included in the repository and must be obtained separately.

There are two possibilities:

**Option 1 - Export a model using the provided conversion script**

The Cellpose.jl repository provides a script to export a pretrained Cellpose model to ONNX format.

Python is required only for this conversion step, not for the execution of the native Julia segmentation pipeline.

First, install the official Cellpose Python package:

```bash
python -m pip install cellpose
```

Move to the Cellpose.jl directory and execute:

```
cd ../Cellpose.jl

python scripts/py_to_onnx.py --model cpsam --output models/
```

This generates the ONNX model, normally:

```
Cellpose.jl/
└── models/
    ├── cpsam.onnx
    └── cpsam.onnx.data
```

If the `.onnx.data` file is generated, keep it in the same directory as the corresponding `.onnx` file.

**Option 2 - Use an existing ONNX model**

Users can also provide an existing ONNX model, provided that it is compatible with Cellpose.jl. The model must expose the expected `flows_and_probs` output with shape `(1, 3, H, W)`.

**Configure the model path in SOPHYSM**

Before starting segmentation, specify the absolute path to the ONNX model in the Cellpose.jl settings of SOPHYSM.

For example, on Windows:

```
model_path = raw"C:\PATH\TO\CELLPOSEJL\Cellpose.jl\models\cpsam.onnx"
```

On Linux:

```
model_path = "/path/to/Cellposejl/Cellpose.jl/models/cpsam.onnx"
```

The model path must point to an existing `.onnx` file. SOPHYSM does not automatically select a model or use a machine-specific default path.

For more information about model conversion and supported ONNX configurations, refer to the [Cellpose.jl Repository](https://github.com/diegocividini/Cellpose.jl).

### Running SOPHYSM as a Julia App

SOPHYSM can also be installed as a Julia application and launched directly from the command line. This allows you to run the application without explicitly activating the environment, instantiating the dependencies, or importing the package with `using SOPHYSM`.

#### Initial setup

First, open Julia and activate the `SOPHYSM.jl` environment:

```julia
(@v1.xx) pkg> activate .
```

Then install the application using `app develop`. This creates the `sophysm` application and links it to the local copy of `SOPHYSM.jl`, so that the application uses the version currently under development:

```julia
(SOPHYSM) pkg> app develop C:\PATH\TO\SOPHYSM.jl
```

This needs to be done only when setting up the application or when changing the local development setup.

#### Add the Julia application directory to PATH

In order to run `sophysm` from any directory, add Julia's application directory to the user's `PATH`.

From PowerShell on Windows:

```powershell
[Environment]::SetEnvironmentVariable(
    "Path",
    [Environment]::GetEnvironmentVariable("Path", "User") + ";C:\Users\[your_user]\.julia\bin",
    "User"
)
```

Alternatively, `C:\Users\[your_user]\.julia\bin` can be added manually to the **User environment variables** in Windows.

After this configuration, the application can be launched from any directory simply with:

```powershell
sophysm
```

No `activate`, `instantiate`, or `using SOPHYSM` commands are required when launching the application this way.

#### Updating the application after code changes

If the SOPHYSM source code is modified without changing its `Project.toml`, the `sophysm` application can continue to be launched normally:

```powershell
sophysm
```

If the dependencies change, however, the SOPHYSM environment needs to be updated before launching the application again.

For example, if the `Project.toml` of a dependency such as `J-Space.jl` is modified by adding a new dependency, the SOPHYSM environment must be updated/resolved accordingly. From the `SOPHYSM.jl` directory, activate the environment and run:

```julia
(@v1.xx) pkg> activate .
(SOPHYSM) pkg> instantiate
```

Depending on the changes, it may also be necessary to run:

```julia
(SOPHYSM) pkg> update
```

or perform the corresponding `add`/`dev` operation if a new dependency has been introduced.

After the environment has been updated, the application can again be launched directly with:

```powershell
sophysm
```