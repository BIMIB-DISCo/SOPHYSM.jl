import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Controls.Basic

ComboBox {
    id: root

    implicitHeight: 34
    Layout.minimumWidth: 0
    font.pixelSize: 12

    contentItem: Text {
        leftPadding: 10
        rightPadding: 28
        text: root.displayText
        color: "#f1f3f6"
        font: root.font
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }

    background: Rectangle {
        radius: 5
        color: "#292f38"
        border.width: 1
        border.color: root.activeFocus ? "#ff8c42" : "#4b5563"
    }

    indicator: Text {
        text: "▾"
        color: "#d8dde6"
        font.pixelSize: 13
        x: root.width - width - 10
        y: (root.height - height) / 2
    }

    popup: Popup {
        y: root.height - 1
        width: root.width
        implicitHeight: Math.min(contentItem.implicitHeight + 4, 240)
        padding: 2

        contentItem: ListView {
            clip: true
            implicitHeight: contentHeight
            model: root.popup.visible ? root.delegateModel : null
            currentIndex: root.highlightedIndex
            ScrollIndicator.vertical: ScrollIndicator { }
        }

        background: Rectangle {
            radius: 5
            color: "#252b33"
            border.color: "#4b5563"
        }
    }

    delegate: ItemDelegate {
        width: root.width
        height: 32
        contentItem: Text {
            text: modelData
            color: highlighted ? "#ffffff" : "#d8dde6"
            font: root.font
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
        }
        background: Rectangle {
            color: highlighted ? "#414a56" : "transparent"
            radius: 3
        }
        highlighted: root.highlightedIndex === index
    }
}
