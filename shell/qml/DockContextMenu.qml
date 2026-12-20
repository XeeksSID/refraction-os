import QtQuick
import QtQuick.Layouts
import QtQuick.Window

Window {
    id: menuWin
    color: "transparent"
    flags: Qt.FramelessWindowHint
    visible: false

    property var currentItem: null
    property real anchorX: 600
    property bool shown: false

    function openFor(itemData, screenCenterX) {
        closeTimer.stop()
        currentItem = itemData
        anchorX = screenCenterX
        Layer.configure(menuWin, "overlay", true, true, true, true, -1, 0, 0, 0, 0, "exclusive", "refraction-dock-menu")
        shown = false
        visible = true
        openTimer.restart()
        keyTrap.forceActiveFocus()
    }

    function closeNow() {
        if (!visible) return
        openTimer.stop()
        if (!shown) {
            visible = false
            currentItem = null
            return
        }
        shown = false
        closeTimer.restart()
    }

    Timer {
        id: openTimer
        interval: 16
        onTriggered: menuWin.shown = true
    }

    Timer {
        id: closeTimer
        interval: 135
        onTriggered: {
            if (!menuWin.shown) {
                menuWin.visible = false
                menuWin.currentItem = null
            }
        }
    }

    Item {
        id: keyTrap
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: menuWin.closeNow()

        MouseArea {
            anchors.fill: parent
            onClicked: menuWin.closeNow()
        }

        Rectangle {
            id: card
            width: 204
            height: col.implicitHeight + 12
            x: Math.max(12, Math.min((menuWin.width > 0 ? menuWin.width : Screen.width) - width - 12, Math.round(menuWin.anchorX - width / 2)))
            y: (menuWin.height > 0 ? menuWin.height : Screen.height) - height - 62
            radius: 13
            color: Theme.glassBg
            border.width: 1
            border.color: Theme.border
            transformOrigin: Item.Bottom

            opacity: menuWin.shown ? 1.0 : 0.0
            scale: menuWin.shown ? 1.0 : 0.92

            transform: Translate {
                y: menuWin.shown ? 0 : 8
                Behavior on y {
                    NumberAnimation {
                        duration: menuWin.shown ? 190 : 130
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
                    }
                }
            }
            Behavior on scale {
                NumberAnimation {
                    duration: menuWin.shown ? 190 : 130
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
                }
            }
            Behavior on opacity {
                NumberAnimation {
                    duration: menuWin.shown ? 150 : 115
                    easing.type: menuWin.shown ? Easing.OutQuint : Easing.InCubic
                }
            }

            MouseArea { anchors.fill: parent }

            ColumnLayout {
                id: col
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 6
                spacing: 3

                Rectangle {
                    visible: menuWin.currentItem && menuWin.currentItem.hasCmd
                    Layout.fillWidth: true
                    height: 32
                    radius: 8
                    color: m1.containsMouse ? Theme.cardHover : "transparent"
                    Behavior on color { ColorAnimation { duration: 110 } }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        text: (menuWin.currentItem && menuWin.currentItem.open)
                            ? "Open New Window"
                            : ("Open " + (menuWin.currentItem ? menuWin.currentItem.name : ""))
                        color: Theme.fg
                        font.family: "Inter"
                        font.pixelSize: 13
                    }

                    MouseArea {
                        id: m1
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: {
                            if (menuWin.currentItem) Apps.launchNewWindow(menuWin.currentItem.key)
                            menuWin.closeNow()
                        }
                    }
                }

                Rectangle {
                    visible: menuWin.currentItem && menuWin.currentItem.open
                    Layout.fillWidth: true
                    height: 32
                    radius: 8
                    color: m2.containsMouse ? Theme.cardHover : "transparent"
                    Behavior on color { ColorAnimation { duration: 110 } }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        text: (menuWin.currentItem && menuWin.currentItem.minimized) ? "Restore Window" : "Minimize"
                        color: Theme.fg
                        font.family: "Inter"
                        font.pixelSize: 13
                    }

                    MouseArea {
                        id: m2
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: {
                            if (menuWin.currentItem) Apps.toggleMinimizeItem(menuWin.currentItem.key)
                            menuWin.closeNow()
                        }
                    }
                }

                Rectangle {
                    visible: menuWin.currentItem && menuWin.currentItem.open
                    Layout.fillWidth: true
                    height: 32
                    radius: 8
                    color: m3.containsMouse ? Qt.rgba(0.86, 0.18, 0.18, 0.24) : "transparent"
                    Behavior on color { ColorAnimation { duration: 110 } }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        text: (menuWin.currentItem && menuWin.currentItem.views && menuWin.currentItem.views.length > 1)
                            ? "Close All Windows"
                            : "Close Window"
                        color: m3.containsMouse ? "#fca5a5" : Theme.fg
                        font.family: "Inter"
                        font.pixelSize: 13
                    }

                    MouseArea {
                        id: m3
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: {
                            if (menuWin.currentItem) Apps.closeAllItem(menuWin.currentItem.key)
                            menuWin.closeNow()
                        }
                    }
                }
            }
        }
    }
}
