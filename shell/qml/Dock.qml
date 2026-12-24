import QtQuick
import QtQuick.Window

Window {
    id: win
    width: 780
    height: 100
    minimumWidth: 780
    maximumWidth: 780
    minimumHeight: 100
    maximumHeight: 100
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
        const pw = Math.max(336, Math.min(win.width, Math.ceil(pill.width) + 16))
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

    Timer { id: initMaskTimer; interval: 80; onTriggered: win.syncInputRegion() }
    onWantShowChanged: {
        if (wantShow) { hideMaskTimer.stop(); syncInputRegion() }
        else { hideMaskTimer.restart() }
    }
    Timer { id: hideMaskTimer; interval: 210; onTriggered: win.syncInputRegion() }
    Timer { id: barPeekTimer; interval: 1800; onTriggered: win.peekingBar = false }

    Timer {
        id: dwellPeekTimer
        interval: 180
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
        interval: 260
        onTriggered: {
            if (win.hoverDesktopSliver && !win.desktopLocked) Wayfire.startDesktopPeek()
        }
    }

    Connections {
        target: ShellIpc
        function onCommandReceived(cmd) {
            if (cmd === "toggle-dock") win.manualForceShow = !win.manualForceShow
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

        // Gliding Apple Continuous-Squircle Tooltip Pill
        Item {
            id: tooltip
            readonly property bool tipActive: !win.peekOpen && win.wantShow && (win.hoverTip.length > 0)
            visible: opacity > 0.01
            z: 5
            height: 24
            width: Math.ceil(tipLbl.implicitWidth + 18)
            x: Math.max(6, Math.min(win.width - width - 6, win.hoverLocalX - width / 2))
            y: tipActive ? (pill.y - height - 10) : (pill.y - height - 4)
            opacity: tipActive ? 1.0 : 0.0
            scale: tipActive ? 1.0 : 0.94

            Behavior on x { SpringAnimation { spring: 7.5; damping: 0.62; epsilon: 0.25 } }
            Behavior on y { SpringAnimation { spring: 7.0; damping: 0.65; epsilon: 0.25 } }
            Behavior on opacity { NumberAnimation { duration: tipActive ? 125 : 90; easing.type: Easing.OutCubic } }
            Behavior on scale { SpringAnimation { spring: 7.0; damping: 0.58; epsilon: 0.002 } }

            Canvas {
                id: tipBg
                anchors.fill: parent
                layer.enabled: true
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()
                Connections { target: Theme; function onChanged() { tipBg.requestPaint() } }
                onPaint: {
                    var ctx = getContext("2d")
                    ctx.clearRect(0, 0, width, height)
                    var x = 0.5, y = 0.5, w = width - 1, h = height - 1
                    var s = Math.min(8 * 1.48, Math.min(w, h) / 2.0)
                    var c = s * 0.135
                    ctx.beginPath()
                    ctx.moveTo(x + s, y)
                    ctx.lineTo(x + w - s, y)
                    ctx.bezierCurveTo(x + w - c, y, x + w, y + c, x + w, y + s)
                    ctx.lineTo(x + w, y + h - s)
                    ctx.bezierCurveTo(x + w, y + h - c, x + w - c, y + h, x + w - s, y + h)
                    ctx.lineTo(x + s, y + h)
                    ctx.bezierCurveTo(x + c, y + h, x, y + h - c, x, y + h - s)
                    ctx.lineTo(x, y + s)
                    ctx.bezierCurveTo(x, y + c, x + c, y, x + s, y)
                    ctx.closePath()
                    ctx.fillStyle = Theme.glassBg
                    ctx.fill()
                    ctx.lineWidth = 1
                    ctx.strokeStyle = Theme.border
                    ctx.stroke()
                }
            }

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

        // Concentric 52px Apple Continuous-Squircle Liquid Glass Dock Tray
        Item {
            id: pill
            height: 52
            width: Math.min(win.width - 16, Math.max(336, Math.ceil(dockRow.implicitWidth + 24)))
            anchors.horizontalCenter: parent.horizontalCenter
            y: win.wantShow ? (win.height - height - 5) : (win.height + 10)
            opacity: win.wantShow ? 1.0 : 0.0

            onWidthChanged: { if (win.visible) win.syncInputRegion() }

            Behavior on width { SpringAnimation { spring: 6.2; damping: 0.68; epsilon: 0.25 } }
            Behavior on y { SpringAnimation { spring: 5.6; damping: 0.72; epsilon: 0.25 } }
            Behavior on opacity {
                NumberAnimation {
                    duration: win.wantShow ? 180 : 135
                    easing.type: win.wantShow ? Easing.OutQuint : Easing.InCubic
                }
            }

            Canvas {
                id: dockGlass
                anchors.fill: parent
                layer.enabled: true
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()
                Connections { target: Theme; function onChanged() { dockGlass.requestPaint() } }
                onPaint: {
                    var ctx = getContext("2d")
                    ctx.clearRect(0, 0, width, height)
                    if (width < 4 || height < 4) return
                    function sq(x, y, w, h, r) {
                        var s = Math.min(r * 1.48, Math.min(w, h) / 2.0)
                        var c = s * 0.135
                        ctx.beginPath()
                        ctx.moveTo(x + s, y)
                        ctx.lineTo(x + w - s, y)
                        ctx.bezierCurveTo(x + w - c, y, x + w, y + c, x + w, y + s)
                        ctx.lineTo(x + w, y + h - s)
                        ctx.bezierCurveTo(x + w, y + h - c, x + w - c, y + h, x + w - s, y + h)
                        ctx.lineTo(x + s, y + h)
                        ctx.bezierCurveTo(x + c, y + h, x, y + h - c, x, y + h - s)
                        ctx.lineTo(x, y + s)
                        ctx.bezierCurveTo(x, y + c, x + c, y, x + s, y)
                        ctx.closePath()
                    }
                    var t = win.glassT
                    var isL = Theme.isLight
                    var g = ctx.createLinearGradient(0, 0, 0, height)
                    if (isL) {
                        g.addColorStop(0.0, Qt.rgba(0.99, 0.99, 1.00, 0.56 + t * 0.30))
                        g.addColorStop(0.55, Qt.rgba(0.94, 0.96, 0.99, 0.50 + t * 0.32))
                        g.addColorStop(1.0, Qt.rgba(0.91, 0.94, 0.98, 0.56 + t * 0.32))
                    } else {
                        g.addColorStop(0.0, Qt.rgba(0.20, 0.23, 0.29, 0.50 + t * 0.32))
                        g.addColorStop(0.55, Qt.rgba(0.11, 0.13, 0.18, 0.56 + t * 0.30))
                        g.addColorStop(1.0, Qt.rgba(0.08, 0.10, 0.14, 0.64 + t * 0.28))
                    }
                    sq(0.5, 0.5, width - 1, height - 1, 15)
                    ctx.fillStyle = g
                    ctx.fill()
                    ctx.lineWidth = 1
                    ctx.strokeStyle = isL ? Qt.rgba(1.0, 1.0, 1.0, 0.80) : Qt.rgba(1.0, 1.0, 1.0, 0.28 + t * 0.06)
                    ctx.stroke()

                    var sg = ctx.createLinearGradient(0, 1, 0, height - 1)
                    sg.addColorStop(0.0, isL ? Qt.rgba(1.0, 1.0, 1.0, 0.46) : Qt.rgba(1.0, 1.0, 1.0, 0.18))
                    sg.addColorStop(0.30, Qt.rgba(1.0, 1.0, 1.0, 0.0))
                    sg.addColorStop(0.85, Qt.rgba(1.0, 1.0, 1.0, 0.0))
                    sg.addColorStop(1.0, isL ? Qt.rgba(1.0, 1.0, 1.0, 0.20) : Qt.rgba(1.0, 1.0, 1.0, 0.08))
                    sq(1.5, 1.5, width - 3, height - 3, 14)
                    ctx.fillStyle = sg
                    ctx.fill()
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
                            height: 52
                            z: iconSlot.isHovered ? 3 : (wave > 0.1 ? 2 : 1)

                            Rectangle {
                                visible: slotWrap.showSep
                                x: 5
                                anchors.verticalCenter: parent.verticalCenter
                                width: 1
                                height: 28
                                color: Theme.isLight ? Qt.rgba(0.0, 0.0, 0.0, 0.16) : Qt.rgba(1.0, 1.0, 1.0, 0.24)
                            }

                            Item {
                                id: iconSlot
                                x: slotWrap.showSep ? 11 : 0
                                width: 42
                                height: 52

                                readonly property bool isHovered: slotMa.containsMouse
                                readonly property bool isPressed: slotMa.pressed
                                property real bounceY: 0

                                SequentialAnimation {
                                    id: launchBounce
                                    NumberAnimation { target: iconSlot; property: "bounceY"; to: -12; duration: 155; easing.type: Easing.OutQuad }
                                    NumberAnimation { target: iconSlot; property: "bounceY"; to: 0; duration: 150; easing.type: Easing.InQuad }
                                    NumberAnimation { target: iconSlot; property: "bounceY"; to: -5; duration: 105; easing.type: Easing.OutQuad }
                                    NumberAnimation { target: iconSlot; property: "bounceY"; to: 0; duration: 105; easing.type: Easing.InQuad }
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
                                            Behavior on y { SpringAnimation { spring: 6.4; damping: 0.48; epsilon: 0.05 } }
                                        },
                                        Translate { y: iconSlot.bounceY }
                                    ]
                                    Behavior on scale { SpringAnimation { spring: 6.4; damping: 0.48; epsilon: 0.002 } }
                                }

                                Rectangle {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.bottom: parent.bottom
                                    anchors.bottomMargin: 4
                                    width: 4
                                    height: 4
                                    radius: 2
                                    opacity: modelData.open ? 1.0 : 0.0
                                    scale: modelData.open ? 1.0 : 0.3
                                    color: modelData.active
                                        ? (Theme.isLight ? "#0f172a" : "#ffffff")
                                        : (Theme.isLight ? Qt.rgba(0.10, 0.14, 0.20, 0.45) : Qt.rgba(1.0, 1.0, 1.0, 0.55))
                                    Behavior on opacity { NumberAnimation { duration: 165; easing.type: Easing.OutCubic } }
                                    Behavior on scale { SpringAnimation { spring: 5.8; damping: 0.46; epsilon: 0.002 } }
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
                                        if (win.hoverKey === modelData.key) { win.hoverKey = ""; win.hoverTip = "" }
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

                    Item {
                        id: deskSliver
                        width: 12
                        height: 52

                        Rectangle {
                            x: 2
                            anchors.verticalCenter: parent.verticalCenter
                            width: 1
                            height: 28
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
                            Behavior on color { ColorAnimation { duration: 140 } }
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
