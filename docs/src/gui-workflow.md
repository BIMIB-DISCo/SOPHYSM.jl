# GUI Workflow

SOPHYSM's GUI organizes image analysis into workspaces and projects. A project stores the images and their segmentation/simulation outputs.

## 1. Select a workspace and create a project

At startup, SOPHYSM loads the configured workspace. Use **Change Workspace** to select another location. Create or open a project before importing histological images.

The workspace setting is persisted by SOPHYSM. On first launch, the application creates a default workspace under the user data directory.

## 2. Add a histological image

Use **Add Image** to import an image into the current project. SOPHYSM scans project folders for common image formats, including PNG, JPG/JPEG, TIFF and BMP.

Select the image to display it in the main window.

## 3. Choose a segmentation method

The GUI currently exposes the following method choices:

| GUI choice | Description |
|---|---|
| **JNet** | Uses a trained JNet model selected by the application. |
| **Graph** | Uses SOPHYSM's threshold/marker-based graph segmentation path. |
| **Cellpose** | Uses the Cellpose integration managed by SOPHYSM. |
| **Cellpose.jl** | Uses the native Julia Cellpose integration and an ONNX model. |

The available settings depend on the selected method. For Cellpose.jl, the ONNX model path must point to an existing model file. `diameter = 0` requests automatic diameter estimation in the native Cellpose.jl wrapper.

## 4. Run segmentation

Choose the method and configure its available parameters, then select **Segment**. The GUI starts the segmentation job asynchronously and polls its status. The resulting segmentation and graph/tessellation visualizations are displayed when available.

For the native Cellpose.jl workflow, SOPHYSM writes intermediate files such as the segmented PNG, label tables, tessellation images and adjacency-matrix files. See [Outputs](outputs.md).

## 5. Run J-Space

The GUI provides two J-Space actions:

- **Simulate** runs J-Space using the adjacency matrix already associated with the selected image. The corresponding `*_jspace_adj.txt` file must already exist, this is why the button is enabled only when SOPHYSM detects that file.
- **Segment and Simulate** invokes the combined pipeline, which performs segmentation and then passes the resulting adjacency matrix to J-Space. This workflow currently supports only the native `Cellpose.jl` segmentation method.

Other segmentation methods are available for standalone segmentation, but they cannot currently be used to launch
the combined segmentation and J-Space simulation workflow.

## 6. Inspect results

The GUI displays the segmentation and available graph/tessellation overlays. J-Space outputs are stored in the configured simulation output and plot directories. The effective J-Space configuration files are saved alongside the simulation outputs; see [Outputs](outputs.md).
