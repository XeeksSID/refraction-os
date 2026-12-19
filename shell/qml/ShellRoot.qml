import QtQuick
import QtQuick.Window

QtObject {
    id: root

    property Window osdWindow: Window {
        id: osd
        width: 252
        height: 56
        color: "transparent"
        flags: Qt.FramelessWindowHint
        visible: true

        property string kind: "volume"
        property int pct: 50
        property bool muted: false
        property bool shown: false

        Component.onCompleted: {
            Layer.configure(osd, "overlay", false, true, false, false, 0, 0, 84, 0, 0, "none", "refraction-osd")
            Layer.setClickThrough(osd, true)
        }

        Timer {
            id: hideTimer
            interval: 1350
            onTriggered: osd.shown = false
        }

        Connections {
            target: ShellIpc
            function onOsdTriggered(k, p, m) {
                osd.kind = k
                osd.pct = p
                osd.muted = m
                osd.shown = true
                hideTimer.restart()
            }
        }

        Rectangle {
            anchors.centerIn: parent
            width: 244
            height: 48
            radius: 14
            color: Theme.glassBg
            border.width: 1
            border.color: Theme.border
            opacity: osd.shown ? 1.0 : 0.0
            transform: Translate {
                y: osd.shown ? 0 : 8
                Behavior on y { SpringAnimation { spring: 5.0; damping: 0.42 } }
            }
            Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

            Row {
                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 16
                spacing: 12

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: osd.kind === "brightness" ? "BRT" : (osd.muted ? "MUTE" : "VOL")
                    color: Theme.sub
                    font.family: "Inter"
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    width: 34
                }

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 128
                    height: 6
                    radius: 3
                    color: Theme.cardBg

                    Rectangle {
                        width: osd.muted ? 0 : Math.max(0, Math.min(parent.width, parent.width * (osd.pct / 100.0)))
                        height: parent.height
                        radius: 3
                        color: Theme.accent
                        Behavior on width { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: osd.muted ? "Mute" : (osd.pct + "%")
                    color: Theme.fg
                    font.family: "Inter"
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }
            }
        }
    }
}
