import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

TextField {
    id: root

    implicitHeight: 34
    Layout.minimumWidth: 0
    selectByMouse: true
    color: "#f1f3f6"
    placeholderTextColor: "#87909c"
    leftPadding: 10
    rightPadding: 10
    font.pixelSize: 12

    readonly property bool hasValidationError:
        root.parent && root.parent.hasValidationError === true

    background: Rectangle {
        radius: 5
        color: root.readOnly ? "#242930" : "#292f38"
        border.width: root.hasValidationError ? 1.5 : 1
        border.color: root.hasValidationError
            ? "#bd5555"
            : (root.activeFocus ? "#ff8c42" : "#4b5563")
    }
}
