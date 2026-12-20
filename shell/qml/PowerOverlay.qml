import QtQuick
import QtQuick.Layouts
import QtQuick.Window

Window {
    id: win
    color: "transparent"
    flags: Qt.FramelessWindowHint
    visible: false

    property bool shown: false

    function openPower() {
        if (visible && shown) return
        closeTimer.stop()
        Layer.configure(win, "overlay", true, true, true, true, -1, 0, 0, 0, 0, "exclusive", "refraction-power")
        shown = false
        visible = true
        openTimer.restart()
        keyTrap.forceActiveFocus()
    }

    function closePower() {
        if (!visible) return
        openTimer.stop()
        if (!shown) {
            visible = false
            return
        }
        shown = false
        closeTimer.restart()
    }

    function togglePower() {
        if (visible && shown) closePower()
        else openPower()
    }

    Timer {
        id: openTimer
        interval: 16
        onTriggered: win.shown = true
    }

    Timer {
        id: closeTimer
        interval: 160
        onTriggered: {
            if (!win.shown) win.visible = false
        }
    }

    readonly property var actions: [
        { label: "Lock", icon: "lock", key: "lock", danger: false },
        { label: "Sleep", icon: "moon", key: "sleep", danger: false },
        { label: "Restart", icon: "restart", key: "restart", danger: false },
        { label: "Shut Down", icon: "power", key: "shutdown", danger: true }
    ]

    function trigger(key) {
        closePower()
        if (key === "lock") Launcher.triggerLock()
        else if (key === "sleep") Telemetry.suspendSystem()
        else if (key === "restart") Launcher.triggerRestart()
        else if (key === "shutdown") Launcher.triggerShutdown()
    }

    Rectangle {
        id: keyTrap
        anchors.fill: parent
        color: Theme.isLight
            ? Qt.rgba(0.95, 0.93, 0.90, win.shown ? 0.36 : 0.0)
            : Qt.rgba(0.03, 0.05, 0.08, win.shown ? 0.44 : 0.0)
        focus: true
        Keys.onEscapePressed: win.closePower()

        Behavior on color { ColorAnimation { duration: win.shown ? 220 : 150 } }

        MouseArea {
            anchors.fill: parent
            onClicked: win.closePower()
        }

        Rectangle {
            width: 440
            height: col.implicitHeight + 36
            anchors.centerIn: parent
            radius: 18
            color: Theme.glassBg
            border.width: 1
            border.color: Theme.border
            opacity: win.shown ? 1.0 : 0.0
            scale: win.shown ? 1.0 : 0.93

            Behavior on opacity {
                NumberAnimation {
                    duration: win.shown ? 200 : 145
                    easing.type: win.shown ? Easing.OutQuint : Easing.InCubic
                }
            }
            Behavior on scale {
                NumberAnimation {
                    duration: win.shown ? 245 : 155
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
                }
            }

            MouseArea { anchors.fill: parent }

            ColumnLayout {
                id: col
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 18
                spacing: 14

                Text {
                    text: "Power"
                    color: Theme.fg
                    font.family: "Inter"
                    font.pixelSize: 16
                    font.weight: Font.DemiBold
                    Layout.alignment: Qt.AlignHCenter
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Repeater {
                        model: win.actions

                        Rectangle {
                            required property var modelData
                            Layout.fillWidth: true
                            height: 78
                            radius: 12
                            color: actMa.containsMouse
                                ? (modelData.danger ? Qt.rgba(0.86, 0.20, 0.20, 0.34) : Theme.cardHover)
                                : Theme.cardBg
                            border.width: 1
                            border.color: actMa.containsMouse
                                ? (modelData.danger ? "#f87171" : Theme.accent)
                                : Theme.border
                            scale: actMa.pressed ? 0.94 : (actMa.containsMouse ? 1.03 : 1.0)

                            Behavior on color { ColorAnimation { duration: 130 } }
                            Behavior on scale { SpringAnimation { spring: 6.0; damping: 0.46; epsilon: 0.002 } }

                            Column {
                                anchors.centerIn: parent
                                spacing: 8

                                Image {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: 20; height: 20
                                    sourceSize: Qt.size(40, 40)
                                    source: "image://icon/" + modelData.icon + "/" + (
                                        (modelData.danger && actMa.containsMouse) ? "fca5a5" : Theme.hex(Theme.fg)
                                    )
                                }

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: modelData.label
                                    color: (modelData.danger && actMa.containsMouse) ? "#fca5a5" : Theme.fg
                                    font.family: "Inter"
                                    font.pixelSize: 12
                                    font.weight: Font.Medium
                                }
                            }

                            MouseArea {
                                id: actMa
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: win.trigger(modelData.key)
                            }
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: 34
                    radius: 10
                    color: cancelMa.containsMouse ? Theme.cardHover : Theme.inputBg
                    border.width: 1
                    border.color: Theme.border
                    scale: cancelMa.pressed ? 0.97 : 1.0

                    Behavior on color { ColorAnimation { duration: 130 } }
                    Behavior on scale { SpringAnimation { spring: 6.0; damping: 0.46; epsilon: 0.002 } }

                    Text {
                        anchors.centerIn: parent
                        text: "Cancel"
                        color: Theme.sub
                        font.family: "Inter"
                        font.pixelSize: 13
                        font.weight: Font.Medium
                    }

                    MouseArea {
                        id: cancelMa
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: win.closePower()
                    }
                }
            }
        }
    }
}
