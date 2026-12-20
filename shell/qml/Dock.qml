import QtQuick
import QtQuick.Window

Window {
    id: win
    width: 760
    height: 96
    minimumWidth: 760
    maximumWidth: 760
    minimumHeight: 96
    maximumHeight: 96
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
        const pw = Math.max(360, Math.min(win.width, Math.ceil(pill.width) + 16))
        const px = Math.max(0, Math.round((win.width - pw) / 2))
        if (!wantShow) {
            Layer.setInputRect(win, px, win.height - 4, pw, 4)
        } else {
            Layer.setInputRect(win, px, win.height - 70, pw, 70)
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

        // macOS-style floating frosted tooltip pill
        Rectangle {
            id: tooltip
            visible: !win.peekOpen && win.wantShow && (win.hoverTip.length > 0)
            z: 5
            height: 25
            width: Math.ceil(tipLbl.implicitWidth + 20)
            radius: 9
            x: Math.max(6, Math.min(win.width - width - 6, win.hoverLocalX - width / 2))
            y: pill.y - height - 10
            color: Theme.isLight ? Qt.rgba(0.97, 0.97, 0.98, 0.88) : Qt.rgba(0.11, 0.12, 0.15, 0.86)
            border.width: 1
            border.color: Theme.isLight ? Qt.rgba(0.0, 0.0, 0.0, 0.14) : Qt.rgba(1.0, 1.0, 1.0, 0.18)
            opacity: visible ? 1.0 : 0.0
            Behavior on opacity { NumberAnimation { duration: Theme.durMicro } }

            Text {
                id: tipLbl
                anchors.centerIn: parent
                text: win.hoverTip
                color: Theme.isLight ? "#111827" : "#f3f4f6"
                font.family: "Inter"
                font.pixelSize: 12
                font.weight: Font.Medium
            }
        }

        // Soft ambient elevation shadow behind the macOS glass shelf
        Rectangle {
            width: pill.width
            height: pill.height
            radius: pill.radius + 1
            anchors.horizontalCenter: pill.horizontalCenter
            y: pill.y + 3
            opacity: pill.opacity
            color: Theme.isLight ? Qt.rgba(0.0, 0.0, 0.0, 0.14) : Qt.rgba(0.0, 0.0, 0.0, 0.36)
        }

        // macOS Translucent Glass Dock Tray
        Rectangle {
            id: pill
            height: 54
            width: Math.min(win.width - 16, Math.max(360, Math.ceil(dockRow.implicitWidth + 18)))
            radius: 17
            anchors.horizontalCenter: parent.horizontalCenter
            y: win.wantShow ? (win.height - height - 6) : (win.height + 10)
            opacity: win.wantShow ? 1.0 : 0.0
            border.width: 1
            border.color: Theme.isLight ? Qt.rgba(0.0, 0.0, 0.0, 0.14) : Qt.rgba(0.0, 0.0, 0.0, 0.44)

            gradient: Gradient {
                GradientStop {
                    position: 0.0
                    color: Theme.isLight
                        ? Qt.rgba(0.99, 0.99, 1.00, 0.66)
                        : Qt.rgba(0.16, 0.18, 0.22, 0.56)
                }
                GradientStop {
                    position: 1.0
                    color: Theme.isLight
                        ? Qt.rgba(0.93, 0.94, 0.96, 0.54)
                        : Qt.rgba(0.08, 0.09, 0.12, 0.70)
                }
            }

            onWidthChanged: {
                if (win.visible) win.syncInputRegion()
            }

            Behavior on y { SpringAnimation { spring: Theme.springSheet; damping: Theme.dampSheet } }
            Behavior on opacity {
                NumberAnimation {
                    duration: win.wantShow ? Theme.durEnter : Theme.durExit
                    easing.type: win.wantShow ? Easing.OutQuint : Easing.InCubic
                }
            }

            // Inner 1px specular glass rim (macOS cut-glass edge)
            Rectangle {
                anchors.fill: parent
                anchors.margins: 1
                radius: Math.max(4, pill.radius - 1)
                color: "transparent"
                border.width: 1
                border.color: Theme.isLight ? Qt.rgba(1.0, 1.0, 1.0, 0.64) : Qt.rgba(1.0, 1.0, 1.0, 0.17)
            }

            // Delicate top-edge light catch
            Rectangle {
                anchors.top: parent.top
                anchors.topMargin: 1
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.max(0, parent.width - pill.radius * 2)
                height: 1
                color: Theme.isLight ? Qt.rgba(1.0, 1.0, 1.0, 0.82) : Qt.rgba(1.0, 1.0, 1.0, 0.26)
            }

            Row {
                id: dockRow
                anchors.centerIn: parent
                spacing: 0

                Repeater {
                    model: Apps.dockItems

                    Item {
                        id: slotWrap
                        required property var modelData
                        required property int index

                        readonly property bool showSep: !modelData.pinned && index > 0 && Apps.dockItems[index - 1].pinned
                        width: 46 + (showSep ? 13 : 0)
                        height: 54

                        // Crisp macOS vertical hairline divider before dynamic open apps
                        Rectangle {
                            visible: slotWrap.showSep
                            x: 6
                            anchors.verticalCenter: parent.verticalCenter
                            width: 1
                            height: 30
                            color: Theme.isLight ? Qt.rgba(0.0, 0.0, 0.0, 0.18) : Qt.rgba(1.0, 1.0, 1.0, 0.22)
                        }

                        Item {
                            id: iconSlot
                            x: slotWrap.showSep ? 13 : 0
                            width: 46
                            height: 54

                            readonly property bool isHovered: slotMa.containsMouse
                            readonly property bool isPressed: slotMa.pressed

                            // Subtle grounding shadow beneath each icon
                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 8
                                width: iconSlot.isHovered ? 22 : 28
                                height: 4
                                radius: 2
                                color: Qt.rgba(0.0, 0.0, 0.0, iconSlot.isHovered ? 0.18 : 0.26)
                                Behavior on width { NumberAnimation { duration: Theme.durMicro } }
                                Behavior on color { ColorAnimation { duration: Theme.durMicro } }
                            }

                            Image {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.verticalCenterOffset: -2
                                width: 36
                                height: 36
                                sourceSize: Qt.size(72, 72)
                                smooth: true
                                mipmap: true
                                opacity: modelData.minimized ? 0.65 : 1.0
                                source: "image://appicon/" + Apps.encodeIcon(modelData.icon)

                                scale: iconSlot.isPressed ? 0.88 : (iconSlot.isHovered ? 1.18 : 1.0)
                                transform: Translate {
                                    y: iconSlot.isPressed ? 2.0 : (iconSlot.isHovered ? -6.5 : 0.0)
                                    Behavior on y { SpringAnimation { spring: Theme.springSnappy; damping: Theme.dampSnappy } }
                                }
                                Behavior on scale { SpringAnimation { spring: Theme.springSnappy; damping: Theme.dampSnappy } }
                            }

                            // Authentic 4px circular macOS running indicator dot
                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 3
                                width: modelData.open ? (modelData.active ? 4.5 : 4) : 0
                                height: width
                                radius: width / 2
                                opacity: modelData.open ? 1.0 : 0.0
                                color: modelData.active
                                    ? (Theme.isLight ? "#111827" : "#ffffff")
                                    : (Theme.isLight ? Qt.rgba(0.12, 0.15, 0.20, 0.48) : Qt.rgba(1.0, 1.0, 1.0, 0.58))
                                Behavior on width { NumberAnimation { duration: Theme.durMicro } }
                                Behavior on opacity { NumberAnimation { duration: Theme.durMicro } }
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
                                        Apps.activateItem(modelData.key)
                                    } else if (mouse.button === Qt.MiddleButton) {
                                        Apps.launchNewWindow(modelData.key)
                                    } else if (mouse.button === Qt.RightButton && !modelData.isStart) {
                                        win.openContextMenuRequested(modelData, win.iconCenterScreenX(iconSlot))
                                    }
                                }
                            }
                        }
                    }
                }

                // Slim macOS hairline + quiet Desktop Peek sliver (same hover/click behavior)
                Item {
                    id: deskSliver
                    width: 14
                    height: 54

                    Rectangle {
                        x: 2
                        anchors.verticalCenter: parent.verticalCenter
                        width: 1
                        height: 30
                        color: Theme.isLight ? Qt.rgba(0.0, 0.0, 0.0, 0.18) : Qt.rgba(1.0, 1.0, 1.0, 0.22)
                    }

                    Rectangle {
                        x: 8
                        anchors.verticalCenter: parent.verticalCenter
                        width: 2.5
                        height: 20
                        radius: 1.25
                        color: (win.hoverDesktopSliver || win.desktopLocked)
                            ? Theme.accent
                            : (Theme.isLight ? Qt.rgba(0.0, 0.0, 0.0, 0.22) : Qt.rgba(1.0, 1.0, 1.0, 0.24))
                        Behavior on color { ColorAnimation { duration: Theme.durMicro } }
                    }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        onEntered: {
                            win.hoverDesktopSliver = true
                            win.hoverTip = "Show Desktop (Hover to Peek)"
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
