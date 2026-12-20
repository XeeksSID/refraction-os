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
        const pw = Math.max(320, Math.min(win.width, Math.ceil(pill.width) + 16))
        const px = Math.max(0, Math.round((win.width - pw) / 2))
        if (!wantShow) {
            Layer.setInputRect(win, px, win.height - 4, pw, 4)
        } else {
            Layer.setInputRect(win, px, win.height - 66, pw, 66)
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
        interval: 240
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

        // macOS 27 Animated Gliding Tooltip Pill
        Rectangle {
            id: tooltip
            readonly property bool tipActive: !win.peekOpen && win.wantShow && (win.hoverTip.length > 0)
            visible: opacity > 0.01
            z: 5
            height: 24
            width: Math.ceil(tipLbl.implicitWidth + 18)
            radius: 8
            x: Math.max(6, Math.min(win.width - width - 6, win.hoverLocalX - width / 2))
            y: tipActive ? (pill.y - height - 11) : (pill.y - height - 5)
            color: Theme.glassBg
            border.width: 1
            border.color: Theme.border
            opacity: tipActive ? 1.0 : 0.0
            scale: tipActive ? 1.0 : 0.94

            Behavior on x { NumberAnimation { duration: 130; easing.type: Easing.OutQuint } }
            Behavior on y {
                NumberAnimation {
                    duration: 160
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
                }
            }
            Behavior on opacity { NumberAnimation { duration: tipActive ? 140 : 100; easing.type: Easing.OutCubic } }
            Behavior on scale { NumberAnimation { duration: 150; easing.type: Easing.OutQuint } }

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

        // macOS 27 Sleek 48px Liquid Glass Dock Tray
        Rectangle {
            id: pill
            height: 48
            width: Math.min(win.width - 16, Math.max(320, Math.ceil(dockRow.implicitWidth + 14)))
            radius: 15
            anchors.horizontalCenter: parent.horizontalCenter
            y: win.wantShow ? (win.height - height - 5) : (win.height + 10)
            opacity: win.wantShow ? 1.0 : 0.0
            border.width: 1
            border.color: Theme.isLight
                ? Qt.rgba(1.0, 1.0, 1.0, 0.80)
                : Qt.rgba(1.0, 1.0, 1.0, 0.28 + win.glassT * 0.06)

            gradient: Gradient {
                GradientStop {
                    position: 0.0
                    color: Theme.isLight
                        ? Qt.rgba(0.99, 0.99, 1.00, 0.54 + win.glassT * 0.30)
                        : Qt.rgba(0.20, 0.23, 0.29, 0.48 + win.glassT * 0.32)
                }
                GradientStop {
                    position: 0.55
                    color: Theme.isLight
                        ? Qt.rgba(0.94, 0.96, 0.99, 0.48 + win.glassT * 0.32)
                        : Qt.rgba(0.11, 0.13, 0.18, 0.54 + win.glassT * 0.30)
                }
                GradientStop {
                    position: 1.0
                    color: Theme.isLight
                        ? Qt.rgba(0.91, 0.94, 0.98, 0.54 + win.glassT * 0.32)
                        : Qt.rgba(0.08, 0.10, 0.14, 0.62 + win.glassT * 0.28)
                }
            }

            onWidthChanged: {
                if (win.visible) win.syncInputRegion()
            }

            Behavior on width {
                NumberAnimation {
                    duration: 240
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
                }
            }
            Behavior on y {
                NumberAnimation {
                    duration: win.wantShow ? 260 : 190
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
                }
            }
            Behavior on opacity {
                NumberAnimation {
                    duration: win.wantShow ? 210 : 150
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
                        color: Theme.isLight ? Qt.rgba(1.0, 1.0, 1.0, 0.48) : Qt.rgba(1.0, 1.0, 1.0, 0.20)
                    }
                    GradientStop { position: 0.30; color: Qt.rgba(1.0, 1.0, 1.0, 0.0) }
                    GradientStop { position: 0.85; color: Qt.rgba(1.0, 1.0, 1.0, 0.0) }
                    GradientStop {
                        position: 1.0
                        color: Theme.isLight ? Qt.rgba(1.0, 1.0, 1.0, 0.22) : Qt.rgba(1.0, 1.0, 1.0, 0.08)
                    }
                }
            }

            Item {
                id: rowWrap
                anchors.centerIn: parent
                width: dockRow.implicitWidth
                height: pill.height

                HoverHandler { id: rowHover }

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
                            readonly property real iconCenterX: x + (showSep ? 11 : 0) + 21
                            readonly property real ptrDist: rowHover.hovered ? Math.abs(rowHover.point.position.x - iconCenterX) : 999
                            readonly property real wave: ptrDist < 82 ? (0.5 * (1.0 + Math.cos(Math.PI * ptrDist / 82.0))) : 0.0

                            width: 42 + (showSep ? 11 : 0)
                            height: 48
                            z: iconSlot.isHovered ? 3 : (wave > 0.1 ? 2 : 1)

                            Rectangle {
                                visible: slotWrap.showSep
                                x: 5
                                anchors.verticalCenter: parent.verticalCenter
                                width: 1
                                height: 26
                                color: Theme.isLight ? Qt.rgba(0.0, 0.0, 0.0, 0.16) : Qt.rgba(1.0, 1.0, 1.0, 0.24)
                            }

                            Item {
                                id: iconSlot
                                x: slotWrap.showSep ? 11 : 0
                                width: 42
                                height: 48

                                readonly property bool isHovered: slotMa.containsMouse
                                readonly property bool isPressed: slotMa.pressed
                                property real bounceY: 0

                                // Authentic macOS Dock ballistic two-hop launch bounce
                                SequentialAnimation {
                                    id: launchBounce
                                    NumberAnimation { target: iconSlot; property: "bounceY"; to: -12; duration: 150; easing.type: Easing.OutQuad }
                                    NumberAnimation { target: iconSlot; property: "bounceY"; to: 0;   duration: 165; easing.type: Easing.InQuad }
                                    NumberAnimation { target: iconSlot; property: "bounceY"; to: -5;  duration: 115; easing.type: Easing.OutQuad }
                                    NumberAnimation { target: iconSlot; property: "bounceY"; to: 0;   duration: 130; easing.type: Easing.InQuad }
                                }

                                Image {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.verticalCenterOffset: -2
                                    width: 34
                                    height: 34
                                    sourceSize: Qt.size(68, 68)
                                    smooth: true
                                    mipmap: true
                                    opacity: modelData.minimized ? 0.65 : 1.0
                                    source: "image://appicon/" + Apps.encodeIcon(modelData.icon)

                                    scale: iconSlot.isPressed ? 0.86 : (1.0 + 0.26 * slotWrap.wave)
                                    transform: [
                                        Translate {
                                            y: iconSlot.isPressed ? 2 : (-6.0 * slotWrap.wave)
                                            Behavior on y { SpringAnimation { spring: 6.2; damping: 0.48; epsilon: 0.002 } }
                                        },
                                        Translate {
                                            y: iconSlot.bounceY
                                        }
                                    ]
                                    Behavior on scale { SpringAnimation { spring: 6.2; damping: 0.48; epsilon: 0.002 } }
                                }

                                // Crisp 4px macOS running indicator dot
                                Rectangle {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.bottom: parent.bottom
                                    anchors.bottomMargin: 3
                                    width: 4
                                    height: 4
                                    radius: 2
                                    opacity: modelData.open ? 1.0 : 0.0
                                    scale: modelData.open ? 1.0 : 0.3
                                    color: modelData.active
                                        ? (Theme.isLight ? "#0f172a" : "#ffffff")
                                        : (Theme.isLight ? Qt.rgba(0.10, 0.14, 0.20, 0.45) : Qt.rgba(1.0, 1.0, 1.0, 0.52))

                                    Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                    Behavior on scale { SpringAnimation { spring: 5.5; damping: 0.46; epsilon: 0.002 } }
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

                    // Slim macOS hairline + quiet Desktop Peek sliver
                    Item {
                        id: deskSliver
                        width: 12
                        height: 48

                        Rectangle {
                            x: 2
                            anchors.verticalCenter: parent.verticalCenter
                            width: 1
                            height: 26
                            color: Theme.isLight ? Qt.rgba(0.0, 0.0, 0.0, 0.16) : Qt.rgba(1.0, 1.0, 1.0, 0.24)
                        }

                        Rectangle {
                            x: 7
                            anchors.verticalCenter: parent.verticalCenter
                            width: 2
                            height: 18
                            radius: 1
                            color: (win.hoverDesktopSliver || win.desktopLocked)
                                ? Theme.accent
                                : (Theme.isLight ? Qt.rgba(0.0, 0.0, 0.0, 0.18) : Qt.rgba(1.0, 1.0, 1.0, 0.22))
                            Behavior on color { ColorAnimation { duration: 150 } }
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
}
