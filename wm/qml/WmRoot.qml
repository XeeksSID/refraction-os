import QtQuick
import QtQuick.Layouts
import QtQuick.Window

QtObject {
    id: root

    // =========================================================================
    // 1. Click-Through Snapped Focus Rim + Inactive Dim + Live Divider Visual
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

        // Subtle recess veil over inactive snapped pane(s)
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

        // Visual center seam bar (rendered here so the grab strip stays frozen during drag)
        Rectangle {
            x: Wm.splitX - 1
            y: 4
            width: 2
            height: Math.max(100, Wm.screenH - 8)
            color: (Wm.dividerHovered || Wm.dividerDragging)
                ? Qt.rgba(Wm.accent.r, Wm.accent.g, Wm.accent.b, 0.58)
                : (Wm.isLight ? Qt.rgba(0.12, 0.16, 0.22, 0.14) : Qt.rgba(1.0, 1.0, 1.0, 0.08))
            Behavior on color { ColorAnimation { duration: 120 } }
        }

        // Windows 11 frosted vertical grab pill
        Rectangle {
            width: (Wm.dividerHovered || Wm.dividerDragging) ? 8 : 4
            height: (Wm.dividerHovered || Wm.dividerDragging) ? 54 : 32
            x: Wm.splitX - width / 2
            y: Math.round((Wm.screenH - height) / 2)
            radius: 4
            color: Wm.dividerDragging
                ? Wm.accent
                : (Wm.dividerHovered
                    ? Wm.glassBg
                    : (Wm.isLight ? Qt.rgba(0.12, 0.16, 0.22, 0.24) : Qt.rgba(1.0, 1.0, 1.0, 0.28)))
            border.width: (Wm.dividerHovered || Wm.dividerDragging) ? 1 : 0
            border.color: Wm.dividerDragging ? Wm.accent : Wm.border

            Behavior on width { SpringAnimation { spring: 6.5; damping: 0.55; epsilon: 0.1 } }
            Behavior on height { SpringAnimation { spring: 6.5; damping: 0.55; epsilon: 0.2 } }
            Behavior on color { ColorAnimation { duration: 120 } }
        }
    }

    // =========================================================================
    // 2. Tiny 14px Joint-Resize Hit Strip (Zero Fullscreen Input Interception)
    // =========================================================================
    property Window dividerWin: Window {
        id: divWin
        color: "transparent"
        flags: Qt.FramelessWindowHint
        visible: Wm.hasSnapPair

        readonly property int stripW: 14
        readonly property int stripTop: 44
        readonly property int stripH: Math.max(120, Wm.screenH - 108)

        function reposition() {
            if (!visible || Wm.dividerDragging) return
            WmLayer.moveStrip(divWin, Math.max(0, Wm.splitX - 7), stripTop, stripW, stripH)
        }

        Component.onCompleted: {
            WmLayer.configureStrip(divWin, Math.max(0, Wm.splitX - 7), stripTop, stripW, stripH, "refraction-wm-divider")
        }

        onVisibleChanged: {
            if (visible) {
                WmLayer.configureStrip(divWin, Math.max(0, Wm.splitX - 7), stripTop, stripW, stripH, "refraction-wm-divider")
            } else {
                Wm.dividerHovered = false
            }
        }

        Connections {
            target: Wm
            function onSnapChanged() { divWin.reposition() }
            function onDividerUiChanged() {
                if (!Wm.dividerDragging) divWin.reposition()
            }
        }

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.SizeHorCursor
            property real pressX: 0

            onEntered: Wm.dividerHovered = true
            onExited: { if (!pressed) Wm.dividerHovered = false }

            onPressed: (mouse) => {
                pressX = mouse.x
                Wm.beginDividerDrag()
            }
            onPositionChanged: (mouse) => {
                if (Wm.dividerDragging) {
                    Wm.dragDividerBy(Math.round(mouse.x - pressX))
                }
            }
            onReleased: {
                Wm.endDividerDrag()
                divWin.reposition()
                Wm.dividerHovered = containsMouse
            }
            onCanceled: {
                Wm.endDividerDrag()
                divWin.reposition()
                Wm.dividerHovered = false
            }
        }
    }

    // =========================================================================
    // 3. Windows 11 + macOS Snap Layouts Picker (Win + Z)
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

            MouseArea { anchors.fill: parent; onClicked: Wm.layoutsOpen = false }

            Item {
                width: 492
                height: layCol.implicitHeight + 28
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                anchors.topMargin: 50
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
                        var x = 0.5, y = 0.5, w = width - 1, h = height - 1
                        var s = Math.min(16 * 1.48, Math.min(w, h) / 2.0)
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
                            text: "Win + Arrows · Win + Z · Esc"
                            color: Wm.sub
                            font.family: "Inter"
                            font.pixelSize: 11
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        // 50 / 50 Split
                        RowLayout {
                            Layout.fillWidth: true; Layout.preferredHeight: 54; spacing: 3
                            SnapTile { Layout.fillWidth: true; Layout.fillHeight: true; label: "50%"; preset: "50-left" }
                            SnapTile { Layout.fillWidth: true; Layout.fillHeight: true; label: "50%"; preset: "50-right" }
                        }

                        // 65 / 35 Split
                        RowLayout {
                            Layout.fillWidth: true; Layout.preferredHeight: 54; spacing: 3
                            SnapTile { Layout.fillWidth: true; Layout.preferredWidth: 65; Layout.fillHeight: true; label: "65%"; preset: "65-left" }
                            SnapTile { Layout.fillWidth: true; Layout.preferredWidth: 35; Layout.fillHeight: true; label: "35%"; preset: "65-right" }
                        }

                        // 35 / 65 Split
                        RowLayout {
                            Layout.fillWidth: true; Layout.preferredHeight: 54; spacing: 3
                            SnapTile { Layout.fillWidth: true; Layout.preferredWidth: 35; Layout.fillHeight: true; label: "35%"; preset: "35-left" }
                            SnapTile { Layout.fillWidth: true; Layout.preferredWidth: 65; Layout.fillHeight: true; label: "65%"; preset: "35-right" }
                        }

                        // 3 Columns
                        RowLayout {
                            Layout.fillWidth: true; Layout.preferredHeight: 54; spacing: 3
                            SnapTile { Layout.fillWidth: true; Layout.fillHeight: true; label: "L"; preset: "col-1" }
                            SnapTile { Layout.fillWidth: true; Layout.fillHeight: true; label: "C"; preset: "col-2" }
                            SnapTile { Layout.fillWidth: true; Layout.fillHeight: true; label: "R"; preset: "col-3" }
                        }

                        // 4 Quadrants
                        GridLayout {
                            Layout.fillWidth: true; Layout.preferredHeight: 54; columns: 2; rowSpacing: 3; columnSpacing: 3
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

    // =========================================================================
    // 4. Windows 11 Snap Assist (Pop-up Picker in the Empty Opposite Half)
    // =========================================================================
    property Window assistWin: Window {
        id: astWin
        color: "transparent"
        flags: Qt.FramelessWindowHint
        visible: false
        property bool shown: false

        Connections {
            target: Wm
            function onAssistChanged() {
                if (Wm.assistOpen) {
                    astCloseTimer.stop()
                    WmLayer.configureFullscreen(astWin, "overlay", "exclusive", "refraction-wm-assist")
                    astWin.shown = false
                    astWin.visible = true
                    astOpenTimer.restart()
                    astKeyTrap.forceActiveFocus()
                } else {
                    astOpenTimer.stop()
                    astWin.shown = false
                    astCloseTimer.restart()
                }
            }
        }

        Timer { id: astOpenTimer; interval: 16; onTriggered: astWin.shown = true }
        Timer { id: astCloseTimer; interval: 140; onTriggered: if (!astWin.shown) astWin.visible = false }

        Item {
            id: astKeyTrap
            anchors.fill: parent
            focus: true
            Keys.onEscapePressed: Wm.closeAssist()

            MouseArea { anchors.fill: parent; onClicked: Wm.closeAssist() }

            Item {
                width: Math.min(460, Math.round(Wm.screenW * 0.42))
                height: Math.min(340, astCol.implicitHeight + 28)
                x: Wm.assistSide === "left"
                    ? Math.round((Wm.screenW / 2 - width) / 2)
                    : Math.round(Wm.screenW / 2 + (Wm.screenW / 2 - width) / 2)
                y: Math.round((Wm.screenH - height) / 2)
                opacity: astWin.shown ? 1.0 : 0.0
                scale: astWin.shown ? 1.0 : 0.95

                Behavior on opacity { NumberAnimation { duration: astWin.shown ? 180 : 120; easing.type: Easing.OutQuint } }
                Behavior on scale {
                    NumberAnimation {
                        duration: astWin.shown ? 220 : 130
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
                    }
                }

                Canvas {
                    id: astBg
                    anchors.fill: parent
                    layer.enabled: true
                    onWidthChanged: requestPaint()
                    onHeightChanged: requestPaint()
                    Connections { target: Wm; function onThemeChanged() { astBg.requestPaint() } }
                    onPaint: {
                        var ctx = getContext("2d")
                        ctx.clearRect(0, 0, width, height)
                        var x = 0.5, y = 0.5, w = width - 1, h = height - 1
                        var s = Math.min(16 * 1.48, Math.min(w, h) / 2.0)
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
                        ctx.fillStyle = Wm.glassBg
                        ctx.fill()
                        ctx.lineWidth = 1
                        ctx.strokeStyle = Wm.border
                        ctx.stroke()
                    }
                }

                MouseArea { anchors.fill: parent }

                ColumnLayout {
                    id: astCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 14
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            text: "Snap beside active window"
                            color: Wm.fg
                            font.family: "Inter"
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            Layout.fillWidth: true
                        }
                        Rectangle {
                            width: 22; height: 22; radius: 6
                            color: xMa.containsMouse ? Qt.rgba(0.86, 0.22, 0.22, 0.28) : "transparent"
                            Text {
                                anchors.centerIn: parent
                                text: "×"
                                color: xMa.containsMouse ? "#fca5a5" : Wm.sub
                                font.family: "Inter"; font.pixelSize: 13
                            }
                            MouseArea { id: xMa; anchors.fill: parent; hoverEnabled: true; onClicked: Wm.closeAssist() }
                        }
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: 2
                        rowSpacing: 8
                        columnSpacing: 8

                        Repeater {
                            model: Wm.assistCandidates
                            Rectangle {
                                required property var modelData
                                Layout.fillWidth: true
                                height: 64
                                radius: 10
                                color: cMa.containsMouse ? Wm.cardHover : Wm.cardBg
                                border.width: 1
                                border.color: cMa.containsMouse ? Wm.accent : Wm.border
                                Behavior on color { ColorAnimation { duration: 110 } }

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: 10
                                    spacing: 3
                                    Text {
                                        text: modelData.title
                                        color: Wm.fg
                                        font.family: "Inter"; font.pixelSize: 12; font.weight: Font.Medium
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }
                                    Text {
                                        text: modelData.minimized ? "Minimized · Click to snap" : "Open · Click to snap"
                                        color: Wm.sub
                                        font.family: "Inter"; font.pixelSize: 11
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }
                                }

                                MouseArea {
                                    id: cMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: Wm.applySnapAssist(modelData.id)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
