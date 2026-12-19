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
        const pw = Math.max(380, Math.min(win.width, Math.ceil(pill.width) + 16))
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

        Rectangle {
            id: tooltip
            visible: !win.peekOpen && win.wantShow && (win.hoverTip.length > 0)
            z: 5
            height: 26
            width: Math.ceil(tipLbl.implicitWidth + 18)
            radius: 8
            x: Math.max(6, Math.min(win.width - width - 6, win.hoverLocalX - width / 2))
            y: pill.y - height - 7
            color: Theme.glassBg
            border.width: 1
            border.color: Theme.border
            opacity: visible ? 1.0 : 0.0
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

        Rectangle {
            id: pill
            height: 56
            width: Math.min(win.width - 16, Math.max(380, Math.ceil(dockRow.implicitWidth + 24)))
            radius: Theme.radius
            anchors.horizontalCenter: parent.horizontalCenter
            y: win.wantShow ? (win.height - height - 10) : (win.height + 8)
            opacity: win.wantShow ? 1.0 : 0.0
            color: Theme.glassBg
            border.width: 1
            border.color: Theme.border

            onWidthChanged: {
                if (win.visible) win.syncInputRegion()
            }

            Behavior on y { SpringAnimation { spring: Theme.springSheet; damping: Theme.dampSheet } }
            Behavior on opacity { NumberAnimation { duration: win.wantShow ? Theme.durEnter : Theme.durExit; easing.type: win.wantShow ? Easing.OutQuint : Easing.InCubic } }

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
                        width: 50 + (showSep ? 14 : 0)
                        height: 56

                        Rectangle {
                            visible: slotWrap.showSep
                            x: 6
                            anchors.verticalCenter: parent.verticalCenter
                            width: 1
                            height: 28
                            color: Theme.border
                        }

                        Item {
                            id: iconSlot
                            x: slotWrap.showSep ? 14 : 0
                            width: 50
                            height: 56

                            readonly property bool isHovered: slotMa.containsMouse
                            readonly property bool isPressed: slotMa.pressed

                            Rectangle {
                                anchors.centerIn: parent
                                width: 42
                                height: 44
                                radius: 11
                                color: modelData.active
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, iconSlot.isHovered ? 0.24 : 0.16)
                                    : (iconSlot.isHovered ? Theme.cardBg : "transparent")
                                Behavior on color { ColorAnimation { duration: Theme.durMicro } }
                            }

                            Image {
                                anchors.centerIn: parent
                                width: 34
                                height: 34
                                sourceSize: Qt.size(68, 68)
                                smooth: true
                                mipmap: true
                                opacity: modelData.minimized ? 0.68 : 1.0
                                source: "image://appicon/" + Apps.encodeIcon(modelData.icon)

                                scale: iconSlot.isPressed ? 0.88 : (iconSlot.isHovered ? 1.14 : 1.0)
                                transform: Translate {
                                    y: iconSlot.isPressed ? 2.0 : (iconSlot.isHovered ? -4.5 : -1.0)
                                    Behavior on y { SpringAnimation { spring: Theme.springSnappy; damping: Theme.dampSnappy } }
                                }
                                Behavior on scale { SpringAnimation { spring: Theme.springSnappy; damping: Theme.dampSnappy } }
                            }

                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 4
                                height: 3
                                radius: 1.5
                                width: modelData.active ? 18 : (modelData.open ? 7 : 0)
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

                Item {
                    id: deskSliver
                    width: 18
                    height: 56

                    Rectangle {
                        x: 2
                        anchors.verticalCenter: parent.verticalCenter
                        width: 1
                        height: 26
                        color: Theme.border
                    }

                    Rectangle {
                        x: 8
                        anchors.verticalCenter: parent.verticalCenter
                        width: 5
                        height: 28
                        radius: 2.5
                        color: (win.hoverDesktopSliver || win.desktopLocked) ? Theme.accent : Theme.border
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
