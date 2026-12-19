import QtQuick
import QtQuick.Window

Window {
    id: clk
    width: 300
    height: 112
    color: "transparent"
    flags: Qt.FramelessWindowHint | Qt.WindowTransparentForInput
    property bool layerReady: false
    visible: layerReady && Theme.showClock

    Component.onCompleted: {
        Layer.configure(clk, "bottom", true, false, true, false, 0, 44, 0, 38, 0, "none", "refraction-clock")
        Layer.setClickThrough(clk, true)
        layerReady = true
    }

    Column {
        anchors.left: parent.left
        anchors.top: parent.top
        spacing: 2

        Item {
            width: timeFg.implicitWidth + 6
            height: timeFg.implicitHeight

            Text {
                x: 0; y: 3
                text: Telemetry.clockText
                color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.16) : Qt.rgba(0, 0, 0, 0.50)
                font.family: "Inter"
                font.pixelSize: 64
                font.weight: Font.Light
            }

            Text {
                id: timeFg
                text: Telemetry.clockText
                color: Theme.isLight ? Qt.rgba(0.11, 0.15, 0.22, 0.90) : Qt.rgba(0.95, 0.97, 0.99, 0.94)
                font.family: "Inter"
                font.pixelSize: 64
                font.weight: Font.Light
            }
        }

        Item {
            width: dateFg.implicitWidth + 4
            height: dateFg.implicitHeight

            Text {
                x: 0; y: 2
                text: Telemetry.dateText
                color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.14) : Qt.rgba(0, 0, 0, 0.45)
                font.family: "Inter"
                font.pixelSize: 15
                font.weight: Font.Normal
            }

            Text {
                id: dateFg
                text: Telemetry.dateText
                color: Theme.isLight ? Qt.rgba(0.12, 0.16, 0.23, 0.78) : Qt.rgba(0.86, 0.89, 0.94, 0.84)
                font.family: "Inter"
                font.pixelSize: 15
                font.weight: Font.Normal
            }
        }
    }
}
