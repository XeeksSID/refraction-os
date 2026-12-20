import QtQuick
import QtQuick.Layouts
import QtQuick.Window

Window {
    id: win
    color: "transparent"
    flags: Qt.FramelessWindowHint
    visible: false

    property int selectedIdx: 0
    property bool shown: false

    function openTaskView() {
        if (visible && shown) return
        closeTimer.stop()
        selectedIdx = 0
        Layer.configure(win, "overlay", true, true, true, true, -1, 0, 0, 0, 0, "exclusive", "refraction-taskview")
        shown = false
        visible = true
        openTimer.restart()
        keyTrap.forceActiveFocus()
    }

    function closeTaskView() {
        if (!visible) return
        openTimer.stop()
        if (!shown) {
            visible = false
            return
        }
        shown = false
        closeTimer.restart()
    }

    function toggleTaskView() {
        if (visible && shown) closeTaskView()
        else openTaskView()
    }

    function focusSelected() {
        const vs = Wayfire.views
        if (vs.length > 0 && selectedIdx >= 0 && selectedIdx < vs.length) {
            const v = vs[selectedIdx]
            closeTaskView()
            if (v.minimized) Wayfire.setMinimized(v.id, false)
            Wayfire.focusView(v.id)
        }
    }

    Timer {
        id: openTimer
        interval: 16
        onTriggered: win.shown = true
    }

    Timer {
        id: closeTimer
        interval: 170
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

        Behavior on color { ColorAnimation { duration: win.shown ? 220 : 155 } }

        Keys.onPressed: (event) => {
            const n = Wayfire.views.length
            if (event.key === Qt.Key_Escape) {
                win.closeTaskView()
                event.accepted = true
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                win.focusSelected()
                event.accepted = true
            } else if ((event.key === Qt.Key_Right || event.key === Qt.Key_Tab) && n > 0) {
                win.selectedIdx = (win.selectedIdx + 1) % n
                event.accepted = true
            } else if (event.key === Qt.Key_Left && n > 0) {
                win.selectedIdx = (win.selectedIdx - 1 + n) % n
                event.accepted = true
            } else if (event.key === Qt.Key_Down && n > 0) {
                win.selectedIdx = Math.min(n - 1, win.selectedIdx + 3)
                event.accepted = true
            } else if (event.key === Qt.Key_Up && n > 0) {
                win.selectedIdx = Math.max(0, win.selectedIdx - 3)
                event.accepted = true
            }
        }

        MouseArea {
            anchors.fill: parent
            onClicked: win.closeTaskView()
        }

        Rectangle {
            id: card
            width: 640
            height: 380
            anchors.centerIn: parent
            radius: 18
            color: Theme.glassBg
            border.width: 1
            border.color: Theme.border
            opacity: win.shown ? 1.0 : 0.0
            scale: win.shown ? 1.0 : 1.04

            Behavior on opacity {
                NumberAnimation {
                    duration: win.shown ? 210 : 150
                    easing.type: win.shown ? Easing.OutQuint : Easing.InCubic
                }
            }
            Behavior on scale {
                NumberAnimation {
                    duration: win.shown ? 260 : 165
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
                }
            }

            MouseArea { anchors.fill: parent }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 20
                spacing: 14

                RowLayout {
                    Layout.fillWidth: true

                    Text {
                        text: "Open Windows"
                        color: Theme.fg
                        font.family: "Inter"
                        font.pixelSize: 16
                        font.weight: Font.DemiBold
                        Layout.fillWidth: true
                    }

                    Text {
                        text: "Enter to switch · Esc to close"
                        color: Theme.sub
                        font.family: "Inter"
                        font.pixelSize: 12
                    }
                }

                Text {
                    visible: Wayfire.views.length === 0
                    text: "No open windows"
                    color: Theme.sub
                    font.family: "Inter"
                    font.pixelSize: 14
                    Layout.alignment: Qt.AlignCenter
                    Layout.fillHeight: true
                }

                GridView {
                    id: viewGrid
                    visible: Wayfire.views.length > 0
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    cellWidth: Math.floor(width / 3)
                    cellHeight: 98
                    model: Wayfire.views

                    delegate: Item {
                        required property var modelData
                        required property int index
                        width: viewGrid.cellWidth
                        height: viewGrid.cellHeight

                        readonly property bool isSel: index === win.selectedIdx
                        readonly property bool isAct: modelData.activated && !modelData.minimized

                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: 5
                            radius: 12
                            color: (tileMa.containsMouse || isSel) ? Theme.cardHover : Theme.cardBg
                            border.width: 1
                            border.color: (isSel || isAct) ? Theme.accent : Theme.border
                            scale: tileMa.pressed ? 0.95 : (tileMa.containsMouse ? 1.02 : 1.0)

                            Behavior on color { ColorAnimation { duration: 130 } }
                            Behavior on scale { SpringAnimation { spring: 6.0; damping: 0.46; epsilon: 0.002 } }

                            MouseArea {
                                id: tileMa
                                anchors.fill: parent
                                hoverEnabled: true
                                acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                                onEntered: win.selectedIdx = index
                                onClicked: (mouse) => {
                                    if (mouse.button === Qt.MiddleButton) {
                                        Wayfire.closeView(modelData.id)
                                    } else {
                                        win.closeTaskView()
                                        if (modelData.minimized) Wayfire.setMinimized(modelData.id, false)
                                        Wayfire.focusView(modelData.id)
                                    }
                                }
                            }

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 10
                                spacing: 6

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Text {
                                        text: (modelData.title && modelData.title.length > 0) ? modelData.title : (modelData.appId || "Window")
                                        color: Theme.fg
                                        font.family: "Inter"
                                        font.pixelSize: 13
                                        font.weight: Font.Medium
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }

                                    Rectangle {
                                        width: 20; height: 20
                                        radius: 6
                                        color: xMa.containsMouse ? "#dc2626" : "transparent"
                                        Behavior on color { ColorAnimation { duration: 120 } }

                                        Image {
                                            anchors.centerIn: parent
                                            width: 11; height: 11
                                            sourceSize: Qt.size(22, 22)
                                            source: "image://icon/close/" + (xMa.containsMouse ? "ffffff" : Theme.hex(Theme.sub))
                                        }

                                        MouseArea {
                                            id: xMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            onClicked: Wayfire.closeView(modelData.id)
                                        }
                                    }
                                }

                                Item { Layout.fillHeight: true }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Rectangle {
                                        width: 7; height: 7
                                        radius: 4
                                        color: isAct ? Theme.accent : Theme.sub
                                    }

                                    Text {
                                        text: isAct ? "Active" : (modelData.minimized ? "Minimized" : "Open")
                                        color: isAct ? Theme.accent : Theme.sub
                                        font.family: "Inter"
                                        font.pixelSize: 11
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
