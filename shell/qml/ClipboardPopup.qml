import QtQuick
import QtQuick.Layouts
import QtQuick.Window

Window {
    id: win
    color: "transparent"
    flags: Qt.FramelessWindowHint
    visible: false

    property var filteredItems: []

    function openClipboard() {
        if (visible) return
        searchInput.text = ""
        refreshList()
        Layer.configure(win, "overlay", true, true, true, true, -1, 0, 0, 0, 0, "exclusive", "refraction-clipboard")
        visible = true
        searchInput.forceActiveFocus()
    }

    function closeClipboard() {
        visible = false
    }

    function toggleClipboard() {
        if (visible) closeClipboard()
        else openClipboard()
    }

    function refreshList() {
        filteredItems = Clip.search(searchInput.text)
    }

    Connections {
        target: Clip
        function onItemsChanged() {
            if (win.visible) win.refreshList()
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.isLight ? Qt.rgba(0.95, 0.93, 0.90, 0.28) : Qt.rgba(0.03, 0.05, 0.08, 0.34)
        focus: true
        Keys.onEscapePressed: win.closeClipboard()

        MouseArea {
            anchors.fill: parent
            onClicked: win.closeClipboard()
        }

        Rectangle {
            width: 420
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
                anchors.margins: 16
                spacing: 12

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Image {
                        width: 16; height: 16
                        sourceSize: Qt.size(32, 32)
                        source: "image://icon/clipboard/" + Theme.hex(Theme.accent)
                    }

                    Text {
                        text: "Clipboard History"
                        color: Theme.fg
                        font.family: "Inter"
                        font.pixelSize: 15
                        font.weight: Font.DemiBold
                        Layout.fillWidth: true
                    }

                    Rectangle {
                        visible: Clip.items.length > 0
                        width: clrLbl.implicitWidth + 16
                        height: 26
                        radius: 8
                        color: clrMa.containsMouse ? Qt.rgba(0.86, 0.20, 0.20, 0.28) : Theme.inputBg
                        border.width: 1
                        border.color: clrMa.containsMouse ? "#f87171" : Theme.border

                        Text {
                            id: clrLbl
                            anchors.centerIn: parent
                            text: "Clear All"
                            color: clrMa.containsMouse ? "#fca5a5" : Theme.sub
                            font.family: "Inter"
                            font.pixelSize: 11
                        }

                        MouseArea {
                            id: clrMa
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: Clip.clearAll()
                        }
                    }
                }

                // Search bar
                Rectangle {
                    Layout.fillWidth: true
                    height: 36
                    radius: 10
                    color: Theme.inputBg
                    border.width: 1
                    border.color: searchInput.activeFocus ? Theme.accent : Theme.border

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 8

                        Image {
                            width: 14; height: 14
                            sourceSize: Qt.size(28, 28)
                            source: "image://icon/search/" + Theme.hex(Theme.sub)
                        }

                        TextInput {
                            id: searchInput
                            Layout.fillWidth: true
                            color: Theme.fg
                            font.family: "Inter"
                            font.pixelSize: 13
                            verticalAlignment: TextInput.AlignVCenter
                            onTextChanged: win.refreshList()

                            Text {
                                anchors.fill: parent
                                verticalAlignment: TextInput.AlignVCenter
                                text: "Filter copied text…"
                                color: Theme.sub
                                font.family: "Inter"
                                font.pixelSize: 13
                                visible: searchInput.text.length === 0
                            }
                        }
                    }
                }

                // Empty state
                Text {
                    visible: win.filteredItems.length === 0
                    text: "Copy any text with Ctrl+C and it will appear here (stored in RAM only)."
                    color: Theme.sub
                    font.family: "Inter"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    horizontalAlignment: Text.AlignHCenter
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    verticalAlignment: Text.AlignVCenter
                }

                // Clipboard items
                ListView {
                    visible: win.filteredItems.length > 0
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    spacing: 6
                    model: win.filteredItems

                    delegate: Rectangle {
                        required property var modelData
                        width: ListView.view.width
                        height: 54
                        radius: 10
                        color: itemMa.containsMouse ? Theme.cardHover : Theme.cardBg
                        border.width: 1
                        border.color: itemMa.containsMouse ? Theme.accent : Theme.border

                        MouseArea {
                            id: itemMa
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: {
                                Clip.selectById(modelData.id)
                                win.closeClipboard()
                            }
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 8
                            spacing: 8

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2

                                Text {
                                    text: modelData.preview
                                    color: Theme.fg
                                    font.family: "Inter"
                                    font.pixelSize: 12
                                    elide: Text.ElideRight
                                    maximumLineCount: 2
                                    wrapMode: Text.WordWrap
                                    Layout.fillWidth: true
                                }

                                Text {
                                    text: "Copied at " + modelData.time + "  ·  Click to copy"
                                    color: Theme.sub
                                    font.family: "Inter"
                                    font.pixelSize: 10
                                }
                            }

                            Rectangle {
                                width: 24; height: 24
                                radius: 7
                                color: delMa.containsMouse ? Qt.rgba(0.86, 0.20, 0.20, 0.28) : "transparent"

                                Image {
                                    anchors.centerIn: parent
                                    width: 12; height: 12
                                    sourceSize: Qt.size(24, 24)
                                    source: "image://icon/trash/" + (delMa.containsMouse ? "fca5a5" : Theme.hex(Theme.sub))
                                }

                                MouseArea {
                                    id: delMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: Clip.removeById(modelData.id)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
