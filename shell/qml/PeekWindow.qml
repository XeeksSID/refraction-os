import QtQuick
import QtQuick.Window

Window {
    id: peek
    color: "transparent"
    flags: Qt.FramelessWindowHint
    visible: false

    property var currentItem: null
    property bool dockHovered: false
    readonly property bool pointerInside: peekHover.hovered

    readonly property var viewList: (currentItem && currentItem.views) ? currentItem.views.slice(0, 5) : []
    readonly property int cardW: 198
    readonly property int cardH: 88
    readonly property int cardGap: 8
    readonly property int pad: 8
    readonly property int bridgeH: 12

    readonly property int panelW: Math.max(cardW + pad * 2, pad * 2 + viewList.length * cardW + Math.max(0, viewList.length - 1) * cardGap)
    readonly property int panelH: cardH + pad * 2

    width: panelW
    height: panelH + bridgeH

    function openFor(itemData, screenCenterX) {
        if (!itemData || !itemData.views || itemData.views.length === 0) {
            closeNow()
            return
        }
        closeTimer.stop()
        currentItem = itemData
        const n = Math.min(5, itemData.views.length)
        const pw = pad * 2 + n * cardW + Math.max(0, n - 1) * cardGap
        const clampedX = Math.max(12, Math.min(Screen.width - pw - 12, Math.round(screenCenterX - pw / 2)))
        if (!visible) {
            Layer.configure(peek, "overlay", false, true, true, false, 0, 0, 66, clampedX, 0, "none", "refraction-dock-peek")
            visible = true
        } else {
            Layer.setMargins(peek, 0, 66, clampedX, 0)
        }
    }

    function scheduleClose() {
        if (visible) closeTimer.restart()
    }

    function closeNow() {
        closeTimer.stop()
        visible = false
        currentItem = null
    }

    onDockHoveredChanged: {
        if (dockHovered) closeTimer.stop()
        else if (!peekHover.hovered) scheduleClose()
    }

    Timer {
        id: closeTimer
        interval: 320
        onTriggered: {
            if (!peekHover.hovered && !peek.dockHovered) {
                peek.closeNow()
            }
        }
    }

    Item {
        anchors.fill: parent

        HoverHandler {
            id: peekHover
            onHoveredChanged: {
                if (hovered) closeTimer.stop()
                else if (!peek.dockHovered) closeTimer.restart()
            }
        }

        Rectangle {
            id: panel
            width: peek.panelW
            height: peek.panelH
            radius: 14
            y: peek.visible ? 0 : 8
            opacity: peek.visible ? 1.0 : 0.0
            color: Theme.glassBg
            border.width: 1
            border.color: Theme.border

            Behavior on y { SpringAnimation { spring: 5.5; damping: 0.45 } }
            Behavior on opacity { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

            Row {
                anchors.centerIn: parent
                spacing: peek.cardGap

                Repeater {
                    model: peek.viewList

                    Rectangle {
                        id: card
                        required property var modelData
                        width: peek.cardW
                        height: peek.cardH
                        radius: 10

                        readonly property bool isAct: modelData.activated && !modelData.minimized
                        readonly property bool isMin: modelData.minimized

                        color: cardMa.containsMouse ? Theme.cardHover : Theme.cardBg
                        border.width: 1
                        border.color: (cardMa.containsMouse || isAct) ? Theme.accent : Theme.border
                        Behavior on color { ColorAnimation { duration: 100 } }

                        MouseArea {
                            id: cardMa
                            anchors.fill: parent
                            hoverEnabled: true
                            acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                            onClicked: (mouse) => {
                                if (mouse.button === Qt.MiddleButton) {
                                    Wayfire.closeView(modelData.id)
                                } else {
                                    if (modelData.minimized) Wayfire.setMinimized(modelData.id, false)
                                    Wayfire.focusView(modelData.id)
                                    peek.closeNow()
                                }
                            }
                        }

                        Row {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 8
                            spacing: 6

                            Image {
                                width: 15; height: 15
                                sourceSize: Qt.size(30, 30)
                                anchors.verticalCenter: parent.verticalCenter
                                source: peek.currentItem ? ("image://appicon/" + Apps.encodeIcon(peek.currentItem.icon)) : ""
                            }

                            Text {
                                width: card.width - 56
                                anchors.verticalCenter: parent.verticalCenter
                                text: (modelData.title && modelData.title.length > 0) ? modelData.title : (peek.currentItem ? peek.currentItem.name : "Window")
                                color: Theme.fg
                                font.family: "Inter"
                                font.pixelSize: 11.5
                                font.weight: Font.Medium
                                elide: Text.ElideRight
                            }

                            Rectangle {
                                width: 18; height: 18
                                radius: 5
                                anchors.verticalCenter: parent.verticalCenter
                                color: closeMa.containsMouse ? "#dc2626" : "transparent"

                                Image {
                                    anchors.centerIn: parent
                                    width: 11; height: 11
                                    sourceSize: Qt.size(22, 22)
                                    source: "image://icon/close/" + (closeMa.containsMouse ? "ffffff" : Theme.hex(Theme.sub))
                                }

                                MouseArea {
                                    id: closeMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: Wayfire.closeView(modelData.id)
                                }
                            }
                        }

                        Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.margins: 8
                            height: 48
                            radius: 7
                            color: Theme.isLight ? Qt.rgba(0.12, 0.16, 0.22, 0.07) : Qt.rgba(0.03, 0.045, 0.068, 0.65)
                            border.width: 1
                            border.color: Theme.border

                            Rectangle {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 1
                                height: 10
                                radius: 5
                                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, card.isAct ? 0.34 : 0.14)
                            }

                            Text {
                                anchors.centerIn: parent
                                anchors.verticalCenterOffset: 4
                                text: cardMa.containsMouse
                                    ? (card.isMin ? "Click to restore" : "Click to switch")
                                    : (card.isAct ? "Active" : (card.isMin ? "Minimized" : "Open"))
                                color: cardMa.containsMouse ? Theme.fg : Theme.sub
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
