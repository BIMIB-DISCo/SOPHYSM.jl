import QtQuick
import QtQuick.Layouts
import QtQuick.Controls

// Reusable label + editor row used by the simulation configuration dialog.
ColumnLayout {
    id: root

    property string labelText: ""
    property string helperText: ""
    property bool requiredField: false
    default property alias editorData: editorRow.data

    property var validationContext: null
    property string validationId: ""

    readonly property bool hasValidationError:
        validationContext !== null &&
        validationId !== "" &&
        validationContext.validationErrors &&
        validationContext.validationErrors[validationId] !== undefined

    Layout.fillWidth: true
    Layout.minimumWidth: 0
    spacing: 5

    Label {
        Layout.fillWidth: true
        text: root.requiredField ? root.labelText + " *" : root.labelText
        color: "#d8dde6"
        font.pixelSize: 12
        wrapMode: Text.WordWrap
        maximumLineCount: 3
    }

    RowLayout {
        id: editorRow
        
        property bool hasValidationError: root.hasValidationError

        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: 6
        
    }

    Label {
        Layout.fillWidth: true
        visible: root.helperText !== ""
        text: root.helperText
        color: "#929ba8"
        font.pixelSize: 10
        wrapMode: Text.WordWrap
    }
}
