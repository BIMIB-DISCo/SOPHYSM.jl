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

    background: Rectangle {
        radius: 5
        color: root.readOnly ? "#242930" : "#292f38"
        border.width: 1
        border.color: root.activeFocus ? "#ff8c42" : "#4b5563"
    }
}
