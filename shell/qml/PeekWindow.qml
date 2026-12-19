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
    readonly property int cardW: 214
    readonly property int cardH: 146
    readonly property int cardGap: 10
    readonly property int pad: 10
    readonly property int bridgeH: 12

    readonly property int panelW: Math.max(cardW + pad * 2, pad * 2 + viewList.length * cardW + Math.max(0, viewList.length - 1) * cardGap)
    readonly property int panelH: cardH + pad * 2

    width: panelW
    height: panelH + bridgeH

    property int pendingAeroId: -1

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

    function closeNow(commitAero) {
        closeTimer.stop()
        aeroHoverTimer.stop()
        pendingAeroId = -1
        Wayfire.endAeroPeek(!!commitAero)
        visible = false
        currentItem = null
    }

    onDockHoveredChanged: {
        if (dockHovered) closeTimer.stop()
        else if (!peekHover.hovered) scheduleClose()
    }

    Timer {
        id: closeTimer
        interval: 340
        onTriggered: {
            if (!peekHover.hovered && !peek.dockHovered) {
                peek.closeNow(false)
            }
        }
    }

    // 250ms card hover dwell triggers true Windows 10 live Aero Peek
    Timer {
        id: aeroHoverTimer
        interval: 250
        onTriggered: {
            if (peek.visible && peekHover.hovered && peek.pendingAeroId >= 0) {
                Wayfire.beginAeroPeek(peek.pendingAeroId)
            }
        }
    }

    Item {
        anchors.fill: parent

        HoverHandler {
            id: peekHover
            onHoveredChanged: {
                if (hovered) {
                    closeTimer.stop()
                } else {
                    aeroHoverTimer.stop()
                    peek.pendingAeroId = -1
                    Wayfire.endAeroPeek(false)
                    if (!peek.dockHovered) closeTimer.restart()
                }
            }
        }

        Rectangle {
            id: panel
            width: peek.panelW
            height: peek.panelH
            radius: 15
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
                        radius: 11

                        readonly property bool isAct: modelData.activated && !modelData.minimized
                        readonly property bool isMin: modelData.minimized
                        readonly property int thumbRev: {
                            const _v = Thumbs.version
                            return Thumbs.revisionFor(modelData.id)
                        }

                        color: cardMa.containsMouse ? Theme.cardHover : Theme.cardBg
                        border.width: 1
                        border.color: (cardMa.containsMouse || isAct) ? Theme.accent : Theme.border
                        Behavior on color { ColorAnimation { duration: 100 } }

                        MouseArea {
                            id: cardMa
                            anchors.fill: parent
                            hoverEnabled: true
                            acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                            onEntered: {
                                peek.pendingAeroId = modelData.id
                                aeroHoverTimer.restart()
                            }
                            onExited: {
                                if (peek.pendingAeroId === modelData.id) {
                                    aeroHoverTimer.stop()
                                    peek.pendingAeroId = -1
                                }
                            }
                            onClicked: (mouse) => {
                                if (mouse.button === Qt.MiddleButton) {
                                    Wayfire.endAeroPeek(false)
                                    Wayfire.closeView(modelData.id)
                                } else {
                                    peek.closeNow(true)
                                    if (modelData.minimized) Wayfire.setMinimized(modelData.id, false)
                                    Wayfire.focusView(modelData.id)
                                }
                            }
                        }

                        // Header: App Icon + Clean Title + Close button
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
                                font.pixelSize: 12
                                font.weight: Font.Medium
                                elide: Text.ElideRight
                            }

                            Rectangle {
                                width: 18; height: 18
                                radius: 9
                                anchors.verticalCenter: parent.verticalCenter
                                color: closeMa.containsMouse ? "#ff5f57" : "transparent"

                                Image {
                                    anchors.centerIn: parent
                                    width: 10; height: 10
                                    sourceSize: Qt.size(20, 20)
                                    source: "image://icon/close/" + (closeMa.containsMouse ? "4d0000" : Theme.hex(Theme.sub))
                                }

                                MouseArea {
                                    id: closeMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: {
                                        Wayfire.endAeroPeek(false)
                                        Wayfire.closeView(modelData.id)
                                    }
                                }
                            }
                        }

                        // Real Live Mini Window Thumbnail (RAM-cached /dev/shm)
                        Rectangle {
                            id: thumbFrame
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.margins: 8
                            height: 104
                            radius: 7
                            clip: true
                            color: Theme.isLight ? Qt.rgba(0.12, 0.16, 0.22, 0.08) : Qt.rgba(0.04, 0.06, 0.09, 0.80)
                            border.width: 1
                            border.color: Theme.border

                            Image {
                                id: thumbImg
                                anchors.fill: parent
                                fillMode: Image.PreserveAspectCrop
                                smooth: true
                                cache: false
                                visible: card.thumbRev > 0
                                source: card.thumbRev > 0 ? ("image://thumb/" + modelData.id + "/" + card.thumbRev) : ""
                            }

                            // Clean fallback when window hasn't been focused yet
                            Column {
                                visible: card.thumbRev === 0
                                anchors.centerIn: parent
                                spacing: 6

                                Image {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: 28; height: 28
                                    sourceSize: Qt.size(56, 56)
                                    opacity: 0.85
                                    source: peek.currentItem ? ("image://appicon/" + Apps.encodeIcon(peek.currentItem.icon)) : ""
                                }

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: card.isMin ? "Minimized" : "Live Preview"
                                    color: Theme.sub
                                    font.family: "Inter"
                                    font.pixelSize: 11
                                }
                            }

                            // Subtle status pill over thumbnail bottom-right
                            Rectangle {
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                anchors.margins: 5
                                height: 18
                                width: stTxt.implicitWidth + 10
                                radius: 5
                                color: Qt.rgba(0.06, 0.09, 0.13, 0.78)

                                Text {
                                    id: stTxt
                                    anchors.centerIn: parent
                                    text: cardMa.containsMouse ? "Peeking" : (card.isAct ? "Active" : (card.isMin ? "Minimized" : "Open"))
                                    color: cardMa.containsMouse ? Theme.accent : "#e2e8f0"
                                    font.family: "Inter"
                                    font.pixelSize: 10
                                    font.weight: Font.Medium
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
