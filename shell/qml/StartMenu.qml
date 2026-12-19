import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window

Window {
    id: win
    color: "transparent"
    flags: Qt.FramelessWindowHint
    visible: false

    signal requestPowerOverlay()

    property var appsModel: []
    property int selectedIdx: 0
    property double lastClosedMs: 0

    function openMenu() {
        if (visible) return
        if (Date.now() - lastClosedMs < 240) return
        searchField.text = ""
        refreshModel()
        Layer.configure(win, "overlay", true, true, true, true, -1, 0, 0, 0, 0, "exclusive", "refraction-launcher")
        visible = true
        searchField.forceActiveFocus()
    }

    function closeMenu() {
        if (!visible) return
        lastClosedMs = Date.now()
        visible = false
    }

    function toggleMenu() {
        if (visible) closeMenu()
        else openMenu()
    }

    function refreshModel() {
        appsModel = Launcher.searchStartApps(searchField.text)
        selectedIdx = 0
    }

    function activateSelected() {
        if (appsModel.length > 0 && selectedIdx >= 0 && selectedIdx < appsModel.length) {
            const item = appsModel[selectedIdx]
            closeMenu()
            Launcher.executeItem(item)
        }
    }

    Item {
        id: rootItem
        anchors.fill: parent
        focus: true

        Keys.onPressed: (event) => {
            const cols = 4
            if (event.key === Qt.Key_Escape) {
                win.closeMenu()
                event.accepted = true
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                win.activateSelected()
                event.accepted = true
            } else if (event.key === Qt.Key_Right && win.appsModel.length > 0) {
                win.selectedIdx = (win.selectedIdx + 1) % win.appsModel.length
                event.accepted = true
            } else if (event.key === Qt.Key_Left && win.appsModel.length > 0) {
                win.selectedIdx = (win.selectedIdx - 1 + win.appsModel.length) % win.appsModel.length
                event.accepted = true
            } else if (event.key === Qt.Key_Down && win.appsModel.length > 0) {
                win.selectedIdx = Math.min(win.appsModel.length - 1, win.selectedIdx + cols)
                event.accepted = true
            } else if (event.key === Qt.Key_Up && win.appsModel.length > 0) {
                win.selectedIdx = Math.max(0, win.selectedIdx - cols)
                event.accepted = true
            }
        }

        // Click anywhere outside the Start card to dismiss
        MouseArea {
            anchors.fill: parent
            onClicked: win.closeMenu()
        }

        Rectangle {
            id: panel
            width: 516
            height: 454
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 78
            radius: Theme.radius + 4
            color: Theme.glassBg
            border.width: 1
            border.color: Theme.border

            opacity: win.visible ? 1.0 : 0.0
            transform: Translate {
                y: win.visible ? 0 : 14
                Behavior on y { SpringAnimation { spring: 5.5; damping: 0.44 } }
            }
            Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

            MouseArea { anchors.fill: parent }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 18
                spacing: 14

                // Search bar
                Rectangle {
                    Layout.fillWidth: true
                    height: 40
                    radius: 11
                    color: Theme.inputBg
                    border.width: 1
                    border.color: searchField.activeFocus ? Theme.accent : Theme.border

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 10

                        Image {
                            width: 15; height: 15
                            sourceSize: Qt.size(30, 30)
                            source: "image://icon/search/" + Theme.hex(Theme.sub)
                        }

                        TextInput {
                            id: searchField
                            Layout.fillWidth: true
                            color: Theme.fg
                            selectionColor: Theme.accent
                            selectedTextColor: Theme.accentFg
                            font.family: "Inter"
                            font.pixelSize: 13
                            verticalAlignment: TextInput.AlignVCenter
                            onTextChanged: win.refreshModel()

                            Text {
                                anchors.fill: parent
                                verticalAlignment: Text.AlignVCenter
                                text: "Search apps…"
                                color: Theme.sub
                                font.family: "Inter"
                                font.pixelSize: 13
                                visible: searchField.text.length === 0
                            }
                        }
                    }
                }

                // Scrollable 4-column App Grid
                GridView {
                    id: appGrid
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    cellWidth: Math.floor(width / 4)
                    cellHeight: 86
                    model: win.appsModel

                    delegate: Item {
                        required property var modelData
                        required property int index
                        width: appGrid.cellWidth
                        height: appGrid.cellHeight

                        readonly property bool isSel: index === win.selectedIdx

                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: 4
                            radius: 12
                            color: (tileMa.containsMouse || isSel) ? Theme.cardHover : "transparent"
                            border.width: isSel ? 1 : 0
                            border.color: Theme.accent
                            Behavior on color { ColorAnimation { duration: 100 } }

                            Column {
                                anchors.centerIn: parent
                                spacing: 7
                                width: parent.width - 10

                                Image {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: 34; height: 34
                                    sourceSize: Qt.size(68, 68)
                                    smooth: true
                                    source: modelData.isSvg
                                        ? ("image://icon/" + modelData.icon + "/" + Theme.hex(Theme.fg))
                                        : ("image://appicon/" + Apps.encodeIcon(modelData.icon))
                                }

                                Text {
                                    width: parent.width
                                    horizontalAlignment: Text.AlignHCenter
                                    text: modelData.title
                                    color: Theme.fg
                                    font.family: "Inter"
                                    font.pixelSize: 12
                                    font.weight: Font.Medium
                                    elide: Text.ElideRight
                                }
                            }

                            MouseArea {
                                id: tileMa
                                anchors.fill: parent
                                hoverEnabled: true
                                onEntered: win.selectedIdx = index
                                onClicked: {
                                    win.closeMenu()
                                    Launcher.executeItem(modelData)
                                }
                            }
                        }
                    }
                }

                // Bottom User & Power Footer
                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: Theme.border
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Rectangle {
                        width: 28; height: 28
                        radius: 14
                        color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.24)
                        border.width: 1
                        border.color: Theme.border

                        Text {
                            anchors.centerIn: parent
                            text: Launcher.displayName.length > 0 ? Launcher.displayName.charAt(0).toUpperCase() : "U"
                            color: Theme.fg
                            font.family: "Inter"
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }
                    }

                    Text {
                        text: Launcher.displayName
                        color: Theme.fg
                        font.family: "Inter"
                        font.pixelSize: 13
                        font.weight: Font.Medium
                        Layout.fillWidth: true
                    }

                    // Lock Button
                    Rectangle {
                        width: 32; height: 32
                        radius: 9
                        color: lockMa.containsMouse ? Theme.cardHover : Theme.cardBg
                        border.width: 1
                        border.color: Theme.border

                        Image {
                            anchors.centerIn: parent
                            width: 14; height: 14
                            sourceSize: Qt.size(28, 28)
                            source: "image://icon/lock/" + Theme.hex(Theme.fg)
                        }

                        MouseArea {
                            id: lockMa
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: {
                                win.closeMenu()
                                Launcher.triggerLock()
                            }
                        }
                    }

                    // Sleep Button
                    Rectangle {
                        width: 32; height: 32
                        radius: 9
                        color: sleepMa.containsMouse ? Theme.cardHover : Theme.cardBg
                        border.width: 1
                        border.color: Theme.border

                        Image {
                            anchors.centerIn: parent
                            width: 14; height: 14
                            sourceSize: Qt.size(28, 28)
                            source: "image://icon/moon/" + Theme.hex(Theme.fg)
                        }

                        MouseArea {
                            id: sleepMa
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: {
                                win.closeMenu()
                                Telemetry.suspendSystem()
                            }
                        }
                    }

                    // Power Menu Button
                    Rectangle {
                        width: 32; height: 32
                        radius: 9
                        color: pwrMa.containsMouse ? Qt.rgba(0.86, 0.20, 0.20, 0.30) : Theme.cardBg
                        border.width: 1
                        border.color: pwrMa.containsMouse ? "#f87171" : Theme.border

                        Image {
                            anchors.centerIn: parent
                            width: 14; height: 14
                            sourceSize: Qt.size(28, 28)
                            source: "image://icon/power/" + (pwrMa.containsMouse ? "fca5a5" : Theme.hex(Theme.fg))
                        }

                        MouseArea {
                            id: pwrMa
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: {
                                win.closeMenu()
                                win.requestPowerOverlay()
                            }
                        }
                    }
                }
            }
        }
    }
}
