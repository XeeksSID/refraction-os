import QtQuick
import QtQuick.Layouts
import QtQuick.Window

QtObject {
    id: root

    // =========================================================================
    // 1. Click-Through Snapped Active-Window Focus Rim + Subtle Inactive Dim
    // =========================================================================
    property Window focusRimWin: Window {
        id: rimWin
        color: "transparent"
        flags: Qt.FramelessWindowHint | Qt.WindowTransparentForInput
        visible: Wm.hasSnapPair

        Component.onCompleted: {
            WmLayer.configureFullscreen(rimWin, "top", "none", "refraction-wm-rim")
            WmLayer.setClickThrough(rimWin, true)
        }

        onVisibleChanged: {
            if (visible) {
                WmLayer.configureFullscreen(rimWin, "top", "none", "refraction-wm-rim")
                WmLayer.setClickThrough(rimWin, true)
            }
        }

        // Subtle recess veil over inactive snapped pane(s) so focus is unmistakable
        Repeater {
            model: Wm.inactiveSnapRects
            Rectangle {
                required property var modelData
                x: modelData.x
                y: modelData.y
                width: modelData.w
                height: modelData.h
                radius: 6
                color: Wm.isLight ? Qt.rgba(0.08, 0.11, 0.16, 0.06) : Qt.rgba(0.0, 0.0, 0.0, 0.16)
                border.width: 1
                border.color: Wm.isLight ? Qt.rgba(0.12, 0.16, 0.22, 0.16) : Qt.rgba(1.0, 1.0, 1.0, 0.08)
            }
        }

        // Crisp 2px gliding accent border around the focused snapped window
        Rectangle {
            readonly property bool hasAct: Wm.activeSnapRect && Wm.activeSnapRect.w > 0
            visible: hasAct
            x: hasAct ? Wm.activeSnapRect.x : 0
            y: hasAct ? Wm.activeSnapRect.y : 0
            width: hasAct ? Wm.activeSnapRect.w : 100
            height: hasAct ? Wm.activeSnapRect.h : 100
            radius: 6
            color: "transparent"
            border.width: 2
            border.color: Qt.rgba(Wm.accent.r, Wm.accent.g, Wm.accent.b, 0.90)

            Behavior on x { SpringAnimation { spring: 7.2; damping: 0.72; epsilon: 0.5 } }
            Behavior on y { SpringAnimation { spring: 7.2; damping: 0.72; epsilon: 0.5 } }
            Behavior on width { SpringAnimation { spring: 7.2; damping: 0.72; epsilon: 0.5 } }
            Behavior on height { SpringAnimation { spring: 7.2; damping: 0.72; epsilon: 0.5 } }
        }
    }

    // =========================================================================
    // 2. Windows 11 Live Joint-Resize Snap Divider (Only Mapped During Split)
    // =========================================================================
    property Window dividerWin: Window {
        id: divWin
        color: "transparent"
        flags: Qt.FramelessWindowHint
        visible: Wm.hasSnapPair

        property bool dragging: false
        property bool hovered: divMa.containsMouse

        function syncMask() {
            if (!visible) return
            if (dragging) {
                WmLayer.clearInputMask(divWin)
            } else {
                WmLayer.setInputRect(divWin, Math.max(0, Wm.splitX - 6), 36, 12, Math.max(120, Wm.screenH - 72))
            }
        }

        Component.onCompleted: {
            WmLayer.configureFullscreen(divWin, "top", "none", "refraction-wm-divider")
            maskTimer.restart()
        }

        onVisibleChanged: {
            if (visible) {
                WmLayer.configureFullscreen(divWin, "top", "none", "refraction-wm-divider")
                maskTimer.restart()
            }
        }

        Timer {
            id: maskTimer
            interval: 30
            onTriggered: divWin.syncMask()
        }

        Connections {
            target: Wm
            function onSnapChanged() {
                if (divWin.visible && !divWin.dragging) divWin.syncMask()
            }
        }

        MouseArea {
            id: divMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.SizeHorCursor
            onPressed: (mouse) => {
                divWin.dragging = true
                divWin.syncMask()
                Wm.beginDividerDrag()
                Wm.dragDividerTo(Math.round(mouse.x))
            }
            onPositionChanged: (mouse) => {
                if (divWin.dragging) {
                    Wm.dragDividerTo(Math.round(mouse.x))
                }
            }
            onReleased: {
                divWin.dragging = false
                Wm.endDividerDrag()
                divWin.syncMask()
            }
            onCanceled: {
                divWin.dragging = false
                Wm.endDividerDrag()
                divWin.syncMask()
            }
        }

        // Subtle vertical seam bar
        Rectangle {
            x: Wm.splitX - 1
            y: 4
            width: 2
            height: Math.max(100, Wm.screenH - 8)
            color: (divWin.hovered || divWin.dragging)
                ? Qt.rgba(Wm.accent.r, Wm.accent.g, Wm.accent.b, 0.55)
                : (Wm.isLight ? Qt.rgba(0.12, 0.16, 0.22, 0.14) : Qt.rgba(1.0, 1.0, 1.0, 0.08))
            Behavior on color { ColorAnimation { duration: 120 } }
        }

        // Windows 11 frosted vertical grab pill
        Rectangle {
            width: (divWin.hovered || divWin.dragging) ? 8 : 4
            height: (divWin.hovered || divWin.dragging) ? 54 : 32
            x: Wm.splitX - width / 2
            y: Math.round((Wm.screenH - height) / 2)
            radius: 4
            color: divWin.dragging
                ? Wm.accent
                : (divWin.hovered
                    ? Wm.glassBg
                    : (Wm.isLight ? Qt.rgba(0.12, 0.16, 0.22, 0.24) : Qt.rgba(1.0, 1.0, 1.0, 0.28)))
            border.width: (divWin.hovered || divWin.dragging) ? 1 : 0
            border.color: divWin.dragging ? Wm.accent : Wm.border

            Behavior on width { SpringAnimation { spring: 6.5; damping: 0.55; epsilon: 0.1 } }
            Behavior on height { SpringAnimation { spring: 6.5; damping: 0.55; epsilon: 0.2 } }
            Behavior on color { ColorAnimation { duration: 120 } }
        }
    }

    // =========================================================================
    // 3. Windows 11 Snap Layouts Overlay (Win + Z) — Apple Continuous Squircle
    // =========================================================================
    property Window layoutsWin: Window {
        id: layWin
        color: "transparent"
        flags: Qt.FramelessWindowHint
        visible: false
        property bool shown: false

        Connections {
            target: Wm
            function onLayoutsOpenChanged() {
                if (Wm.layoutsOpen) {
                    closeTimer.stop()
                    WmLayer.configureFullscreen(layWin, "overlay", "exclusive", "refraction-wm-layouts")
                    layWin.shown = false
                    layWin.visible = true
                    openTimer.restart()
                    layKeyTrap.forceActiveFocus()
                } else {
                    openTimer.stop()
                    layWin.shown = false
                    closeTimer.restart()
                }
            }
        }

        Timer { id: openTimer; interval: 16; onTriggered: layWin.shown = true }
        Timer { id: closeTimer; interval: 150; onTriggered: if (!layWin.shown) layWin.visible = false }

        Item {
            id: layKeyTrap
            anchors.fill: parent
            focus: true
            Keys.onEscapePressed: Wm.layoutsOpen = false

            MouseArea {
                anchors.fill: parent
                onClicked: Wm.layoutsOpen = false
            }

            Item {
                id: card
                width: 416
                height: layCol.implicitHeight + 28
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                anchors.topMargin: 52
                opacity: layWin.shown ? 1.0 : 0.0
                scale: layWin.shown ? 1.0 : 0.94

                Behavior on opacity { NumberAnimation { duration: layWin.shown ? 180 : 130; easing.type: Easing.OutQuint } }
                Behavior on scale {
                    NumberAnimation {
                        duration: layWin.shown ? 220 : 140
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
                    }
                }

                // GPU-Cached Apple G2/G3 Continuous Squircle Glass Canvas
                Canvas {
                    id: layBg
                    anchors.fill: parent
                    layer.enabled: true
                    onWidthChanged: requestPaint()
                    onHeightChanged: requestPaint()
                    Connections { target: Wm; function onThemeChanged() { layBg.requestPaint() } }
                    onPaint: {
                        var ctx = getContext("2d")
                        ctx.clearRect(0, 0, width, height)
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
                        sq(0.5, 0.5, width - 1, height - 1, 16)
                        ctx.fillStyle = Wm.glassBg
                        ctx.fill()
                        ctx.lineWidth = 1
                        ctx.strokeStyle = Wm.border
                        ctx.stroke()
                    }
                }

                MouseArea { anchors.fill: parent }

                component SnapTile: Rectangle {
                    property string label: ""
                    property string preset: ""
                    radius: 7
                    color: ma.containsMouse ? Wm.cardHover : Wm.cardBg
                    border.width: 1
                    border.color: ma.containsMouse ? Wm.accent : Wm.border
                    Behavior on color { ColorAnimation { duration: 100 } }

                    Text {
                        anchors.centerIn: parent
                        text: parent.label
                        color: Wm.fg
                        font.family: "Inter"
                        font.pixelSize: 11
                        font.weight: Font.Medium
                    }

                    MouseArea {
                        id: ma
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: Wm.applyLayoutPreset(parent.preset)
                    }
                }

                ColumnLayout {
                    id: layCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 14
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            text: "Snap Layouts"
                            color: Wm.fg
                            font.family: "Inter"
                            font.pixelSize: 14
                            font.weight: Font.DemiBold
                            Layout.fillWidth: true
                        }
                        Text {
                            text: "Win + Arrows · Esc"
                            color: Wm.sub
                            font.family: "Inter"
                            font.pixelSize: 11
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        // 50 / 50 Split
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 54
                            spacing: 4
                            SnapTile { Layout.fillWidth: true; Layout.fillHeight: true; label: "50%"; preset: "50-left" }
                            SnapTile { Layout.fillWidth: true; Layout.fillHeight: true; label: "50%"; preset: "50-right" }
                        }

                        // 65 / 35 Split
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 54
                            spacing: 4
                            SnapTile { Layout.fillWidth: true; Layout.preferredWidth: 65; Layout.fillHeight: true; label: "65%"; preset: "65-left" }
                            SnapTile { Layout.fillWidth: true; Layout.preferredWidth: 35; Layout.fillHeight: true; label: "35%"; preset: "65-right" }
                        }

                        // 4 Quadrants
                        GridLayout {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 54
                            columns: 2
                            rowSpacing: 4
                            columnSpacing: 4
                            SnapTile { Layout.fillWidth: true; Layout.fillHeight: true; label: "TL"; preset: "tl" }
                            SnapTile { Layout.fillWidth: true; Layout.fillHeight: true; label: "TR"; preset: "tr" }
                            SnapTile { Layout.fillWidth: true; Layout.fillHeight: true; label: "BL"; preset: "bl" }
                            SnapTile { Layout.fillWidth: true; Layout.fillHeight: true; label: "BR"; preset: "br" }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        SnapTile { Layout.fillWidth: true; height: 30; label: "Maximize"; preset: "max" }
                        SnapTile { Layout.fillWidth: true; height: 30; label: "Restore Floating Size"; preset: "restore" }
                    }
                }
            }
        }
    }
}
