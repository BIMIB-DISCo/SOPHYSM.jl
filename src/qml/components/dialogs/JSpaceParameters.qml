import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Controls.Basic
import QtQuick.Dialogs
import jlqml
import "../common" as Common

// J-Space configuration dialog, styled consistently with SOPHYSM's reusable
// dialog components. It remains an Item so it can be instantiated alongside
// the other Dialogs.* components in SOPHYSM.qml.
Item {
    id: root

    property bool isDarkTheme: true
    property var settings: ({ "Parameters": ({}), "Config": ({}) })
    property var defaults: ({ "Parameters": ({}), "Config": ({}) })
    // Only edited fields are sent to Julia, unedited TOML values remain intact.
    property var overrides: ({ "Parameters": ({}), "Config": ({}) })
    // Last successfully applied configuration.
    property var committedSettings: ({ "Parameters": ({}), "Config": ({}) })
    property var committedOverrides: ({ "Parameters": ({}), "Config": ({}) })
    property bool loaded: false
    property string loadError: ""
    property var validationErrors: ({})
    property string validationMessage: ""
    property int fieldColumns: formPopup.width >= 920 ? 3 : (formPopup.width >= 640 ? 2 : 1)

    readonly property bool hasValidationErrors: Object.keys(root.validationErrors).length > 0

    signal settingsApplied(string settingsJson)

    function cloneObject(value) {
        return JSON.parse(JSON.stringify(value));
    }

    function openForm() {
        if (!loaded)
            loadTomlDefaults();

        validationErrors = ({});
        validationMessage = "";
        formPopup.open();

        Qt.callLater(function() {
            root.revalidateAllFields();
        });
    }

    function open() { openForm(); }
    function close() { formPopup.close(); }

    function loadTomlDefaults() {
        try {
            var raw = Julia.get_jspace_form_defaults_json();
            var parsed = JSON.parse(raw);
            defaults = parsed;
            settings = cloneObject(parsed);
            overrides = { "Parameters": ({}), "Config": ({}) };
            committedSettings = cloneObject(parsed);
            committedOverrides = { "Parameters": ({}), "Config": ({}) };
            loaded = true;
            loadError = "";
        } catch (e) {
            loadError = "Unable to load J-Space TOML defaults: " + e;
            Julia.log_message("@error", loadError);
            defaults = { "Parameters": ({}), "Config": ({}) };
            settings = cloneObject(defaults);
            committedSettings = cloneObject(defaults);
            committedOverrides = { "Parameters": ({}), "Config": ({}) };
            loaded = false;
        }
    }

    function value(top, section, key, fallback) {
        if (settings && settings[top] && settings[top][section] &&
                settings[top][section][key] !== undefined &&
                settings[top][section][key] !== null)
            return settings[top][section][key];
        return fallback;
    }

    function defaultValue(top, section, key) {
        if (defaults && defaults[top] && defaults[top][section] &&
                defaults[top][section][key] !== undefined)
            return defaults[top][section][key];
        return undefined;
    }

    function setValue(top, section, key, newValue) {

        // Update only the selected setting in place.
        if (!settings[top])
            settings[top] = {};

        if (!settings[top][section])
            settings[top][section] = {};

        settings[top][section][key] = newValue;

        // Update the overrides independently.
        var changed = cloneObject(overrides);

        if (!changed[top])
            changed[top] = {};

        if (!changed[top][section])
            changed[top][section] = {};

        var original = defaultValue(top, section, key);

        if (original !== undefined &&
                JSON.stringify(original) === JSON.stringify(newValue)) {

            delete changed[top][section][key];

        } else {

            changed[top][section][key] = newValue;
        }

        overrides = changed;
    }

    function parseList(text, integerValues) {
        var trimmed = String(text).trim();

        if (trimmed === "") {
            return {
                valid: true,
                values: [],
                message: ""
            };
        }
        var parts = trimmed.split(",");
        var result = [];

        for (var i = 0; i < parts.length; ++i) {
            var token = parts[i].trim();

            if (token === "") {
                return {
                    valid: false,
                    values: [],
                    message: "Empty value at position " + (i + 1) + "."
                };
            }

            var n = Number(token)

            if (!isFinite(n)){
                return {
                    valid: false,
                    values: [],
                    message: "Invalid value '" + token +
                            "' at position " + (i + 1) + "."
                };
            }
                


            result.push(integerValues ? Math.round(n) : n);
        }
        return {
            valid: true,
            values: result,
            message: ""
        };
    }

    function listText(top, section, key, fallback) {
        var v = value(top, section, key, fallback || []);
        return Array.isArray(v) ? v.join(", ") : String(v);
    }

    function numericValue(top, section, key, field, integerValues) {
        var raw = String(field.text).trim();
        var n = Number(raw);

        var id = validationKey(top, section, key);
        
        if (field.text.trim() === "" || !isFinite(n) || (integerValues && !Number.isInteger(n))){
            setFieldValidationError( id, "Invalid value for " + key + ". Enter a valid " +
                (integerValues ? "integer." : "number.")
            );
            return false;
        }

        clearFieldValidationError(id);

        setValue(top, section, key, integerValues ? Math.round(n) : n);

        return true;
    }

    function updateListIfChanged(top, section, key, field, integerValues) {

        var id = root.validationKey(top, section, key);

        var parsed = root.parseList(
            field.text,
            integerValues
        );

        if (!parsed.valid) {

            root.setFieldValidationError(
                id,
                "Invalid list for " + key + ": " + parsed.message
            );

            return false;
        }

        // Clear only the error associated with this field.
        root.clearFieldValidationError(id);

        var current = root.value(top, section, key, []);

        if (JSON.stringify(parsed.values) !== JSON.stringify(current)) {
            root.setValue(top, section, key, parsed.values);
        }

        return true;
    }

    function revalidateAllFields() {

        var errors = ({});

        function checkNumber(top, section, key, field, integerValues) {

            var raw = String(field.text).trim();
            var n = Number(raw);

            if (raw === "" || !isFinite(n) ||
                    (integerValues && Math.floor(n) !== n)) {

                errors[root.validationKey(top, section, key)] =
                    "Invalid value for " + key + ". Enter a valid " +
                    (integerValues ? "integer." : "number.");
            }
        }

        function checkList(top, section, key, field, integerValues) {

            var parsed = root.parseList(field.text, integerValues);

            if (!parsed.valid) {
                errors[root.validationKey(top, section, key)] =
                    "Invalid list for " + key + ": " + parsed.message;
            }
        }

        // Spatial dynamics
        checkNumber("Parameters", "Dynamic", "Max_time", maxTime, false);
        checkNumber("Parameters", "Dynamic", "rate_birth", birthRate, false);
        checkNumber("Parameters", "Dynamic", "rate_birth_tumor", tumorBirthRate, false);
        checkNumber("Parameters", "Dynamic", "rate_death", deathRate, false);
        checkNumber("Parameters", "Dynamic", "rate_migration", migrationRate, false);
        checkNumber("Parameters", "Dynamic", "subpopulation_dt", subpopulationDt, false);
        checkNumber("Parameters", "Dynamic", "drive_mut_rate", driverRate, false);
        checkNumber("Parameters", "Dynamic", "average_driver_mut_rate", driverMean, false);
        checkNumber("Parameters", "Dynamic", "std_driver_mut_rate", driverSd, false);

        checkList("Parameters", "Dynamic", "t_bottleneck", bottleneckTimes, false);
        checkList("Parameters", "Dynamic", "ratio_bottleneck", bottleneckRatios, false);

        checkList("Config", "Config", "Initial_tumor_nodes", initialTumorNodes, true);

        // Sampling
        checkNumber("Parameters", "Sampling", "num_cell", sampleCount, true);
        checkNumber("Parameters", "Sampling", "pos_center", sampleCenter, true);
        checkNumber("Parameters", "Sampling", "radius_sampling", sampleRadius, true);

        // Molecular evolution
        checkNumber("Parameters", "MolecularEvolution", "length_genome", genomeLength, true);
        checkNumber("Parameters", "MolecularEvolution", "neut_mut_rate", neutralRate, false);
        checkNumber("Parameters", "MolecularEvolution", "indel_rate", indelRate, false);
        checkNumber("Parameters", "MolecularEvolution", "mut_rate_avg", mutRateAvg, false);
        checkNumber("Parameters", "MolecularEvolution", "ratio_background_signature", backgroundRatio, false);

        // Bulk experiment
        checkNumber("Parameters", "BulkExperiment", "coverage", coverage, false);
        checkNumber("Parameters", "BulkExperiment", "FP", fp, false);
        checkNumber("Parameters", "BulkExperiment", "FN", fn, false);

        // ART
        checkNumber("Parameters", "ART", "len_read", readLength, true);
        checkNumber("Parameters", "ART", "tot_num_reads", totalReads, true);
        checkNumber("Parameters", "ART", "paired_end", pairedEnd, true);
        checkNumber("Parameters", "ART", "mate_pair", matePair, true);
        checkNumber("Parameters", "ART", "mean_fragsize", meanFragment, true);
        checkNumber("Parameters", "ART", "std_fragsize", sdFragment, true);

        // Configuration
        checkNumber("Config", "Config", "seed", seed, true);
        checkNumber("Config", "Config", "generate_reference", generateReference, true);
        checkNumber("Config", "Config", "Tree_Driver_Configure", driverTreeConfig, true);

        checkList("Config", "FileOutputPlot", "Time_of_sampling", samplingTimes, false);

        // Replace the entire error dictionary with the current validation state.
        root.validationErrors = errors;
        root.refreshValidationMessage();

        return Object.keys(errors).length === 0;
    }

    

    function updateStringIfChanged(top, section, key, field) {
        var next = String(field.text).trim();
        if (next !== String(value(top, section, key, "")))
            setValue(top, section, key, next);
    }

    function validationKey(top, section, key) {
        return top + "." + section + "." + key;
    }

    function refreshValidationMessage() {
        var keys = Object.keys(root.validationErrors);
        var count = keys.length;

        // root.validationMessage = keys.length > 0
        //         ? root.validationErrors[keys[0]]
        //         : "";
        if (count === 0) {
            root.validationMessage = "";
        } else if (count === 1) {
            root.validationMessage = root.validationErrors[keys[0]];
        } else {
            root.validationMessage =
                "Several parameters contain invalid values. " +
                "Correct the highlighted fields before applying.";
        }
    }

    function setFieldValidationError(id, message) {
        var updated = JSON.parse(
            JSON.stringify(root.validationErrors)
        );

        updated[id] = message;
        root.validationErrors = updated;

        root.refreshValidationMessage();
    }

    function clearFieldValidationError(id) {
        var updated = JSON.parse(
            JSON.stringify(root.validationErrors)
        );

        delete updated[id];
        root.validationErrors = updated;

        root.refreshValidationMessage();
    }

    function hasFieldError(top, section, key) {
        var id = root.validationKey(top, section, key);
        return root.validationErrors[id] !== undefined;
    }


    function discardUnappliedChanges() {

        // Restore the last successfully applied configuration.
        settings = cloneObject(committedSettings);
        overrides = cloneObject(committedOverrides);

        // Remove all validation errors from the discarded draft.
        validationErrors = ({});
        validationMessage = "";
    }


    function applyAndClose() {

        if (!root.revalidateAllFields())
            return false;

        try {
            // Commit every editor explicitly: this does not depend on whether
            // the focused TextField emitted editingFinished before the click.
            numericValue("Parameters", "Dynamic", "Max_time", maxTime, false);
            numericValue("Parameters", "Dynamic", "rate_birth", birthRate, false);
            numericValue("Parameters", "Dynamic", "rate_birth_tumor", tumorBirthRate, false);
            numericValue("Parameters", "Dynamic", "rate_death", deathRate, false);
            numericValue("Parameters", "Dynamic", "rate_migration", migrationRate, false);
            numericValue("Parameters", "Dynamic", "subpopulation_dt", subpopulationDt, false);
            numericValue("Parameters", "Dynamic", "drive_mut_rate", driverRate, false);
            numericValue("Parameters", "Dynamic", "average_driver_mut_rate", driverMean, false);
            numericValue("Parameters", "Dynamic", "std_driver_mut_rate", driverSd, false);
            updateListIfChanged("Parameters", "Dynamic", "t_bottleneck", bottleneckTimes, false);
            updateListIfChanged("Parameters", "Dynamic", "ratio_bottleneck", bottleneckRatios, false);
            updateListIfChanged("Config", "Config", "Initial_tumor_nodes", initialTumorNodes, true);

            numericValue("Parameters", "Sampling", "num_cell", sampleCount, true);
            numericValue("Parameters", "Sampling", "pos_center", sampleCenter, true);
            numericValue("Parameters", "Sampling", "radius_sampling", sampleRadius, true);
            numericValue("Parameters", "MolecularEvolution", "length_genome", genomeLength, true);
            numericValue("Parameters", "MolecularEvolution", "neut_mut_rate", neutralRate, false);
            numericValue("Parameters", "MolecularEvolution", "indel_rate", indelRate, false);
            numericValue("Parameters", "MolecularEvolution", "mut_rate_avg", mutRateAvg, false);
            numericValue("Parameters", "MolecularEvolution", "ratio_background_signature", backgroundRatio, false);
            numericValue("Parameters", "BulkExperiment", "coverage", coverage, false);
            numericValue("Parameters", "BulkExperiment", "FP", fp, false);
            numericValue("Parameters", "BulkExperiment", "FN", fn, false);
            updateStringIfChanged("Parameters", "ART", "profile", artProfile);
            numericValue("Parameters", "ART", "len_read", readLength, true);
            numericValue("Parameters", "ART", "tot_num_reads", totalReads, true);
            numericValue("Parameters", "ART", "paired_end", pairedEnd, true);
            numericValue("Parameters", "ART", "mate_pair", matePair, true);
            numericValue("Parameters", "ART", "mean_fragsize", meanFragment, true);
            numericValue("Parameters", "ART", "std_fragsize", sdFragment, true);
            numericValue("Config", "Config", "seed", seed, true);
            numericValue("Config", "Config", "generate_reference", generateReference, true);
            numericValue("Config", "Config", "Tree_Driver_Configure", driverTreeConfig, true);
            updateListIfChanged("Config", "FileOutputPlot", "Time_of_sampling", samplingTimes, false);

            // Final validation
            if (!root.revalidateAllFields())
                return false;

            // Save the new committed configuration.
            committedSettings = cloneObject(settings);
            committedOverrides = cloneObject(overrides);

            // Notify the main GUI.
            settingsApplied(JSON.stringify(committedOverrides));

            validationErrors = ({});
            validationMessage = "";

            formPopup.close();

            return true;
        } catch (e) {
            validationMessage = String(e);
            Julia.log_message("@error", "Invalid J-Space parameter: " + e);
        }
    }

    Popup {
        id: formPopup
        parent: Overlay.overlay
        anchors.centerIn: Overlay.overlay
        modal: true
        dim: true
        focus: true
        closePolicy: Popup.CloseOnEscape
        width: Math.min(1120, Overlay.overlay ? Overlay.overlay.width * 0.94 : 1040)
        height: Math.min(900, Overlay.overlay ? Overlay.overlay.height * 0.92 : 820)
        padding: 0

        onClosed: {
            root.discardUnappliedChanges();
        }

        background: Rectangle {
            color: "#1e2229"
            radius: 10
            border.color: "#444c58"
            border.width: 1
            // border.color: root.hasFieldError("Parameters", "Dynamic", "rate_birth_tumor") ? "#bd5555" : "#555555"

        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 18
            spacing: 12

            Common.DialogHeader {
                title: "J-Space simulation parameters"
                description: "Configure spatial dynamics, sampling, molecular evolution and simulation outputs. Only modified values override the TOML templates."
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: "#3b424d"
            }

            Label {
                Layout.fillWidth: true
                visible: root.loadError !== ""
                text: root.loadError
                color: "#ff9b85"
                wrapMode: Text.WordWrap
            }
            // error message
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: validationMessageLabel.implicitHeight + 16
                visible: root.validationMessage !== ""
                color: "#492b2b"
                radius: 5
                border.color: "#bd5555"

                Label {
                    id: validationMessageLabel
                    anchors.fill: parent
                    anchors.margins: 8

                    text: root.validationMessage
                    color: "#ffb8b8"
                    wrapMode: Text.WordWrap
                    verticalAlignment: Text.AlignVCenter
                }
            }

            ScrollView {
                id: formScroll
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: availableWidth
                ScrollBar.vertical.policy: ScrollBar.AsNeeded
                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

                ColumnLayout {
                    id: formContent
                    width: formScroll.availableWidth
                    spacing: 12

                    Common.ParamCard {
                        title: "Spatial dynamics"
                        description: "Core interaction model, growth rates, driver effects and initial tumor locations."
                        Layout.fillWidth: true

                        GridLayout {
                            Layout.fillWidth: true
                            columns: root.fieldColumns
                            columnSpacing: 16
                            rowSpacing: 12

                            Common.FormField {
                                labelText: "Interaction model"
                                Common.FormComboBox {
                                    id: modelCombo
                                    Layout.fillWidth: true
                                    model: ["hvoter", "voter", "contact"]
                                    currentIndex: Math.max(0, model.indexOf(String(root.value("Parameters", "Dynamic", "Model", "hvoter"))))
                                    onActivated: root.setValue("Parameters", "Dynamic", "Model", currentText)
                                }
                            }
                            Common.FormField {
                                labelText: "Maximum simulation time"

                                validationContext: root
                                validationId: "Parameters.Dynamic.Max_time"
                                Common.FormTextField {
                                    id: maxTime
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "Dynamic", "Max_time", 1000.0))
                                    onEditingFinished: root.numericValue("Parameters", "Dynamic", "Max_time", maxTime, false)
                                }
                            }
                            Common.FormField {
                                labelText: "Birth rate"

                                validationContext: root
                                validationId: "Parameters.Dynamic.rate_birth"
                                Common.FormTextField {
                                    id: birthRate
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "Dynamic", "rate_birth", 0.2))
                                    onEditingFinished: root.numericValue("Parameters", "Dynamic", "rate_birth", birthRate, false)
                                }
                            }
                            Common.FormField {
                                labelText: "Tumor birth rate"

                                validationContext: root
                                validationId: "Parameters.Dynamic.rate_birth_tumor"

                                Common.FormTextField {
                                    id: tumorBirthRate
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "Dynamic", "rate_birth_tumor", 0.4))
                                    onEditingFinished: root.numericValue("Parameters", "Dynamic", "rate_birth_tumor", tumorBirthRate, false)
                                }
                            }
                            Common.FormField {
                                labelText: "Death rate"

                                validationContext: root
                                validationId: "Parameters.Dynamic.rate_death"

                                Common.FormTextField {
                                    id: deathRate
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "Dynamic", "rate_death", 0.0))
                                    onEditingFinished: root.numericValue("Parameters", "Dynamic", "rate_death", deathRate, false)
                                }
                            }
                            Common.FormField {
                                labelText: "Migration rate"

                                validationContext: root
                                validationId: "Parameters.Dynamic.rate_migration"

                                Common.FormTextField {
                                    id: migrationRate
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "Dynamic", "rate_migration", 0.0))
                                    onEditingFinished: root.numericValue("Parameters", "Dynamic", "rate_migration", migrationRate, false)
                                }
                            }
                            Common.FormField {
                                labelText: "Subpopulation interval"

                                validationContext: root
                                validationId: "Parameters.Dynamic.subpopulation_dt"
                                Common.FormTextField {
                                    id: subpopulationDt
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "Dynamic", "subpopulation_dt", 10.0))
                                    onEditingFinished: root.numericValue("Parameters", "Dynamic", "subpopulation_dt", subpopulationDt, false)
                                }
                            }
                            Common.FormField {
                                labelText: "Driver mutation rate"

                                validationContext: root
                                validationId: "Parameters.Dynamic.drive_mut_rate"
                                Common.FormTextField {
                                    id: driverRate
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "Dynamic", "drive_mut_rate", 0.0))
                                    onEditingFinished: root.numericValue("Parameters", "Dynamic", "drive_mut_rate", driverRate, false)
                                }
                            }
                            Common.FormField {
                                labelText: "Mean driver advantage"

                                validationContext: root
                                validationId: "Parameters.Dynamic.average_driver_mut_rate"

                                Common.FormTextField {
                                    id: driverMean
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "Dynamic", "average_driver_mut_rate", 0.0))
                                    onEditingFinished: root.numericValue("Parameters", "Dynamic", "average_driver_mut_rate", driverMean, false)
                                }
                            }
                            Common.FormField {
                                labelText: "Driver advantage standard deviation"

                                validationContext: root
                                validationId: "Parameters.Dynamic.average_driver_mut_rate"

                                Common.FormTextField {
                                    id: driverSd
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "Dynamic", "std_driver_mut_rate", 0.0))
                                    onEditingFinished: root.numericValue("Parameters", "Dynamic", "std_driver_mut_rate", driverSd, false)
                                }
                            }
                            Common.FormField {
                                labelText: "Bottleneck times"
                                helperText: "Comma-separated simulation times."

                                validationContext: root
                                validationId: "Parameters.Dynamic.t_bottleneck"
                                Common.FormTextField {
                                    id: bottleneckTimes
                                    Layout.fillWidth: true
                                    text: root.listText("Parameters", "Dynamic", "t_bottleneck", [])
                                    placeholderText: "e.g. 50, 150"
                                    onEditingFinished: root.updateListIfChanged("Parameters", "Dynamic", "t_bottleneck", bottleneckTimes, false)
                                }
                            }
                            Common.FormField {
                                labelText: "Bottleneck ratios"
                                helperText: "One ratio for each bottleneck time."

                                validationContext: root
                                validationId: "Parameters.Dynamic.ratio_bottleneck"
                                Common.FormTextField {
                                    id: bottleneckRatios
                                    Layout.fillWidth: true
                                    text: root.listText("Parameters", "Dynamic", "ratio_bottleneck", [])
                                    placeholderText: "e.g. 0.8, 0.8"
                                    onEditingFinished: root.updateListIfChanged("Parameters", "Dynamic", "ratio_bottleneck", bottleneckRatios, false)
                                }
                            }
                            Common.FormField {
                                labelText: "Initial tumor nodes"
                                helperText: "1-based node indices in the input graph."

                                validationContext: root
                                validationId: "Config.Config.Initial_tumor_nodes"
                                Common.FormTextField {
                                    id: initialTumorNodes
                                    Layout.fillWidth: true
                                    text: root.listText("Config", "Config", "Initial_tumor_nodes", [1])
                                    placeholderText: "e.g. 1, 8, 12"
                                    onEditingFinished: root.updateListIfChanged("Config", "Config", "Initial_tumor_nodes", initialTumorNodes, true)
                                }
                            }
                            Common.FormField {
                                labelText: "Initial population size"
                                helperText: "Automatically synchronized with the number of nodes in the selected adjacency matrix."
                                Common.FormTextField {
                                    Layout.fillWidth: true
                                    text: "Managed automatically by SOPHYSM"
                                    readOnly: true
                                }
                            }
                        }
                    }

                    Common.ParamCard {
                        title: "Sampling"
                        description: "Configure how cells are selected for downstream sampling and experiments."
                        Layout.fillWidth: true

                        GridLayout {
                            Layout.fillWidth: true
                            columns: root.fieldColumns
                            columnSpacing: 16
                            rowSpacing: 12

                            Common.FormField {
                                labelText: "Sampling strategy"
                                Common.FormComboBox {
                                    id: randomSampling
                                    Layout.fillWidth: true
                                    model: ["1 - Random", "0 - Spatial region"]
                                    currentIndex: Number(root.value("Parameters", "Sampling", "Random_sampling", 1)) === 1 ? 0 : 1
                                    onActivated: root.setValue("Parameters", "Sampling", "Random_sampling", currentIndex === 0 ? 1 : 0)
                                }
                            }
                            Common.FormField {
                                labelText: "Number of sampled cells"

                                validationContext: root
                                validationId: "Parameters.Sampling.num_cell"
                                Common.FormTextField {
                                    id: sampleCount
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "Sampling", "num_cell", 351))
                                    onEditingFinished: root.numericValue("Parameters", "Sampling", "num_cell", sampleCount, true)
                                }
                            }
                            Common.FormField {
                                labelText: "Sampling center"

                                validationContext: root
                                validationId: "Parameters.Sampling.pos_center"
                                Common.FormTextField {
                                    id: sampleCenter
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "Sampling", "pos_center", 0))
                                    onEditingFinished: root.numericValue("Parameters", "Sampling", "pos_center", sampleCenter, true)
                                }
                            }
                            Common.FormField {
                                labelText: "Sampling radius"

                                validationContext: root
                                validationId: "Parameters.Sampling.radius_sampling"
                                Common.FormTextField {
                                    id: sampleRadius
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "Sampling", "radius_sampling", 10))
                                    onEditingFinished: root.numericValue("Parameters", "Sampling", "radius_sampling", sampleRadius, true)
                                }
                            }
                        }
                    }

                    Common.ParamCard {
                        title: "Molecular evolution"
                        description: "Mutation model, genome properties and signature-related rates."
                        Layout.fillWidth: true

                        GridLayout {
                            Layout.fillWidth: true
                            columns: root.fieldColumns
                            columnSpacing: 16
                            rowSpacing: 12

                            Common.FormField {
                                labelText: "Evolution model"
                                Common.FormComboBox {
                                    id: isaMode
                                    Layout.fillWidth: true
                                    model: ["1 - Infinite-site", "0 - Finite-site"]
                                    currentIndex: Number(root.value("Parameters", "MolecularEvolution", "type_isa", 1)) === 1 ? 0 : 1
                                    onActivated: root.setValue("Parameters", "MolecularEvolution", "type_isa", currentIndex === 0 ? 1 : 0)
                                }
                            }
                            Common.FormField {
                                labelText: "Genome length"

                                validationContext: root
                                validationId: "Parameters.Sampling.length_genome"
                                Common.FormTextField {
                                    id: genomeLength
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "MolecularEvolution", "length_genome", 6000))
                                    onEditingFinished: root.numericValue("Parameters", "MolecularEvolution", "length_genome", genomeLength, true)
                                }
                            }
                            Common.FormField {
                                labelText: "Neutral mutation rate"

                                validationContext: root
                                validationId: "Parameters.Sampling.neut_mut_rate"
                                Common.FormTextField {
                                    id: neutralRate
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "MolecularEvolution", "neut_mut_rate", 2.5e-7))
                                    onEditingFinished: root.numericValue("Parameters", "MolecularEvolution", "neut_mut_rate", neutralRate, false)
                                }
                            }
                            Common.FormField {
                                labelText: "Substitution model (template value)"
                                Common.FormTextField {
                                    id: subModel
                                    Layout.fillWidth: true
                                    readOnly: true
                                    text: String(root.value("Parameters", "MolecularEvolution", "sub_model", "K80"))
                                }
                            }
                            Common.FormField {
                                labelText: "Indel rate"

                                validationContext: root
                                validationId: "Parameters.Sampling.indel_rate"
                                Common.FormTextField {
                                    id: indelRate
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "MolecularEvolution", "indel_rate", 0.0))
                                    onEditingFinished: root.numericValue("Parameters", "MolecularEvolution", "indel_rate", indelRate, false)
                                }
                            }
                            Common.FormField {
                                labelText: "Average signature mutation rate"

                                validationContext: root
                                validationId: "Parameters.Sampling.mut_rate_avg"
                                Common.FormTextField {
                                    id: mutRateAvg
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "MolecularEvolution", "mut_rate_avg", 1.0e-6))
                                    onEditingFinished: root.numericValue("Parameters", "MolecularEvolution", "mut_rate_avg", mutRateAvg, false)
                                }
                            }
                            Common.FormField {
                                labelText: "Used SBS signatures (template value)"
                                Common.FormTextField {
                                    id: usedSign
                                    Layout.fillWidth: true
                                    readOnly: true
                                    text: root.listText("Parameters", "MolecularEvolution", "used_sign", ["SBS1", "SBS4", "SBS16"])
                                }
                            }
                            Common.FormField {
                                labelText: "Signature change points (template value)"
                                Common.FormTextField {
                                    id: changePoints
                                    Layout.fillWidth: true
                                    readOnly: true
                                    text: root.listText("Parameters", "MolecularEvolution", "vector_change_points", [0.0, 50.0])
                                }
                            }
                            Common.FormField {
                                labelText: "Background/signature ratio"

                                validationContext: root
                                validationId: "Parameters.Sampling.ratio_background_signature"
                                Common.FormTextField {
                                    id: backgroundRatio
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "MolecularEvolution", "ratio_background_signature", 1.0e-6))
                                    onEditingFinished: root.numericValue("Parameters", "MolecularEvolution", "ratio_background_signature", backgroundRatio, false)
                                }
                            }
                        }

                        Label {
                            Layout.fillWidth: true
                            text: "The substitution model, signature list, change points, substitution parameters and signature activity matrices are linked template settings in this GUI version. Edit the base TOML files to change these values."
                            color: "#9ca6b4"
                            wrapMode: Text.WordWrap
                            font.pixelSize: 10
                        }
                    }

                    Common.ParamCard {
                        title: "Bulk experiment"
                        description: "Coverage and error rates for bulk sequencing outputs."
                        Layout.fillWidth: true

                        GridLayout {
                            Layout.fillWidth: true
                            columns: root.fieldColumns
                            columnSpacing: 16
                            rowSpacing: 12

                            Common.FormField {
                                labelText: "Coverage"

                                validationContext: root
                                validationId: "Parameters.BulkExperiment.coverage"
                                Common.FormTextField {
                                    id: coverage
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "BulkExperiment", "coverage", 10.0))
                                    onEditingFinished: root.numericValue("Parameters", "BulkExperiment", "coverage", coverage, false)
                                }
                            }
                            Common.FormField {
                                labelText: "False-positive rate"

                                validationContext: root
                                validationId: "Parameters.BulkExperiment.FP"
                                Common.FormTextField {
                                    id: fp
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "BulkExperiment", "FP", 5.0e-6))
                                    onEditingFinished: root.numericValue("Parameters", "BulkExperiment", "FP", fp, false)
                                }
                            }
                            Common.FormField {
                                labelText: "False-negative rate"

                                validationContext: root
                                validationId: "Parameters.BulkExperiment.FN"
                                Common.FormTextField {
                                    id: fn
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "BulkExperiment", "FN", 2.0e-6))
                                    onEditingFinished: root.numericValue("Parameters", "BulkExperiment", "FN", fn, false)
                                }
                            }
                        }
                    }

                    Common.ParamCard {
                        title: "ART sequencing"
                        description: "Read generation and fragment-size parameters for ART."
                        Layout.fillWidth: true

                        GridLayout {
                            Layout.fillWidth: true
                            columns: root.fieldColumns
                            columnSpacing: 16
                            rowSpacing: 12

                            Common.FormField {
                                labelText: "Illumina profile"
                                Common.FormTextField {
                                    id: artProfile
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "ART", "profile", "HS25"))
                                    onEditingFinished: root.updateStringIfChanged("Parameters", "ART", "profile", artProfile)
                                }
                            }
                            Common.FormField {
                                labelText: "Read length"

                                validationContext: root
                                validationId: "Parameters.ART.len_read"
                                Common.FormTextField {
                                    id: readLength
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "ART", "len_read", 150))
                                    onEditingFinished: root.numericValue("Parameters", "ART", "len_read", readLength, true)
                                }
                            }
                            Common.FormField {
                                labelText: "Reads per sequence"

                                validationContext: root
                                validationId: "Parameters.ART.tot_num_reads"
                                Common.FormTextField {
                                    id: totalReads
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "ART", "tot_num_reads", 10))
                                    onEditingFinished: root.numericValue("Parameters", "ART", "tot_num_reads", totalReads, true)
                                }
                            }
                            Common.FormField {
                                labelText: "Paired-end (0/1)"

                                validationContext: root
                                validationId: "Parameters.ART.paired_end"
                                Common.FormTextField {
                                    id: pairedEnd
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "ART", "paired_end", 0))
                                    onEditingFinished: root.numericValue("Parameters", "ART", "paired_end", pairedEnd, true)
                                }
                            }
                            Common.FormField {
                                labelText: "Mate-pair (0/1)"

                                validationContext: root
                                validationId: "Parameters.ART.mate_pair"
                                Common.FormTextField {
                                    id: matePair
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "ART", "mate_pair", 0))
                                    onEditingFinished: root.numericValue("Parameters", "ART", "mate_pair", matePair, true)
                                }
                            }
                            Common.FormField {
                                labelText: "Mean fragment size"

                                validationContext: root
                                validationId: "Parameters.ART.mean_fragsize"
                                Common.FormTextField {
                                    id: meanFragment
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "ART", "mean_fragsize", 200))
                                    onEditingFinished: root.numericValue("Parameters", "ART", "mean_fragsize", meanFragment, true)
                                }
                            }
                            Common.FormField {
                                labelText: "Fragment-size standard deviation"

                                validationContext: root
                                validationId: "Parameters.ART.std_fragsize"
                                Common.FormTextField {
                                    id: sdFragment
                                    Layout.fillWidth: true
                                    text: String(root.value("Parameters", "ART", "std_fragsize", 10))
                                    onEditingFinished: root.numericValue("Parameters", "ART", "std_fragsize", sdFragment, true)
                                }
                            }
                        }
                    }

                    Common.ParamCard {
                        title: "Simulation outputs"
                        description: "General configuration, sampling times and output switches. Graph input, output folders and initial population size are managed by SOPHYSM."
                        Layout.fillWidth: true

                        GridLayout {
                            Layout.fillWidth: true
                            columns: root.fieldColumns
                            columnSpacing: 16
                            rowSpacing: 12

                            Common.FormField {
                                labelText: "Random seed"

                                validationContext: root
                                validationId: "Config.Config.seed"
                                Common.FormTextField {
                                    id: seed
                                    Layout.fillWidth: true
                                    text: String(root.value("Config", "Config", "seed", 0))
                                    onEditingFinished: root.numericValue("Config", "Config", "seed", seed, true)
                                }
                            }
                            Common.FormField {
                                labelText: "Generate reference (0/1)"

                                validationContext: root
                                validationId: "Config.Config.generate_reference"
                                Common.FormTextField {
                                    id: generateReference
                                    Layout.fillWidth: true
                                    text: String(root.value("Config", "Config", "generate_reference", 1))
                                    onEditingFinished: root.numericValue("Config", "Config", "generate_reference", generateReference, true)
                                }
                            }
                            Common.FormField {
                                labelText: "Driver tree configured (0/1)"

                                validationContext: root
                                validationId: "Config.Config.Tree_Driver_Configure"
                                Common.FormTextField {
                                    id: driverTreeConfig
                                    Layout.fillWidth: true
                                    text: String(root.value("Config", "Config", "Tree_Driver_Configure", 0))
                                    onEditingFinished: root.numericValue("Config", "Config", "Tree_Driver_Configure", driverTreeConfig, true)
                                }
                            }
                            Common.FormField {
                                labelText: "Plot / sampling times"
                                helperText: "Comma-separated time points."

                                validationContext: root
                                validationId: "Config.FileOutputPlot.Time_of_sampling"
                                Common.FormTextField {
                                    id: samplingTimes
                                    Layout.fillWidth: true
                                    text: root.listText("Config", "FileOutputPlot", "Time_of_sampling", [10.0, 20.0])
                                    placeholderText: "e.g. 10, 20"
                                    onEditingFinished: root.updateListIfChanged("Config", "FileOutputPlot", "Time_of_sampling", samplingTimes, false)
                                }
                            }
                        }

                        Label {
                            Layout.fillWidth: true
                            text: "Output files and experiments"
                            color: "#d8dde6"
                            font.bold: true
                            font.pixelSize: 12
                        }

                        GridLayout {
                            Layout.fillWidth: true
                            columns: root.fieldColumns
                            columnSpacing: 16
                            rowSpacing: 8

                            Common.CheckBox {
                                text: "Newick tree"
                                checked: Number(root.value("Config", "OutputGT", "Tree_Newick", 1)) === 1
                                onToggled: root.setValue("Config", "OutputGT", "Tree_Newick", checked ? 1 : 0)
                            }
                            Common.CheckBox {
                                text: "Final configuration"
                                checked: Number(root.value("Config", "OutputGT", "Final_configuration", 1)) === 1
                                onToggled: root.setValue("Config", "OutputGT", "Final_configuration", checked ? 1 : 0)
                            }
                            Common.CheckBox {
                                text: "Driver list"
                                checked: Number(root.value("Config", "OutputGT", "Driver_list", 1)) === 1
                                onToggled: root.setValue("Config", "OutputGT", "Driver_list", checked ? 1 : 0)
                            }
                            Common.CheckBox {
                                text: "Driver tree plot"
                                checked: Number(root.value("Config", "OutputGT", "Driver_Tree", 0)) === 1
                                onToggled: root.setValue("Config", "OutputGT", "Driver_Tree", checked ? 1 : 0)
                            }
                            Common.CheckBox {
                                text: "Single-cell FASTA"
                                checked: Number(root.value("Config", "FileOutputExperiments", "Single_cell_fasta", 1)) === 1
                                onToggled: root.setValue("Config", "FileOutputExperiments", "Single_cell_fasta", checked ? 1 : 0)
                            }
                            Common.CheckBox {
                                text: "Sequencing noise / ART"
                                checked: Number(root.value("Config", "FileOutputExperiments", "Single_cell_noise", 0)) > 0
                                onToggled: root.setValue("Config", "FileOutputExperiments", "Single_cell_noise", checked ? 1 : 0)
                            }
                            Common.CheckBox {
                                text: "VAF ground truth"
                                checked: Number(root.value("Config", "FileOutputExperiments", "VAF_GT", 1)) === 1
                                onToggled: root.setValue("Config", "FileOutputExperiments", "VAF_GT", checked ? 1 : 0)
                            }
                            Common.CheckBox {
                                text: "Bulk experiment"
                                checked: Number(root.value("Config", "FileOutputExperiments", "Bulk_noise", 1)) === 1
                                onToggled: root.setValue("Config", "FileOutputExperiments", "Bulk_noise", checked ? 1 : 0)
                            }
                            Common.CheckBox {
                                text: "Alignment"
                                checked: Number(root.value("Config", "FileOutputExperiments", "Alignment", 0)) === 1
                                onToggled: root.setValue("Config", "FileOutputExperiments", "Alignment", checked ? 1 : 0)
                            }
                            Common.CheckBox {
                                text: "Graph configuration"
                                checked: Number(root.value("Config", "FileOutputPlot", "Graph_configuration", 1)) === 1
                                onToggled: root.setValue("Config", "FileOutputPlot", "Graph_configuration", checked ? 1 : 0)
                            }
                        }
                    }

                    Item { Layout.preferredHeight: 4 }
                }
            }


            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: "#3b424d"
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Item { Layout.fillWidth: true }
                Common.Button {
                    text: "Cancel"
                    buttonWidth: 92
                    buttonHeight: 34
                    isDarkTheme: true
                    onClicked: formPopup.close()
                }
                Common.Button {
                    text: "Apply parameters"
                    buttonWidth: 150
                    buttonHeight: 34
                    isDarkTheme: true
                    isHighlighted: true
                    opacity: enabled ? 1.0 : 0.45
                    enabled: root.loaded && !root.hasValidationErrors
                    onClicked: root.applyAndClose()
                }
            }
        }
    }
}
