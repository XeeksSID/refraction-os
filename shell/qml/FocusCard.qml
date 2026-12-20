import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window

Window {
    id: focusWin
    width: 276
    height: Math.max(112, Math.min(360, Math.ceil(cardCol.implicitHeight + 28)))
    color: "transparent"
    flags: Qt.FramelessWindowHint
    property bool layerReady: false
    visible: layerReady && Theme.showFocus

    property bool addingTask: false
    property int editingIndex: -1

    Component.onCompleted: {
        Layer.configure(focusWin, "bottom", true, false, false, true, 0, 38, 0, 0, 28, "ondemand", "refraction-focus")
        layerReady = true
    }

    Rectangle {
        id: card
        anchors.fill: parent
        radius: 15
        color: Theme.glassBg
        border.width: 1
        border.color: Theme.border

        Rectangle {
            anchors.fill: parent
            anchors.margins: 1
            radius: 14
            gradient: Gradient {
                GradientStop {
                    position: 0.0
                    color: Theme.isLight ? Qt.rgba(1.0, 1.0, 1.0, 0.34) : Qt.rgba(1.0, 1.0, 1.0, 0.11)
                }
                GradientStop {
                    position: 0.32
                    color: Qt.rgba(1.0, 1.0, 1.0, 0.0)
                }
            }
        }

        HoverHandler { id: cardHover }

        ColumnLayout {
            id: cardCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 14
            spacing: 9

            RowLayout {
                Layout.fillWidth: true

                Text {
                    text: "Focus"
                    color: Theme.fg
                    font.family: "Inter"
                    font.pixelSize: 13.5
                    font.weight: Font.DemiBold
                    Layout.fillWidth: true
                }

                Rectangle {
                    width: 22; height: 22
                    radius: 7
                    opacity: (cardHover.hovered || focusWin.addingTask) ? 1.0 : 0.0
                    color: addBtnMa.containsMouse ? Theme.cardHover : Theme.cardBg
                    Behavior on opacity { NumberAnimation { duration: Theme.durMicro } }

                    Image {
                        anchors.centerIn: parent
                        width: 12; height: 12
                        sourceSize: Qt.size(24, 24)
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
                spacing: 6

                Repeater {
                    model: Focus.tasks

                    RowLayout {
                        id: taskRow
                        required property var modelData
                        required property int index
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            width: 15; height: 15
                            radius: 7.5
                            Layout.alignment: Qt.AlignVCenter
                            color: modelData.done ? Theme.accent : "transparent"
                            border.width: 1.5
                            border.color: modelData.done ? Theme.accent : Theme.sub

                            Image {
                                visible: modelData.done
                                anchors.centerIn: parent
                                width: 10; height: 10
                                sourceSize: Qt.size(20, 20)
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
                            font.pixelSize: 12.5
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
                            font.pixelSize: 12.5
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
                            width: 18; height: 18
                            radius: 6
                            opacity: cardHover.hovered ? 0.85 : 0.0
                            color: delMa.containsMouse ? Qt.rgba(0.86, 0.22, 0.22, 0.28) : "transparent"
                            Behavior on opacity { NumberAnimation { duration: Theme.durMicro } }

                            Image {
                                anchors.centerIn: parent
                                width: 10; height: 10
                                sourceSize: Qt.size(20, 20)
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
                font.pixelSize: 12.5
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
