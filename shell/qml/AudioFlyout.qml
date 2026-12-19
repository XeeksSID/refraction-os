import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window

Window {
    id: flyout
    color: "transparent"
    flags: Qt.FramelessWindowHint
    visible: false

    signal requestClose()

    function configureLayer() {
        Layer.configure(flyout, "overlay", true, true, true, true, -1, 0, 0, 0, 0, "exclusive", "refraction-audio-flyout")
    }

    Component.onCompleted: configureLayer()

    onVisibleChanged: {
        if (visible) {
            configureLayer()
            keyTrap.forceActiveFocus()
        }
    }

    Item {
        id: keyTrap
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: flyout.requestClose()

        MouseArea {
            anchors.fill: parent
            onClicked: flyout.requestClose()
        }

        Rectangle {
            id: card
            width: 320
            height: cardCol.implicitHeight + 28
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.topMargin: 48
            radius: 16
            color: Theme.glassBg
            border.width: 1
            border.color: Theme.border

            opacity: flyout.visible ? 1.0 : 0.0
            transform: Translate {
                y: flyout.visible ? 0 : -10
                Behavior on y { SpringAnimation { spring: 5.5; damping: 0.45 } }
            }
            Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

            MouseArea { anchors.fill: parent }

            ColumnLayout {
                id: cardCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 14
                spacing: 12

                RowLayout {
                    Layout.fillWidth: true

                    Text {
                        text: "Sound & Output"
                        color: Theme.fg
                        font.family: "Inter"
                        font.pixelSize: 13.5
                        font.weight: Font.DemiBold
                        Layout.fillWidth: true
                    }

                    Rectangle {
                        width: muteLbl.implicitWidth + 18
                        height: 26
                        radius: 8
                        color: muteMa.containsMouse ? Theme.cardHover : Theme.inputBg
                        border.width: 1
                        border.color: Audio.muted ? Theme.accent : Theme.border

                        Text {
                            id: muteLbl
                            anchors.centerIn: parent
                            text: Audio.muted ? "Unmute" : "Mute"
                            color: Theme.fg
                            font.family: "Inter"
                            font.pixelSize: 11.5
                            font.weight: Font.Medium
                        }

                        MouseArea {
                            id: muteMa
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: Audio.toggleMute()
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Image {
                        width: 16; height: 16
                        sourceSize: Qt.size(32, 32)
                        source: "image://icon/" + ((Audio.muted || Audio.volume <= 0) ? "vol-mute" : "vol-high") + "/" + Theme.hex(Theme.sub)
                    }

                    Slider {
                        id: volSlider
                        Layout.fillWidth: true
                        from: 0
                        to: 100
                        stepSize: 1
                        value: Audio.volume
                        onMoved: Audio.setVolume(Math.round(value))

                        background: Rectangle {
                            x: volSlider.leftPadding
                            y: volSlider.topPadding + volSlider.availableHeight / 2 - height / 2
                            width: volSlider.availableWidth
                            height: 6
                            radius: 3
                            color: Theme.inputBg

                            Rectangle {
                                width: Audio.muted ? 0 : (volSlider.visualPosition * parent.width)
                                height: parent.height
                                radius: 3
                                color: Theme.accent
                            }
                        }

                        handle: Rectangle {
                            x: volSlider.leftPadding + volSlider.visualPosition * (volSlider.availableWidth - width)
                            y: volSlider.topPadding + volSlider.availableHeight / 2 - height / 2
                            width: 14
                            height: 14
                            radius: 7
                            color: Theme.fg
                            border.width: 1
                            border.color: Theme.border
                        }
                    }

                    Text {
                        text: Audio.muted ? "Mute" : (Audio.volume + "%")
                        color: Theme.sub
                        font.family: "Inter"
                        font.pixelSize: 12
                        font.weight: Font.Medium
                        Layout.preferredWidth: 34
                        horizontalAlignment: Text.AlignRight
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: Theme.border
                }

                Text {
                    text: "Output Device"
                    color: Theme.sub
                    font.family: "Inter"
                    font.pixelSize: 11.5
                    font.weight: Font.Medium
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: Audio.sinks

                        Rectangle {
                            required property var modelData
                            Layout.fillWidth: true
                            height: 34
                            radius: 10
                            color: modelData.active
                                ? Theme.cardHover
                                : (sinkMa.containsMouse ? Theme.cardBg : Qt.rgba(Theme.cardBg.r, Theme.cardBg.g, Theme.cardBg.b, 0.03))
                            border.width: 1
                            border.color: modelData.active ? Theme.accent : Theme.border

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                spacing: 8

                                Rectangle {
                                    width: 7; height: 7; radius: 3.5
                                    color: modelData.active ? Theme.accent : "transparent"
                                    border.width: modelData.active ? 0 : 1
                                    border.color: Theme.sub
                                }

                                Text {
                                    text: modelData.description
                                    color: Theme.fg
                                    font.family: "Inter"
                                    font.pixelSize: 12
                                    font.weight: modelData.active ? Font.DemiBold : Font.Normal
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }
                            }

                            MouseArea {
                                id: sinkMa
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: Audio.setDefaultSink(modelData.name)
                            }
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: 30
                    radius: 9
                    color: mixMa.containsMouse ? Theme.cardHover : Theme.inputBg
                    border.width: 1
                    border.color: Theme.border

                    Text {
                        anchors.centerIn: parent
                        text: "App Volume Mixer…"
                        color: Theme.fg
                        font.family: "Inter"
                        font.pixelSize: 11.5
                        font.weight: Font.Medium
                    }

                    MouseArea {
                        id: mixMa
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: {
                            Telemetry.launchDetached("pavucontrol", [])
                            flyout.requestClose()
                        }
                    }
                }
            }
        }
    }
}
