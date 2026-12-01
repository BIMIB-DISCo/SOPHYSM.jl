import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Controls.Basic
import jlqml
import "../common" as Common

// Re-openable viewer for the last successful J-Space workflow result.
Item {
    id: root

    property bool isDarkTheme: true
    property string outputDir: ""
    property string nodeMetadataPath: ""
    property string inputImagePath: ""
    property var snapshotTimes: []
    property int selectedSnapshotIndex: 0
    property string spatialImagePath: ""
    property string populationImagePath: ""
    property bool hasSpatial: false
    property bool hasPopulation: false
    property bool renderPending: false
    property string activeTab: "spatial"
    property string statusMessage: ""
    property int imageRefreshToken: 0

    function openFor(outDir, metadataPath, imagePath) {
        outputDir = String(outDir || "");
        nodeMetadataPath = String(metadataPath || "");
        inputImagePath = String(imagePath || "");
        imageRefreshToken += 1;
        renderPending = false;
        snapshotRenderPoller.stop();
        statusMessage = "Loading simulation outputs…";

        var renderFirstSnapshot = false;
        try {
            var info = JSON.parse(Julia.get_simulation_viewer_info(outputDir, nodeMetadataPath));
            snapshotTimes = info.times || [];
            hasSpatial = Boolean(info.has_spatial);
            hasPopulation = Boolean(info.has_population);
            activeTab = (!hasSpatial && hasPopulation) ? "population" : "spatial";
            selectedSnapshotIndex = 0;
            spatialImagePath = info.first_spatial_plot_path || "";
            populationImagePath = info.population_plot_path || "";

            if (hasPopulation && !populationImagePath) {
                try {
                    populationImagePath = Julia.render_population_dynamics(outputDir);
                } catch (renderError) {
                    Julia.log_message("@warning", "Population chart could not be rendered: " + renderError);
                }
            }
            renderFirstSnapshot = hasSpatial && !spatialImagePath;

            if (hasSpatial && hasPopulation)
                statusMessage = "Spatial snapshots and population dynamics are available.";
            else if (hasSpatial)
                statusMessage = "Spatial snapshots are available; population-count data were not found.";
            else if (hasPopulation)
                statusMessage = "Population dynamics are available; spatial metadata or snapshots are missing.";
            else
                statusMessage = "No supported simulation outputs were found in this directory.";
        } catch (e) {
            hasSpatial = false;
            hasPopulation = false;
            snapshotTimes = [];
            spatialImagePath = "";
            populationImagePath = "";
            statusMessage = "Unable to load simulation results: " + e;
            Julia.log_message("@error", statusMessage);
        }

        resultsPopup.open();
        if (renderFirstSnapshot)
            requestSnapshot(0);
    }

    function requestSnapshot(index) {
        if (!hasSpatial || index < 0 || index >= snapshotTimes.length || renderPending)
            return;

        selectedSnapshotIndex = index;
        var time = Number(snapshotTimes[index]);
        renderPending = true;
        statusMessage = "Rendering spatial snapshot at t = " + time + "…";

        try {
            var result = Julia.start_spatial_snapshot_render(outputDir, nodeMetadataPath, time);
            if (result === "BUSY")
                statusMessage = "A spatial snapshot is already being rendered; waiting for it to finish…";
            snapshotRenderPoller.start();
        } catch (e) {
            renderPending = false;
            statusMessage = "Unable to start snapshot rendering: " + e;
            Julia.log_message("@error", statusMessage);
        }
    }

    function currentSnapshotTime() {
        if (!snapshotTimes || snapshotTimes.length === 0)
            return "—";
        return Number(snapshotTimes[selectedSnapshotIndex]).toFixed(2);
    }

    Popup {
        id: resultsPopup
        parent: Overlay.overlay
        anchors.centerIn: Overlay.overlay
        modal: true
        dim: true
        focus: true
        closePolicy: Popup.CloseOnEscape
        width: Math.min(1280, Overlay.overlay ? Overlay.overlay.width * 0.95 : 1180)
        height: Math.min(920, Overlay.overlay ? Overlay.overlay.height * 0.93 : 860)
        padding: 0

        background: Rectangle {
            color: "#1e2229"
            radius: 10
            border.color: "#444c58"
            border.width: 1
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 18
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Common.DialogHeader {
                    Layout.fillWidth: true
                    title: "J-Space simulation results"
                    description: root.inputImagePath !== ""
                                 ? "Results for " + root.inputImagePath.replace(/\\/g, "/").split("/").pop()
                                 : "Explore spatial evolution and population dynamics from the completed simulation."
                }

                Common.Button {
                    text: "Close"
                    buttonWidth: 88
                    buttonHeight: 34
                    isDarkTheme: true
                    onClicked: resultsPopup.close()
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: "#3b424d"
            }

            Label {
                Layout.fillWidth: true
                text: root.statusMessage
                color: "#b9c3d0"
                wrapMode: Text.WordWrap
                font.pixelSize: 11
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Common.Button {
                    text: "Spatial evolution"
                    buttonWidth: 164
                    buttonHeight: 34
                    isDarkTheme: true
                    isHighlighted: root.activeTab === "spatial"
                    enabled: root.hasSpatial
                    onClicked: root.activeTab = "spatial"
                }
                Common.Button {
                    text: "Population dynamics"
                    buttonWidth: 184
                    buttonHeight: 34
                    isDarkTheme: true
                    isHighlighted: root.activeTab === "population"
                    enabled: root.hasPopulation
                    onClicked: root.activeTab = "population"
                }
                Item { Layout.fillWidth: true }
                Label {
                    text: (root.hasSpatial ? root.snapshotTimes.length + " spatial snapshots" : "No spatial snapshots")
                    color: "#909aa8"
                    font.pixelSize: 10
                    visible: root.activeTab === "spatial"
                }
            }

            StackLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                currentIndex: root.activeTab === "spatial" ? 0 : 1

                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    ColumnLayout {
                        anchors.fill: parent
                        spacing: 10

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2
                                Label {
                                    text: "Spatial evolution"
                                    color: "#f1f3f6"
                                    font.bold: true
                                    font.pixelSize: 15
                                }
                                Label {
                                    text: root.hasSpatial && root.snapshotTimes.length > 0
                                          ? "Simulation time: t = " + root.currentSnapshotTime()
                                          : "Spatial snapshot data are not available for this run."
                                    color: "#9da7b4"
                                    font.pixelSize: 11
                                }
                            }
                            Common.Button {
                                text: "‹ Previous"
                                buttonWidth: 104
                                buttonHeight: 32
                                isDarkTheme: true
                                enabled: root.hasSpatial && root.selectedSnapshotIndex > 0 && !root.renderPending
                                onClicked: root.requestSnapshot(root.selectedSnapshotIndex - 1)
                            }
                            Common.Button {
                                text: "Next ›"
                                buttonWidth: 88
                                buttonHeight: 32
                                isDarkTheme: true
                                isHighlighted: true
                                enabled: root.hasSpatial && root.selectedSnapshotIndex < root.snapshotTimes.length - 1 && !root.renderPending
                                onClicked: root.requestSnapshot(root.selectedSnapshotIndex + 1)
                            }
                        }

                        Slider {
                            id: snapshotSlider
                            Layout.fillWidth: true
                            from: 0
                            to: Math.max(0, root.snapshotTimes.length - 1)
                            stepSize: 1
                            snapMode: Slider.SnapAlways
                            value: root.selectedSnapshotIndex
                            enabled: root.hasSpatial && root.snapshotTimes.length > 1 && !root.renderPending
                            onMoved: root.requestSnapshot(Math.round(value))
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            color: "#15191f"
                            radius: 8
                            border.color: "#3b424d"
                            clip: true

                            Image {
                                anchors.fill: parent
                                anchors.margins: 10
                                source: root.spatialImagePath !== "" ? root.localImageUrl(root.spatialImagePath) : ""
                                fillMode: Image.PreserveAspectFit
                                asynchronous: true
                                cache: false
                                visible: root.spatialImagePath !== ""
                            }

                            BusyIndicator {
                                anchors.centerIn: parent
                                running: root.renderPending
                                visible: running
                            }

                            Label {
                                anchors.centerIn: parent
                                width: parent.width * 0.76
                                horizontalAlignment: Text.AlignHCenter
                                wrapMode: Text.WordWrap
                                visible: (!root.hasSpatial || root.spatialImagePath === "") && !root.renderPending
                                color: "#aeb8c5"
                                text: root.hasSpatial
                                      ? "The selected spatial snapshot has not been rendered yet. Use the timeline controls to request a snapshot."
                                      : "Spatial visualization is unavailable. It requires spatial_snapshots.csv and the Cellpose node-metadata CSV. Re-run Cellpose.jl segmentation to generate node coordinates."
                            }
                        }

                        Label {
                            Layout.fillWidth: true
                            text: "Map coordinates use the original Cellpose centroid positions (pixels). Healthy, Tumor and Empty nodes are shown with different colors."
                            color: "#8994a3"
                            wrapMode: Text.WordWrap
                            font.pixelSize: 10
                        }
                    }
                }

                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    ColumnLayout {
                        anchors.fill: parent
                        spacing: 10

                        Label {
                            Layout.fillWidth: true
                            text: "Population dynamics"
                            color: "#f1f3f6"
                            font.bold: true
                            font.pixelSize: 15
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            color: "#15191f"
                            radius: 8
                            border.color: "#3b424d"
                            clip: true

                            Image {
                                anchors.fill: parent
                                anchors.margins: 10
                                source: root.populationImagePath !== "" ? root.localImageUrl(root.populationImagePath) : ""
                                fillMode: Image.PreserveAspectFit
                                asynchronous: true
                                cache: false
                                visible: root.hasPopulation && root.populationImagePath !== ""
                            }

                            Label {
                                anchors.centerIn: parent
                                width: parent.width * 0.76
                                horizontalAlignment: Text.AlignHCenter
                                wrapMode: Text.WordWrap
                                visible: !root.hasPopulation
                                color: "#aeb8c5"
                                text: "Population dynamics are unavailable. The J-Space output directory does not contain subpop_counts.csv."
                            }
                        }

                        Label {
                            Layout.fillWidth: true
                            text: "Population counts are read from the J-Space subpop_counts.csv output."
                            color: "#8994a3"
                            wrapMode: Text.WordWrap
                            font.pixelSize: 10
                        }
                    }
                }
            }
        }
    }

    function localImageUrl(path) {
        if (!path || path.length === 0)
            return "";
        var normalized = String(path).replace(/\\/g, "/");
        if (normalized.length > 2 && normalized[1] === ":" && normalized[2] === "/")
            normalized = "/" + normalized;
        if (!normalized.startsWith("/") && !normalized.startsWith("file://"))
            normalized = "/" + normalized;
        if (!normalized.startsWith("file://"))
            normalized = "file://" + normalized;
        return encodeURI(normalized).replace(/#/g, "%23") + "?v=" + root.imageRefreshToken;
    }

    Timer {
        id: snapshotRenderPoller
        interval: 180
        repeat: true
        running: false

        onTriggered: {
            var raw = "";
            try {
                raw = Julia.check_spatial_snapshot_render_status();
            } catch (e) {
                stop();
                root.renderPending = false;
                root.statusMessage = "Unable to check snapshot rendering: " + e;
                Julia.log_message("@error", root.statusMessage);
                return;
            }
            if (!raw || raw === "")
                return;

            stop();
            root.renderPending = false;
            try {
                var result = JSON.parse(raw);
                if (result.ok) {
                    root.spatialImagePath = result.path;
                    root.statusMessage = "Spatial snapshot at t = " + result.time + " rendered.";
                } else {
                    root.statusMessage = "Spatial snapshot rendering failed: " + result.error;
                    Julia.log_message("@error", root.statusMessage);
                }
            } catch (e) {
                root.statusMessage = "Invalid snapshot-render response: " + e;
            }
        }
    }

    Connections {
        target: resultsPopup
        function onClosed() {
            snapshotRenderPoller.stop();
            root.renderPending = false;
        }
    }
}
