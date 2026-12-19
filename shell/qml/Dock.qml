import QtQuick
import QtQuick.Window

Window {
    id: win
    width: 860
    height: 112
    minimumWidth: 860
    maximumWidth: 860
    minimumHeight: 112
    maximumHeight: 112
    color: "transparent"
    flags: Qt.FramelessWindowHint
    visible: false

    property bool peekOpen: false
    property bool pointerInPeek: false
    property bool contextMenuOpen: false
    property string activePeekKey: ""

    signal openPeekRequested(var itemData, real screenCenterX)
    signal closePeekRequested()
    signal openContextMenuRequested(var itemData, real screenCenterX)

    property bool manualForceShow: false
    property bool peekingBar: false
    property string hoverKey: ""
    property string hoverTip: ""
    property real hoverLocalX: width / 2
    property bool hoverDesktopSliver: false
    property bool desktopLocked: false

    readonly property bool wantShow: (!Wayfire.dockBlocked)
        || manualForceShow
        || dockHover.hovered
        || pointerInPeek
        || peekOpen
        || contextMenuOpen
        || peekingBar

    function syncInputRegion() {
        if (!win.visible) return
        const pw = Math.max(400, Math.min(win.width, Math.ceil(pill.width) + 28))
        const px = Math.max(0, Math.round((win.width - pw) / 2))
        if (!wantShow) {
            Layer.setInputRect(win, px, win.height - 4, pw, 4)
        } else {
            Layer.setInputRect(win, px, win.height - 76, pw, 76)
        }
    }

    function iconCenterScreenX(itemObj) {
        const localPt = itemObj.mapToItem(null, itemObj.width / 2, 0)
        return (Screen.width - win.width) / 2 + localPt.x
    }

    Component.onCompleted: {
        Layer.configure(win, "top", false, true, false, false, 0, 0, 0, 0, 0, "none", "refraction-dock")
        win.visible = true
        initMaskTimer.start()
    }

    Timer {
        id: initMaskTimer
        interval: 80
        onTriggered: win.syncInputRegion()
    }

    onWantShowChanged: {
        if (wantShow) {
            hideMaskTimer.stop()
            syncInputRegion()
        } else {
            hideMaskTimer.restart()
        }
    }

    Timer {
        id: hideMaskTimer
        interval: 200
        onTriggered: win.syncInputRegion()
    }

    Timer {
        id: barPeekTimer
        interval: 3200
        onTriggered: win.peekingBar = false
    }

    Timer {
        id: dwellPeekTimer
        interval: 220
        property var pendingItem: null
        property real pendingScreenX: 0
        onTriggered: {
            if (pendingItem && !pendingItem.isStart && pendingItem.views && pendingItem.views.length > 0 && dockHover.hovered) {
                win.openPeekRequested(pendingItem, pendingScreenX)
            }
        }
    }

    Timer {
        id: desktopPeekTimer
        interval: 300
        onTriggered: {
            if (win.hoverDesktopSliver && !win.desktopLocked) {
                Wayfire.startDesktopPeek()
            }
        }
    }

    Connections {
        target: ShellIpc
        function onCommandReceived(cmd) {
            if (cmd === "toggle-dock") {
                win.manualForceShow = !win.manualForceShow
            }
        }
    }

    Item {
        anchors.fill: parent

        HoverHandler {
            id: dockHover
            onHoveredChanged: {
                if (hovered) {
                    win.peekingBar = true
                    barPeekTimer.restart()
                } else {
                    dwellPeekTimer.stop()
                    desktopPeekTimer.stop()
                    win.hoverKey = ""
                    win.hoverTip = ""
                    if (win.hoverDesktopSliver) {
                        win.hoverDesktopSliver = false
                        Wayfire.endDesktopPeek()
                    }
                    if (Wayfire.dockBlocked) barPeekTimer.restart()
                }
            }
        }

        // Gliding Frosted macOS Tooltip Pill
        GlassSurface {
            id: tooltip
            visible: !win.peekOpen && win.wantShow && (win.hoverTip.length > 0)
            z: 8
            height: 28
            width: Math.ceil(tipLbl.implicitWidth + 20)
            radius: 9
            x: Math.max(8, Math.min(win.width - width - 8, win.hoverLocalX - width / 2))
            y: pill.y - height - 10
            opacity: visible ? 1.0 : 0.0

            Behavior on x { SpringAnimation { spring: Theme.springSnappy; damping: Theme.dampSnappy } }
            Behavior on opacity { NumberAnimation { duration: Theme.durMicro } }

            Text {
                id: tipLbl
                anchors.centerIn: parent
                text: win.hoverTip
                color: Theme.fg
                font.family: "Inter"
                font.pixelSize: 12
                font.weight: Font.Medium
            }
        }

        // Soft ambient drop shadow beneath the floating glass dock shelf
        Rectangle {
            width: pill.width - 8
            height: pill.height - 6
            radius: pill.radius
            anchors.horizontalCenter: pill.horizontalCenter
            y: pill.y + 8
            opacity: win.wantShow ? (Theme.isLight ? 0.14 : 0.42) : 0.0
            color: "#000000"
            Behavior on opacity { NumberAnimation { duration: Theme.durEnter } }
        }

        // macOS Floating Liquid-Glass Shelf
        GlassSurface {
            id: pill
            height: 58
            width: Math.min(win.width - 20, Math.max(400, Math.ceil(dockRow.implicitWidth + 26)))
            radius: Math.max(16, Theme.radius + 2)
            anchors.horizontalCenter: parent.horizontalCenter
            y: win.wantShow ? (win.height - height - 10) : (win.height + 12)
            opacity: win.wantShow ? 1.0 : 0.0

            onWidthChanged: {
                if (win.visible) win.syncInputRegion()
            }

            Behavior on y { SpringAnimation { spring: Theme.springSheet; damping: Theme.dampSheet } }
            Behavior on opacity { NumberAnimation { duration: win.wantShow ? Theme.durEnter : Theme.durExit; easing.type: win.wantShow ? Easing.OutQuint : Easing.InCubic } }

            // Continuous passive pointer tracker for macOS cosine wave magnification
            HoverHandler {
                id: rowHover
            }

            Row {
                id: dockRow
                anchors.centerIn: parent
                spacing: 2

                Repeater {
                    model: Apps.dockItems

                    Item {
                        id: slotWrap
                        required property var modelData
                        required property int index

                        readonly property bool showSep: !modelData.pinned && index > 0 && Apps.dockItems[index - 1].pinned

                        // Compute smooth cosine magnification across 2 neighbors on each side
                        readonly property real slotCenterX: x + (showSep ? 12 : 0) + iconSlot.width / 2
                        readonly property real pointerInRow: rowHover.hovered ? (rowHover.point.position.x - dockRow.x) : -9999
                        readonly property real distPx: Math.abs(pointerInRow - slotCenterX)
                        readonly property real waveFactor: (rowHover.hovered && distPx < 118)
                            ? (0.5 + 0.5 * Math.cos(Math.PI * distPx / 118.0))
                            : 0.0
                        readonly property real waveScale: 1.0 + 0.21 * waveFactor

                        width: Math.round(48 + (waveScale - 1.0) * 36) + (showSep ? 12 : 0)
                        height: 58

                        // Clean hairline divider between pinned & unpinned running apps
                        Rectangle {
                            visible: slotWrap.showSep
                            x: 5
                            anchors.verticalCenter: parent.verticalCenter
                            width: 1
                            height: 26
                            color: Theme.border
                        }

                        Item {
                            id: iconSlot
                            x: slotWrap.showSep ? 12 : 0
                            width: parent.width - (slotWrap.showSep ? 12 : 0)
                            height: 58

                            readonly property bool isHovered: slotMa.containsMouse
                            readonly property bool isPressed: slotMa.pressed
                            property real bounceY: 0

                            // Authentic 2-hop damped macOS app launch bounce
                            SequentialAnimation {
                                id: launchBounce
                                NumberAnimation { target: iconSlot; property: "bounceY"; to: -12; duration: 115; easing.type: Easing.OutQuad }
                                NumberAnimation { target: iconSlot; property: "bounceY"; to: 0; duration: 125; easing.type: Easing.InQuad }
                                NumberAnimation { target: iconSlot; property: "bounceY"; to: -5; duration: 85; easing.type: Easing.OutQuad }
                                NumberAnimation { target: iconSlot; property: "bounceY"; to: 0; duration: 95; easing.type: Easing.InQuad }
                            }

                            // Subtle active glass plate
                            Rectangle {
                                anchors.centerIn: parent
                                width: 42
                                height: 44
                                radius: 12
                                color: modelData.active
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, iconSlot.isHovered ? 0.22 : 0.14)
                                    : (iconSlot.isHovered ? Theme.cardBg : "transparent")
                                Behavior on color { ColorAnimation { duration: Theme.durMicro } }
                            }

                            // Crisp App Icon driven by continuous cosine wave + press dip + launch bounce
                            Image {
                                anchors.centerIn: parent
                                width: 36
                                height: 36
                                sourceSize: Qt.size(72, 72)
                                smooth: true
                                mipmap: true
                                opacity: modelData.minimized ? 0.65 : 1.0
                                source: "image://appicon/" + Apps.encodeIcon(modelData.icon)

                                scale: iconSlot.isPressed ? 0.88 : slotWrap.waveScale
                                transform: Translate {
                                    y: (iconSlot.isPressed ? 2.0 : (-(slotWrap.waveScale - 1.0) * 26.0 - 1.0)) + iconSlot.bounceY
                                    Behavior on y { SpringAnimation { spring: Theme.springSnappy; damping: Theme.dampSnappy } }
                                }
                                Behavior on scale { SpringAnimation { spring: Theme.springSnappy; damping: Theme.dampSnappy } }
                            }

                            // Hybrid macOS glowing 4px dot -> Windows 11 14px active pill
                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 4
                                height: 3.5
                                radius: 2
                                width: modelData.active ? 14 : (modelData.open ? 4 : 0)
                                color: modelData.active ? Theme.accent : Theme.sub
                                Behavior on width { SpringAnimation { spring: Theme.springSnappy; damping: Theme.dampSnappy } }
                            }

                            MouseArea {
                                id: slotMa
                                anchors.fill: parent
                                hoverEnabled: true
                                acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton

                                onEntered: {
                                    win.hoverKey = modelData.key
                                    win.hoverTip = modelData.tip
                                    win.hoverLocalX = iconSlot.mapToItem(null, iconSlot.width / 2, 0).x

                                    const sx = win.iconCenterScreenX(iconSlot)
                                    if (!modelData.isStart && modelData.views && modelData.views.length > 0) {
                                        if (win.peekOpen) {
                                            dwellPeekTimer.stop()
                                            win.openPeekRequested(modelData, sx)
                                        } else {
                                            dwellPeekTimer.pendingItem = modelData
                                            dwellPeekTimer.pendingScreenX = sx
                                            dwellPeekTimer.restart()
                                        }
                                    } else {
                                        dwellPeekTimer.stop()
                                        if (win.peekOpen) win.closePeekRequested()
                                    }
                                }

                                onExited: {
                                    if (win.hoverKey === modelData.key) {
                                        win.hoverKey = ""
                                        win.hoverTip = ""
                                    }
                                    if (dwellPeekTimer.pendingItem && dwellPeekTimer.pendingItem.key === modelData.key) {
                                        dwellPeekTimer.stop()
                                    }
                                }

                                onClicked: (mouse) => {
                                    dwellPeekTimer.stop()
                                    win.closePeekRequested()
                                    if (mouse.button === Qt.LeftButton) {
                                        if (!modelData.open && !modelData.isStart) launchBounce.restart()
                                        Apps.activateItem(modelData.key)
                                    } else if (mouse.button === Qt.MiddleButton) {
                                        if (!modelData.isStart) launchBounce.restart()
                                        Apps.launchNewWindow(modelData.key)
                                    } else if (mouse.button === Qt.RightButton && !modelData.isStart) {
                                        win.openContextMenuRequested(modelData, win.iconCenterScreenX(iconSlot))
                                    }
                                }
                            }
                        }
                    }
                }

                // Sleek Hairline Divider + Minimal Show Desktop Pill
                Item {
                    id: deskSliver
                    width: 34
                    height: 58

                    Rectangle {
                        x: 4
                        anchors.verticalCenter: parent.verticalCenter
                        width: 1
                        height: 26
                        color: Theme.border
                    }

                    Rectangle {
                        x: 11
                        anchors.verticalCenter: parent.verticalCenter
                        width: 22
                        height: 30
                        radius: 8
                        color: (win.hoverDesktopSliver || win.desktopLocked) ? Theme.cardHover : "transparent"
                        border.width: win.desktopLocked ? 1 : 0
                        border.color: Theme.accent
                        scale: deskMa.pressed ? 0.90 : 1.0
                        Behavior on scale { SpringAnimation { spring: Theme.springSnappy; damping: Theme.dampSnappy } }
                        Behavior on color { ColorAnimation { duration: Theme.durMicro } }

                        Image {
                            anchors.centerIn: parent
                            width: 14; height: 14
                            sourceSize: Qt.size(28, 28)
                            source: "image://icon/desktop/" + Theme.hex((win.hoverDesktopSliver || win.desktopLocked) ? Theme.accent : Theme.sub)
                        }
                    }

                    MouseArea {
                        id: deskMa
                        anchors.fill: parent
                        hoverEnabled: true
                        onEntered: {
                            win.hoverDesktopSliver = true
                            win.hoverTip = "Show Desktop"
                            win.hoverLocalX = deskSliver.mapToItem(null, deskSliver.width / 2, 0).x
                            win.closePeekRequested()
                            desktopPeekTimer.restart()
                        }
                        onExited: {
                            win.hoverDesktopSliver = false
                            win.hoverTip = ""
                            desktopPeekTimer.stop()
                            Wayfire.endDesktopPeek()
                        }
                        onClicked: {
                            desktopPeekTimer.stop()
                            win.desktopLocked = !win.desktopLocked
                            Wayfire.toggleShowDesktop()
                        }
                    }
                }
            }
        }
    }
}
