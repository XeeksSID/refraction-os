import QtQuick
import QtQuick.Layouts
import QtQuick.Window

QtObject {
    id: root

    property real clickX: 200
    property real clickY: 200

    property Window bgCatcher: Window {
        id: bgWin
        color: "transparent"
        flags: Qt.FramelessWindowHint
        visible: false

        Component.onCompleted: {
            Layer.configure(bgWin, "background", true, true, true, true, -1, 0, 0, 0, 0, "none", "refraction-desktop-menu")
            bgWin.visible = true
        }

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.RightButton
            onClicked: (mouse) => {
                root.clickX = mouse.x
                root.clickY = mouse.y
                menuOverlay.openAt()
            }
        }
    }

    property Window menuOverlay: Window {
        id: menuOverlay
        color: "transparent"
        flags: Qt.FramelessWindowHint
        visible: false

        function openAt() {
            Layer.configure(menuOverlay, "overlay", true, true, true, true, -1, 0, 0, 0, 0, "exclusive", "refraction-desktop-popup")
            visible = true
            keyTrap.forceActiveFocus()
        }

        readonly property var entries: [
            { label: "Personalize & Wallpaper", icon: "palette", action: "studio" },
            { label: "Open Files", icon: "folder", action: "files" },
            { label: "New Folder on Desktop", icon: "plus", action: "newfolder" },
            { sep: true },
            { label: "Snip Screen", icon: "camera", action: "snip" },
            { label: "Task Manager", icon: "activity", action: "sysmon" },
            { label: "Clipboard History (Win+V)", icon: "clipboard", action: "clipboard" },
            { label: "Open Terminal", icon: "terminal", action: "terminal" },
            { label: "Check for Updates", icon: "refresh", action: "updates" },
            { sep: true },
            { label: "Lock Screen", icon: "lock", action: "lock" }
        ]

        function runAction(act) {
            menuOverlay.visible = false
            if (act === "studio") Telemetry.launchDetached("/usr/local/bin/refraction-studio", [])
            else if (act === "files") Telemetry.launchDetached("/usr/local/bin/refraction-files", [])
            else if (act === "newfolder") Apps.createDesktopFolder()
            else if (act === "snip") Telemetry.launchDetached("bash", ["-c", "sleep 0.2 && /usr/local/bin/refraction-screenshot area"])
            else if (act === "sysmon") Telemetry.launchDetached("/usr/local/bin/refraction-sysmon", [])
            else if (act === "clipboard") Telemetry.launchDetached("/usr/local/bin/refraction-clipboard", [])
            else if (act === "terminal") Telemetry.launchDetached("foot", [])
            else if (act === "updates") Telemetry.launchDetached("/usr/local/bin/refraction-update", [])
            else if (act === "lock") Telemetry.launchDetached("/usr/local/bin/refraction-lock", [])
        }

        Item {
            id: keyTrap
            anchors.fill: parent
            focus: true
            Keys.onEscapePressed: menuOverlay.visible = false

            MouseArea {
                anchors.fill: parent
                onClicked: menuOverlay.visible = false
            }

            Rectangle {
                id: card
                width: 236
                height: menuCol.implicitHeight + 12
                x: Math.max(10, Math.min((menuOverlay.width > 0 ? menuOverlay.width : Screen.width) - width - 10, Math.round(root.clickX)))
                y: Math.max(46, Math.min((menuOverlay.height > 0 ? menuOverlay.height : Screen.height) - height - 76, Math.round(root.clickY)))
                radius: 13
                color: Theme.glassBg
                border.width: 1
                border.color: Theme.border

                MouseArea { anchors.fill: parent }

                ColumnLayout {
                    id: menuCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 6
                    spacing: 2

                    Repeater {
                        model: menuOverlay.entries

                        Item {
                            required property var modelData
                            Layout.fillWidth: true
                            implicitHeight: modelData.sep ? 9 : 31

                            Rectangle {
                                visible: !!modelData.sep
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                height: 1
                                color: Theme.border
                            }

                            Rectangle {
                                visible: !modelData.sep
                                anchors.fill: parent
                                radius: 8
                                color: rowMa.containsMouse ? Theme.cardHover : "transparent"

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    spacing: 10

                                    Image {
                                        width: 14; height: 14
                                        sourceSize: Qt.size(28, 28)
                                        source: modelData.icon ? ("image://icon/" + modelData.icon + "/" + Theme.hex(rowMa.containsMouse ? Theme.accent : Theme.sub)) : ""
                                    }

                                    Text {
                                        text: modelData.label || ""
                                        color: Theme.fg
                                        font.family: "Inter"
                                        font.pixelSize: 13
                                        Layout.fillWidth: true
                                    }
                                }

                                MouseArea {
                                    id: rowMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: menuOverlay.runAction(modelData.action)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
