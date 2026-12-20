import QtQuick
import QtQuick.Window

Window {
    id: win
    width: 760
    height: 98
    minimumWidth: 760
    maximumWidth: 760
    minimumHeight: 98
    maximumHeight: 98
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

    // Maps Studio Glass Opacity (0.60..0.96) -> macOS 27 Clarity (0.0 Clear .. 1.0 Tinted)
    readonly property real glassT: Math.max(0.0, Math.min(1.0, (Theme.opacity - 0.60) / 0.36))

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
            Layer.setInputRect(win, px, win.height - 74, pw, 74)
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

        // macOS 27 Liquid Glass Tooltip
        Rectangle {
            id: tooltip
            visible: !win.peekOpen && win.wantShow && (win.hoverTip.length > 0)
            z: 5
            height: 25
            width: Math.ceil(tipLbl.implicitWidth + 20)
            radius: 9
            x: Math.max(6, Math.min(win.width - width - 6, win.hoverLocalX - width / 2))
            y: pill.y - height - 10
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

        // macOS 27 Golden Gate Liquid Glass Dock Tray
        Rectangle {
            id: pill
            height: 58
            width: Math.min(win.width - 16, Math.max(360, Math.ceil(dockRow.implicitWidth + 16)))
            radius: 16
            anchors.horizontalCenter: parent.horizontalCenter
            y: win.wantShow ? (win.height - height - 6) : (win.height + 10)
            opacity: win.wantShow ? 1.0 : 0.0
            border.width: 1
            border.color: Theme.isLight
                ? Qt.rgba(1.0, 1.0, 1.0, 0.78)
                : Qt.rgba(1.0, 1.0, 1.0, 0.28 - win.glassT * 0.06)

            gradient: Gradient {
                GradientStop {
                    position: 0.0
                    color: Theme.isLight
                        ? Qt.rgba(0.99, 0.99, 1.00, 0.44 + win.glassT * 0.34)
                        : Qt.rgba(0.22, 0.25, 0.31, 0.38 + win.glassT * 0.34)
                }
                GradientStop {
                    position: 0.55
                    color: Theme.isLight
                        ? Qt.rgba(0.94, 0.96, 0.99, 0.36 + win.glassT * 0.36)
                        : Qt.rgba(0.12, 0.14, 0.19, 0.44 + win.glassT * 0.34)
                }
                GradientStop {
                    position: 1.0
                    color: Theme.isLight
                        ? Qt.rgba(0.91, 0.94, 0.98, 0.42 + win.glassT * 0.36)
                        : Qt.rgba(0.09, 0.11, 0.15, 0.52 + win.glassT * 0.32)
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

            // Optical top-to-bottom specular lensing sheen
            Rectangle {
                anchors.fill: parent
                anchors.margins: 1
                radius: Math.max(4, pill.radius - 1)
                gradient: Gradient {
                    GradientStop {
                        position: 0.0
                        color: Theme.isLight
                            ? Qt.rgba(1.0, 1.0, 1.0, 0.46)
                            : Qt.rgba(1.0, 1.0, 1.0, 0.18)
                    }
                    GradientStop {
                        position: 0.32
                        color: Qt.rgba(1.0, 1.0, 1.0, 0.0)
                    }
                    GradientStop {
                        position: 0.85
                        color: Qt.rgba(1.0, 1.0, 1.0, 0.0)
                    }
                    GradientStop {
                        position: 1.0
                        color: Theme.isLight
                            ? Qt.rgba(1.0, 1.0, 1.0, 0.22)
                            : Qt.rgba(1.0, 1.0, 1.0, 0.07)
                    }
                }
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
                        width: 47 + (showSep ? 13 : 0)
                        height: 58

                        Rectangle {
                            visible: slotWrap.showSep
                            x: 6
                            anchors.verticalCenter: parent.verticalCenter
                            width: 1
                            height: 34
                            color: Theme.isLight ? Qt.rgba(0.0, 0.0, 0.0, 0.16) : Qt.rgba(1.0, 1.0, 1.0, 0.24)
                        }

                        Item {
                            id: iconSlot
                            x: slotWrap.showSep ? 13 : 0
                            width: 47
                            height: 58

                            readonly property bool isHovered: slotMa.containsMouse
                            readonly property bool isPressed: slotMa.pressed

                            Image {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.verticalCenterOffset: -2
                                width: 38
                                height: 38
                                sourceSize: Qt.size(76, 76)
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

                            Rectangle {
                                visible: modelData.open
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 3
                                width: modelData.active ? 4.5 : 4
                                height: width
                                radius: width / 2
                                color: modelData.active
                                    ? (Theme.isLight ? "#0f172a" : "#ffffff")
                                    : (Theme.isLight ? Qt.rgba(0.10, 0.14, 0.20, 0.45) : Qt.rgba(1.0, 1.0, 1.0, 0.62))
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
                    width: 14
                    height: 58

                    Rectangle {
                        x: 2
                        anchors.verticalCenter: parent.verticalCenter
                        width: 1
                        height: 34
                        color: Theme.isLight ? Qt.rgba(0.0, 0.0, 0.0, 0.16) : Qt.rgba(1.0, 1.0, 1.0, 0.24)
                    }

                    Rectangle {
                        x: 8
                        anchors.verticalCenter: parent.verticalCenter
                        width: 2
                        height: 20
                        radius: 1
                        color: (win.hoverDesktopSliver || win.desktopLocked)
                            ? Theme.accent
                            : (Theme.isLight ? Qt.rgba(0.0, 0.0, 0.0, 0.18) : Qt.rgba(1.0, 1.0, 1.0, 0.20))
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
