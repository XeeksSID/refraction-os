import QtQuick
import QtQuick.Layouts
import QtQuick.Window

Window {
    id: win
    color: "transparent"
    flags: Qt.FramelessWindowHint
    visible: false

    property int selectedIdx: 0

    function openTaskView() {
        if (visible) return
        selectedIdx = 0
        Layer.configure(win, "overlay", true, true, true, true, -1, 0, 0, 0, 0, "exclusive", "refraction-taskview")
        visible = true
        keyTrap.forceActiveFocus()
    }

    function closeTaskView() {
        visible = false
    }

    function toggleTaskView() {
        if (visible) closeTaskView()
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

    Rectangle {
        id: keyTrap
        anchors.fill: parent
        color: Theme.isLight ? Qt.rgba(0.95, 0.93, 0.90, 0.34) : Qt.rgba(0.03, 0.05, 0.08, 0.42)
        focus: true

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
            width: 720
            height: 450
            anchors.centerIn: parent
            radius: Theme.radius + 2
            color: Theme.glassBg
            border.width: 1
            border.color: Theme.border

            opacity: win.visible ? 1.0 : 0.0
            scale: win.visible ? 1.0 : 0.96
            Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
            Behavior on scale { SpringAnimation { spring: 5.5; damping: 0.45 } }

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
                        text: "Enter to switch  ·  Esc to close"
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
                    cellHeight: 158
                    model: Wayfire.views

                    delegate: Item {
                        required property var modelData
                        required property int index
                        width: viewGrid.cellWidth
                        height: viewGrid.cellHeight

                        readonly property bool isSel: index === win.selectedIdx
                        readonly property bool isAct: modelData.activated && !modelData.minimized
                        readonly property int thumbRev: {
                            const _v = Thumbs.version
                            return Thumbs.revisionFor(modelData.id)
                        }

                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: 5
                            radius: 12
                            color: (tileMa.containsMouse || isSel) ? Theme.cardHover : Theme.cardBg
                            border.width: 1
                            border.color: (isSel || isAct) ? Theme.accent : Theme.border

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
                                anchors.margins: 8
                                spacing: 6

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Text {
                                        text: (modelData.title && modelData.title.length > 0) ? modelData.title : (modelData.appId || "Window")
                                        color: Theme.fg
                                        font.family: "Inter"
                                        font.pixelSize: 12
                                        font.weight: Font.Medium
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }

                                    Rectangle {
                                        width: 18; height: 18
                                        radius: 9
                                        color: xMa.containsMouse ? "#ff5f57" : "transparent"

                                        Image {
                                            anchors.centerIn: parent
                                            width: 10; height: 10
                                            sourceSize: Qt.size(20, 20)
                                            source: "image://icon/close/" + (xMa.containsMouse ? "4d0000" : Theme.hex(Theme.sub))
                                        }

                                        MouseArea {
                                            id: xMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            onClicked: Wayfire.closeView(modelData.id)
                                        }
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    radius: 7
                                    clip: true
                                    color: Theme.isLight ? Qt.rgba(0.12, 0.16, 0.22, 0.08) : Qt.rgba(0.04, 0.06, 0.09, 0.78)
                                    border.width: 1
                                    border.color: Theme.border

                                    Image {
                                        anchors.fill: parent
                                        fillMode: Image.PreserveAspectCrop
                                        smooth: true
                                        cache: false
                                        visible: thumbRev > 0
                                        source: thumbRev > 0 ? ("image://thumb/" + modelData.id + "/" + thumbRev) : ""
                                    }

                                    Text {
                                        visible: thumbRev === 0
                                        anchors.centerIn: parent
                                        text: isAct ? "Active" : (modelData.minimized ? "Minimized" : "Open")
                                        color: Theme.sub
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
