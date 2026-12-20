import QtQuick
import QtQuick.Layouts
import QtQuick.Window

Window {
    id: win
    color: "transparent"
    flags: Qt.FramelessWindowHint
    visible: false

    property var filteredItems: []
    property bool shown: false

    function openClipboard() {
        if (visible && shown) return
        closeTimer.stop()
        searchInput.text = ""
        refreshList()
        Layer.configure(win, "overlay", true, true, true, true, -1, 0, 0, 0, 0, "exclusive", "refraction-clipboard")
        shown = false
        visible = true
        openTimer.restart()
        searchInput.forceActiveFocus()
    }

    function closeClipboard() {
        if (!visible) return
        openTimer.stop()
        if (!shown) {
            visible = false
            return
        }
        shown = false
        closeTimer.restart()
    }

    function toggleClipboard() {
        if (visible && shown) closeClipboard()
        else openClipboard()
    }

    function refreshList() {
        filteredItems = Clip.search(searchInput.text)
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

    Connections {
        target: Clip
        function onItemsChanged() {
            if (win.visible) win.refreshList()
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.isLight
               ? Qt.rgba(0.95, 0.93, 0.90, win.shown ? 0.28 : 0.0)
               : Qt.rgba(0.03, 0.05, 0.08, win.shown ? 0.34 : 0.0)
        focus: true
        Keys.onEscapePressed: win.closeClipboard()
        Behavior on color { ColorAnimation { duration: win.shown ? 200 : 145 } }

        MouseArea {
            anchors.fill: parent
            onClicked: win.closeClipboard()
        }

        Rectangle {
            width: 420
            height: 450
            anchors.centerIn: parent
            radius: 18
            color: Theme.glassBg
            border.width: 1
            border.color: Theme.border
            opacity: win.shown ? 1.0 : 0.0
            scale: win.shown ? 1.0 : 0.94

            Behavior on opacity {
                NumberAnimation {
                    duration: win.shown ? 195 : 140
                    easing.type: win.shown ? Easing.OutQuint : Easing.InCubic
                }
            }
            Behavior on scale {
                NumberAnimation {
                    duration: win.shown ? 240 : 155
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
                }
            }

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
                        scale: clrMa.pressed ? 0.93 : 1.0
                        Behavior on color { ColorAnimation { duration: 120 } }
                        Behavior on scale { SpringAnimation { spring: 6.0; damping: 0.46; epsilon: 0.002 } }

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
                                verticalAlignment: Text.AlignVCenter
                                text: "Filter copied text..."
                                color: Theme.sub
                                font.family: "Inter"
                                font.pixelSize: 13
                                visible: searchInput.text.length === 0
                            }
                        }
                    }
                }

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

                ListView {
                    visible: win.filteredItems.length > 0
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    spacing: 6
                    boundsBehavior: Flickable.DragAndOvershootBounds
                    flickDeceleration: 2200
                    model: win.filteredItems
                    delegate: Rectangle {
                        required property var modelData
                        width: ListView.view.width
                        height: 54
                        radius: 10
                        color: itemMa.containsMouse ? Theme.cardHover : Theme.cardBg
                        border.width: 1
                        border.color: itemMa.containsMouse ? Theme.accent : Theme.border
                        scale: itemMa.pressed ? 0.98 : 1.0
                        Behavior on color { ColorAnimation { duration: 120 } }
                        Behavior on scale { SpringAnimation { spring: 6.0; damping: 0.46; epsilon: 0.002 } }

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
                                    text: "Copied at " + modelData.time + " · Click to copy"
                                    color: Theme.sub
                                    font.family: "Inter"
                                    font.pixelSize: 10
                                }
                            }

                            Rectangle {
                                width: 24; height: 24
                                radius: 7
                                color: delMa.containsMouse ? Qt.rgba(0.86, 0.20, 0.20, 0.28) : "transparent"
                                Behavior on color { ColorAnimation { duration: 110 } }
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
