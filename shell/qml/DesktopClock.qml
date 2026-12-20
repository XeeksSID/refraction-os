import QtQuick
import QtQuick.Window

Window {
    id: clk
    width: 280
    height: 100
    color: "transparent"
    flags: Qt.FramelessWindowHint | Qt.WindowTransparentForInput
    visible: Theme.showClock

    Component.onCompleted: {
        Layer.configure(clk, "bottom", true, false, true, false, 0, 38, 0, 32, 0, "none", "refraction-clock")
        Layer.setClickThrough(clk, true)
    }

    onVisibleChanged: {
        if (visible) {
            Layer.configure(clk, "bottom", true, false, true, false, 0, 38, 0, 32, 0, "none", "refraction-clock")
            Layer.setClickThrough(clk, true)
        }
    }

    Column {
        anchors.left: parent.left
        anchors.top: parent.top
        spacing: 1

        Item {
            width: timeFg.implicitWidth + 6
            height: timeFg.implicitHeight

            Text {
                x: 0; y: 2
                text: Telemetry.clockText
                color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.14) : Qt.rgba(0, 0, 0, 0.44)
                font.family: "Inter"
                font.pixelSize: 56
                font.weight: Font.Light
                font.letterSpacing: -1.8
                font.features: ({ "tnum": 1 })
            }

            Text {
                id: timeFg
                text: Telemetry.clockText
                color: Theme.isLight ? Qt.rgba(0.11, 0.15, 0.22, 0.90) : Qt.rgba(0.96, 0.98, 1.00, 0.95)
                font.family: "Inter"
                font.pixelSize: 56
                font.weight: Font.Light
                font.letterSpacing: -1.8
                font.features: ({ "tnum": 1 })
            }
        }

        Item {
            width: dateFg.implicitWidth + 4
            height: dateFg.implicitHeight

            Text {
                x: 0; y: 1.5
                text: Telemetry.dateText
                color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.14) : Qt.rgba(0, 0, 0, 0.42)
                font.family: "Inter"
                font.pixelSize: 13.5
                font.weight: Font.Normal
            }

            Text {
                id: dateFg
                text: Telemetry.dateText
                color: Theme.isLight ? Qt.rgba(0.12, 0.16, 0.23, 0.80) : Qt.rgba(0.90, 0.93, 0.97, 0.86)
                font.family: "Inter"
                font.pixelSize: 13.5
                font.weight: Font.Normal
            }
        }
    }
}
