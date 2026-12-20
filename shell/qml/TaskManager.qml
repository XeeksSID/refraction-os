import QtQuick
import QtQuick.Layouts
import QtQuick.Window

Window {
    id: win
    color: "transparent"
    flags: Qt.FramelessWindowHint
    visible: false

    property bool shown: false

    function openMonitor() {
        if (visible && shown) return
        closeTimer.stop()
        SysMon.active = true
        Layer.configure(win, "overlay", true, true, true, true, -1, 0, 0, 0, 0, "exclusive", "refraction-sysmon")
        shown = false
        visible = true
        openTimer.restart()
        keyTrap.forceActiveFocus()
    }

    function closeMonitor() {
        if (!visible) return
        openTimer.stop()
        SysMon.active = false
        if (!shown) {
            visible = false
            return
        }
        shown = false
        closeTimer.restart()
    }

    function toggleMonitor() {
        if (visible && shown) closeMonitor()
        else openMonitor()
    }

    Timer {
        id: openTimer
        interval: 16
        onTriggered: win.shown = true
    }

    Timer {
        id: closeTimer
        interval: 165
        onTriggered: {
            if (!win.shown) win.visible = false
        }
    }

    Rectangle {
        id: keyTrap
        anchors.fill: parent
        color: Theme.isLight
               ? Qt.rgba(0.95, 0.93, 0.90, win.shown ? 0.34 : 0.0)
               : Qt.rgba(0.03, 0.05, 0.08, win.shown ? 0.40 : 0.0)
        focus: true
        Keys.onEscapePressed: win.closeMonitor()
        Behavior on color { ColorAnimation { duration: win.shown ? 220 : 150 } }

        MouseArea {
            anchors.fill: parent
            onClicked: win.closeMonitor()
        }

        Rectangle {
            width: 660
            height: 470
            anchors.centerIn: parent
            radius: 18
            color: Theme.glassBg
            border.width: 1
            border.color: Theme.border
            opacity: win.shown ? 1.0 : 0.0
            scale: win.shown ? 1.0 : 0.95

            Behavior on opacity {
                NumberAnimation {
                    duration: win.shown ? 200 : 145
                    easing.type: win.shown ? Easing.OutQuint : Easing.InCubic
                }
            }
            Behavior on scale {
                NumberAnimation {
                    duration: win.shown ? 245 : 160
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
                }
            }

            MouseArea { anchors.fill: parent }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 18
                spacing: 12

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Image {
                        width: 18; height: 18
                        sourceSize: Qt.size(36, 36)
                        source: "image://icon/activity/" + Theme.hex(Theme.accent)
                    }

                    Text {
                        text: "Task Manager"
                        color: Theme.fg
                        font.family: "Inter"
                        font.pixelSize: 16
                        font.weight: Font.DemiBold
                        Layout.fillWidth: true
                    }

                    Rectangle {
                        width: sortLbl.implicitWidth + 18
                        height: 26
                        radius: 8
                        color: sortMa.containsMouse ? Theme.cardHover : Theme.inputBg
                        border.width: 1
                        border.color: Theme.border
                        scale: sortMa.pressed ? 0.94 : 1.0
                        Behavior on color { ColorAnimation { duration: 120 } }
                        Behavior on scale { SpringAnimation { spring: 6.0; damping: 0.46; epsilon: 0.002 } }

                        Text {
                            id: sortLbl
                            anchors.centerIn: parent
                            text: SysMon.sortByCpu ? "Sorted by: CPU" : "Sorted by: RAM"
                            color: Theme.fg
                            font.family: "Inter"
                            font.pixelSize: 12
                        }
                        MouseArea {
                            id: sortMa
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: SysMon.sortByCpu = !SysMon.sortByCpu
                        }
                    }

                    Rectangle {
                        width: 26; height: 26
                        radius: 8
                        color: closeMa.containsMouse ? "#dc2626" : Theme.inputBg
                        scale: closeMa.pressed ? 0.90 : 1.0
                        Behavior on color { ColorAnimation { duration: 120 } }
                        Behavior on scale { SpringAnimation { spring: 6.0; damping: 0.46; epsilon: 0.002 } }
                        Image {
                            anchors.centerIn: parent
                            width: 12; height: 12
                            sourceSize: Qt.size(24, 24)
                            source: "image://icon/close/" + (closeMa.containsMouse ? "ffffff" : Theme.hex(Theme.fg))
                        }
                        MouseArea {
                            id: closeMa
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: win.closeMonitor()
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Rectangle {
                        Layout.fillWidth: true
                        height: 62
                        radius: 11
                        color: Theme.cardBg
                        border.width: 1
                        border.color: Theme.border
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 6
                            RowLayout {
                                Layout.fillWidth: true
                                Text { text: "CPU"; color: Theme.sub; font.family: "Inter"; font.pixelSize: 11; Layout.fillWidth: true }
                                Text { text: SysMon.cpuPercent + "%"; color: Theme.fg; font.family: "JetBrains Mono"; font.pixelSize: 12; font.weight: Font.DemiBold }
                            }
                            Rectangle {
                                Layout.fillWidth: true; height: 5; radius: 3; color: Theme.inputBg
                                Rectangle {
                                    width: parent.width * (SysMon.cpuPercent / 100.0)
                                    height: parent.height; radius: 3
                                    color: SysMon.cpuPercent > 85 ? "#f25252" : Theme.accent
                                    Behavior on width {
                                        NumberAnimation {
                                            duration: 220
                                            easing.type: Easing.BezierSpline
                                            easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        height: 62
                        radius: 11
                        color: Theme.cardBg
                        border.width: 1
                        border.color: Theme.border
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 6
                            RowLayout {
                                Layout.fillWidth: true
                                Text { text: "RAM"; color: Theme.sub; font.family: "Inter"; font.pixelSize: 11; Layout.fillWidth: true }
                                Text { text: (SysMon.ramUsedMb / 1024).toFixed(1) + " / " + (SysMon.ramTotalMb / 1024).toFixed(1) + " GB"; color: Theme.fg; font.family: "JetBrains Mono"; font.pixelSize: 12; font.weight: Font.DemiBold }
                            }
                            Rectangle {
                                Layout.fillWidth: true; height: 5; radius: 3; color: Theme.inputBg
                                Rectangle {
                                    width: parent.width * (SysMon.ramPercent / 100.0)
                                    height: parent.height; radius: 3
                                    color: SysMon.ramPercent > 85 ? "#f5b838" : Theme.accent
                                    Behavior on width {
                                        NumberAnimation {
                                            duration: 220
                                            easing.type: Easing.BezierSpline
                                            easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        height: 62
                        radius: 11
                        color: Theme.cardBg
                        border.width: 1
                        border.color: Theme.border
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 4
                            RowLayout {
                                Layout.fillWidth: true
                                Text { text: "ZRAM"; color: Theme.sub; font.family: "Inter"; font.pixelSize: 11; Layout.fillWidth: true }
                                Text { text: SysMon.zramUsedMb + " MB"; color: Theme.fg; font.family: "JetBrains Mono"; font.pixelSize: 12; font.weight: Font.DemiBold }
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                Text { text: "Disk I/O"; color: Theme.sub; font.family: "Inter"; font.pixelSize: 11; Layout.fillWidth: true }
                                Text { text: SysMon.diskMbPerSec.toFixed(1) + " MB/s"; color: Theme.accent; font.family: "JetBrains Mono"; font.pixelSize: 12 }
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: 10
                    Layout.rightMargin: 10
                    Text { text: "Process"; color: Theme.sub; font.family: "Inter"; font.pixelSize: 11; Layout.fillWidth: true }
                    Text { text: "CPU"; color: Theme.sub; font.family: "Inter"; font.pixelSize: 11; Layout.preferredWidth: 54; horizontalAlignment: Text.AlignRight }
                    Text { text: "RAM"; color: Theme.sub; font.family: "Inter"; font.pixelSize: 11; Layout.preferredWidth: 68; horizontalAlignment: Text.AlignRight }
                    Text { text: "Action"; color: Theme.sub; font.family: "Inter"; font.pixelSize: 11; Layout.preferredWidth: 100; horizontalAlignment: Text.AlignRight }
                }

                ListView {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    spacing: 4
                    boundsBehavior: Flickable.DragAndOvershootBounds
                    flickDeceleration: 2200
                    model: SysMon.processes
                    delegate: Rectangle {
                        required property var modelData
                        width: ListView.view.width
                        height: 36
                        radius: 9
                        color: rowMa.containsMouse ? Theme.cardHover : Theme.cardBg
                        Behavior on color { ColorAnimation { duration: 120 } }

                        MouseArea {
                            id: rowMa
                            anchors.fill: parent
                            hoverEnabled: true
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 8
                            spacing: 8

                            Text {
                                text: modelData.name + " (" + modelData.pid + ")"
                                color: Theme.fg
                                font.family: "Inter"
                                font.pixelSize: 12
                                font.weight: Font.Medium
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }

                            Text {
                                text: modelData.cpuPct.toFixed(1) + "%"
                                color: modelData.cpuPct > 35 ? "#f5b838" : Theme.sub
                                font.family: "JetBrains Mono"
                                font.pixelSize: 12
                                Layout.preferredWidth: 54
                                horizontalAlignment: Text.AlignRight
                            }

                            Text {
                                text: modelData.rssMb + " MB"
                                color: Theme.fg
                                font.family: "JetBrains Mono"
                                font.pixelSize: 12
                                Layout.preferredWidth: 68
                                horizontalAlignment: Text.AlignRight
                            }

                            Row {
                                spacing: 5
                                Layout.preferredWidth: 100
                                layoutDirection: Qt.RightToLeft

                                Rectangle {
                                    visible: modelData.canKill
                                    width: 44; height: 24; radius: 6
                                    color: killMa.containsMouse ? "#dc2626" : Qt.rgba(0.86, 0.20, 0.20, 0.24)
                                    scale: killMa.pressed ? 0.92 : 1.0
                                    Behavior on color { ColorAnimation { duration: 110 } }
                                    Behavior on scale { SpringAnimation { spring: 6.0; damping: 0.46; epsilon: 0.002 } }
                                    Text { anchors.centerIn: parent; text: "Kill"; color: killMa.containsMouse ? "#ffffff" : "#fca5a5"; font.family: "Inter"; font.pixelSize: 11 }
                                    MouseArea {
                                        id: killMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        onClicked: SysMon.killProcess(modelData.pid)
                                    }
                                }

                                Rectangle {
                                    visible: modelData.canKill
                                    width: 44; height: 24; radius: 6
                                    color: endMa.containsMouse ? Theme.cardHover : Theme.inputBg
                                    border.width: 1
                                    border.color: Theme.border
                                    scale: endMa.pressed ? 0.92 : 1.0
                                    Behavior on color { ColorAnimation { duration: 110 } }
                                    Behavior on scale { SpringAnimation { spring: 6.0; damping: 0.46; epsilon: 0.002 } }
                                    Text { anchors.centerIn: parent; text: "End"; color: Theme.fg; font.family: "Inter"; font.pixelSize: 11 }
                                    MouseArea {
                                        id: endMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        onClicked: SysMon.endProcess(modelData.pid)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
