import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window

Window {
    id: focusWin
    width: 308
    height: 320
    minimumWidth: 308
    maximumWidth: 308
    minimumHeight: 320
    maximumHeight: 320
    color: "transparent"
    flags: Qt.FramelessWindowHint
    property bool layerReady: false
    visible: layerReady && Theme.showFocus

    property bool addingTask: false
    property int editingIndex: -1

    function syncMask() {
        if (!focusWin.visible) return
        Layer.setInputRect(focusWin, 0, 0, focusWin.width, Math.max(84, Math.ceil(card.height)))
    }

    Component.onCompleted: {
        Layer.configure(focusWin, "bottom", true, false, false, true, 0, 48, 0, 0, 32, "ondemand", "refraction-focus")
        layerReady = true
        initMaskTimer.start()
    }

    Timer {
        id: initMaskTimer
        interval: 80
        onTriggered: focusWin.syncMask()
    }

    Rectangle {
        id: card
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: Math.min(parent.height, Math.max(84, Math.ceil(cardCol.implicitHeight + 32)))
        radius: Theme.radius
        color: Theme.glassBg
        border.width: 1
        border.color: Theme.border

        onHeightChanged: focusWin.syncMask()

        HoverHandler { id: cardHover }

        ColumnLayout {
            id: cardCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 16
            spacing: 10

            RowLayout {
                Layout.fillWidth: true

                Text {
                    text: "Focus"
                    color: Theme.fg
                    font.family: "Inter"
                    font.pixelSize: 15
                    font.weight: Font.DemiBold
                    Layout.fillWidth: true
                }

                Rectangle {
                    width: 24; height: 24
                    radius: 7
                    opacity: (cardHover.hovered || focusWin.addingTask) ? 1.0 : 0.0
                    color: addBtnMa.containsMouse ? Theme.cardHover : Theme.cardBg
                    Behavior on opacity { NumberAnimation { duration: 140 } }

                    Image {
                        anchors.centerIn: parent
                        width: 13; height: 13
                        sourceSize: Qt.size(26, 26)
                        source: "image://icon/plus/" + Theme.hex(Theme.fg)
                    }

                    MouseArea {
                        id: addBtnMa
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: {
                            focusWin.editingIndex = -1
                            focusWin.addingTask = !focusWin.addingTask
                            if (focusWin.addingTask) newField.forceActiveFocus()
                        }
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 7

                Repeater {
                    model: Focus.tasks

                    RowLayout {
                        id: taskRow
                        required property var modelData
                        required property int index
                        Layout.fillWidth: true
                        spacing: 9

                        Rectangle {
                            width: 17; height: 17
                            radius: 8.5
                            Layout.alignment: Qt.AlignVCenter
                            color: modelData.done ? Theme.accent : "transparent"
                            border.width: 2
                            border.color: modelData.done ? Theme.accent : Theme.sub

                            Image {
                                visible: modelData.done
                                anchors.centerIn: parent
                                width: 11; height: 11
                                sourceSize: Qt.size(22, 22)
                                source: "image://icon/check/" + Theme.hex(Theme.accentFg)
                            }

                            MouseArea {
                                anchors.fill: parent
                                onClicked: Focus.toggleTask(taskRow.index)
                            }
                        }

                        Text {
                            visible: focusWin.editingIndex !== taskRow.index
                            text: modelData.text
                            color: modelData.done ? Theme.sub : Theme.fg
                            font.family: "Inter"
                            font.pixelSize: 13
                            font.strikeout: modelData.done
                            wrapMode: Text.WordWrap
                            Layout.fillWidth: true

                            MouseArea {
                                anchors.fill: parent
                                onClicked: Focus.toggleTask(taskRow.index)
                                onDoubleClicked: {
                                    focusWin.addingTask = false
                                    focusWin.editingIndex = taskRow.index
                                    editField.text = modelData.text
                                    editField.forceActiveFocus()
                                    editField.selectAll()
                                }
                            }
                        }

                        TextField {
                            id: editField
                            visible: focusWin.editingIndex === taskRow.index
                            Layout.fillWidth: true
                            color: Theme.fg
                            font.family: "Inter"
                            font.pixelSize: 13
                            background: Rectangle {
                                radius: 7
                                color: Theme.inputBg
                                border.width: 1
                                border.color: Theme.accent
                            }
                            onAccepted: {
                                Focus.editTask(taskRow.index, text)
                                focusWin.editingIndex = -1
                            }
                            Keys.onEscapePressed: focusWin.editingIndex = -1
                        }

                        Rectangle {
                            width: 20; height: 20
                            radius: 6
                            opacity: cardHover.hovered ? 0.85 : 0.0
                            color: delMa.containsMouse ? Qt.rgba(0.86, 0.22, 0.22, 0.28) : "transparent"
                            Behavior on opacity { NumberAnimation { duration: 140 } }

                            Image {
                                anchors.centerIn: parent
                                width: 11; height: 11
                                sourceSize: Qt.size(22, 22)
                                source: "image://icon/close/" + (delMa.containsMouse ? "f87171" : Theme.hex(Theme.sub))
                            }

                            MouseArea {
                                id: delMa
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: Focus.removeTask(taskRow.index)
                            }
                        }
                    }
                }
            }

            TextField {
                id: newField
                visible: focusWin.addingTask
                Layout.fillWidth: true
                placeholderText: "Add chapter or task… (Enter)"
                placeholderTextColor: Theme.sub
                color: Theme.fg
                font.family: "Inter"
                font.pixelSize: 13
                background: Rectangle {
                    radius: 8
                    color: Theme.inputBg
                    border.width: 1
                    border.color: Theme.accent
                }
                onAccepted: {
                    Focus.addTask(text)
                    text = ""
                    focusWin.addingTask = false
                }
                Keys.onEscapePressed: {
                    text = ""
                    focusWin.addingTask = false
                }
            }
        }
    }
}
