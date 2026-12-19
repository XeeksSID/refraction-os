import QtQuick
import QtQuick.Layouts
import QtQuick.Window

Window {
    id: toast
    width: 340
    height: 92
    minimumWidth: 340
    maximumWidth: 340
    minimumHeight: 92
    maximumHeight: 92
    color: "transparent"
    flags: Qt.FramelessWindowHint
    visible: false

    Component.onCompleted: {
        Layer.configure(toast, "overlay", true, false, false, true, 0, 52, 0, 0, 14, "none", "refraction-toast")
        toast.visible = true
        Layer.setClickThrough(toast, true)
    }

    Connections {
        target: Notifs
        function onToastChanged() {
            Layer.setClickThrough(toast, !Notifs.toastVisible)
        }
    }

    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: Math.min(parent.height, Math.max(62, tCol.implicitHeight + 22))
        radius: 15
        color: Theme.glassBg
        border.width: 1
        border.color: Theme.border

        opacity: Notifs.toastVisible ? 1.0 : 0.0
        transform: Translate {
            x: Notifs.toastVisible ? 0 : 28
            Behavior on x { SpringAnimation { spring: Theme.springSheet; damping: Theme.dampSheet } }
        }
        Behavior on opacity { NumberAnimation { duration: Notifs.toastVisible ? Theme.durEnter : Theme.durExit; easing.type: Notifs.toastVisible ? Easing.OutQuint : Easing.InCubic } }

        MouseArea {
            anchors.fill: parent
            onClicked: Notifs.hideToast()
        }

        ColumnLayout {
            id: tCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 11
            spacing: 3

            RowLayout {
                Layout.fillWidth: true
                Text { text: Notifs.toastSummary; color: Theme.fg; font.family: "Inter"; font.pixelSize: 13; font.weight: Font.DemiBold; elide: Text.ElideRight; Layout.fillWidth: true }
                Text { text: Notifs.toastApp; color: Theme.sub; font.family: "Inter"; font.pixelSize: 10 }
            }

            Text {
                visible: Notifs.toastBody.length > 0
                text: Notifs.toastBody
                color: Theme.sub
                font.family: "Inter"
                font.pixelSize: 12
                elide: Text.ElideRight
                maximumLineCount: 2
                wrapMode: Text.WordWrap
                Layout.fillWidth: true
            }
        }
    }
}
