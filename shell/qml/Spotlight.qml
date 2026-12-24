import QtQuick
import QtQuick.Layouts
import QtQuick.Window

Window {
    id: win
    color: "transparent"
    flags: Qt.FramelessWindowHint
    visible: false

    property var resultsModel: []
    property int selectedIdx: 0
    property bool shown: false

    function openSpotlight() {
        if (visible && shown) return
        closeTimer.stop()
        queryInput.text = ""
        refreshResults()
        Layer.configure(win, "overlay", true, true, true, true, -1, 0, 0, 0, 0, "exclusive", "refraction-spotlight")
        shown = false
        visible = true
        openTimer.restart()
        queryInput.forceActiveFocus()
    }

    function closeSpotlight() {
        if (!visible) return
        openTimer.stop()
        if (!shown) { visible = false; return }
        shown = false
        closeTimer.restart()
    }

    function toggleSpotlight() {
        if (visible && shown) closeSpotlight()
        else openSpotlight()
    }

    function refreshResults() {
        resultsModel = Launcher.searchSpotlight(queryInput.text)
        selectedIdx = 0
    }

    function runSelected() {
        if (resultsModel.length > 0 && selectedIdx >= 0 && selectedIdx < resultsModel.length) {
            const item = resultsModel[selectedIdx]
            closeSpotlight()
            Launcher.executeItem(item)
        }
    }

    Timer { id: openTimer; interval: 16; onTriggered: win.shown = true }
    Timer { id: closeTimer; interval: 150; onTriggered: { if (!win.shown) win.visible = false } }

    Connections {
        target: Launcher
        function onFileIndexChanged() {
            if (win.visible && queryInput.text.trim().length >= 2) win.refreshResults()
        }
    }

    Item {
        anchors.fill: parent
        focus: true

        Keys.onPressed: (event) => {
            if (event.key === Qt.Key_Escape) { win.closeSpotlight(); event.accepted = true }
            else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) { win.runSelected(); event.accepted = true }
            else if (event.key === Qt.Key_Down && win.resultsModel.length > 0) { win.selectedIdx = (win.selectedIdx + 1) % win.resultsModel.length; event.accepted = true }
            else if (event.key === Qt.Key_Up && win.resultsModel.length > 0) { win.selectedIdx = (win.selectedIdx - 1 + win.resultsModel.length) % win.resultsModel.length; event.accepted = true }
        }

        MouseArea { anchors.fill: parent; onClicked: win.closeSpotlight() }

        // Apple Continuous-Squircle Spotlight Card + Shared Gliding Selection Pill
        Item {
            id: card
            width: 560
            height: Math.min(440, col.implicitHeight + 20)
            clip: true
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.topMargin: 118
            transformOrigin: Item.Top
            opacity: win.shown ? 1.0 : 0.0
            scale: win.shown ? 1.0 : 0.96

            transform: Translate {
                y: win.shown ? 0 : -10
                Behavior on y {
                    NumberAnimation {
                        duration: win.shown ? 220 : 145
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
                    }
                }
            }
            Behavior on height {
                NumberAnimation {
                    duration: 185
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
                }
            }
            Behavior on scale {
                NumberAnimation {
                    duration: win.shown ? 220 : 145
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
                }
            }
            Behavior on opacity {
                NumberAnimation {
                    duration: win.shown ? 175 : 135
                    easing.type: win.shown ? Easing.OutQuint : Easing.InCubic
                }
            }

            Canvas {
                id: spotBg
                anchors.fill: parent
                layer.enabled: true
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()
                Connections { target: Theme; function onChanged() { spotBg.requestPaint() } }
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
                    ctx.fillStyle = Theme.glassBg
                    ctx.fill()
                    ctx.lineWidth = 1
                    ctx.strokeStyle = Theme.border
                    ctx.stroke()
                }
            }

            MouseArea { anchors.fill: parent }

            ColumnLayout {
                id: col
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 10
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: 6
                    Layout.rightMargin: 6
                    height: 40
                    spacing: 10
                    Image {
                        width: 18; height: 18; sourceSize: Qt.size(36, 36)
                        source: "image://icon/search/" + Theme.hex(Theme.accent)
                    }
                    TextInput {
                        id: queryInput
                        Layout.fillWidth: true
                        color: Theme.fg
                        selectionColor: Theme.accent
                        selectedTextColor: Theme.accentFg
                        font.family: "Inter"; font.pixelSize: 16
                        verticalAlignment: TextInput.AlignVCenter
                        onTextChanged: win.refreshResults()
                        Text {
                            anchors.fill: parent
                            verticalAlignment: Text.AlignVCenter
                            text: "Apps, files, math (18*42), or commands…"
                            color: Theme.sub
                            font.family: "Inter"; font.pixelSize: 15
                            visible: queryInput.text.length === 0
                        }
                    }
                    Text {
                        text: "ESC"
                        color: Theme.sub
                        font.family: "JetBrains Mono"; font.pixelSize: 11
                    }
                }

                Rectangle { visible: win.resultsModel.length > 0; Layout.fillWidth: true; height: 1; color: Theme.border }

                Item {
                    visible: win.resultsModel.length > 0
                    Layout.fillWidth: true
                    implicitHeight: resultsCol.implicitHeight

                    Rectangle {
                        visible: win.resultsModel.length > 0 && win.selectedIdx >= 0 && win.selectedIdx < win.resultsModel.length
                        x: 0
                        y: win.selectedIdx * 45
                        width: parent.width
                        height: 42
                        radius: 10
                        color: Theme.cardHover
                        border.width: 1
                        border.color: Theme.border
                        Behavior on y { SpringAnimation { spring: 7.5; damping: 0.60; epsilon: 0.25 } }
                    }

                    ColumnLayout {
                        id: resultsCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        spacing: 3

                        Repeater {
                            model: win.resultsModel
                            Item {
                                required property var modelData
                                required property int index
                                Layout.fillWidth: true
                                height: 42
                                readonly property bool isSel: index === win.selectedIdx

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 12
                                    spacing: 10
                                    Image {
                                        width: modelData.isSvg ? 18 : 24
                                        height: modelData.isSvg ? 18 : 24
                                        sourceSize: Qt.size(48, 48)
                                        smooth: true
                                        source: modelData.isSvg
                                            ? ("image://icon/" + modelData.icon + "/" + Theme.hex(modelData.kind === "calc" ? Theme.accent : Theme.fg))
                                            : ("image://appicon/" + Apps.encodeIcon(modelData.icon))
                                    }
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 1
                                        Text {
                                            text: modelData.title
                                            color: modelData.kind === "calc" ? Theme.accent : Theme.fg
                                            font.family: modelData.kind === "calc" ? "JetBrains Mono" : "Inter"
                                            font.pixelSize: modelData.kind === "calc" ? 15 : 13
                                            font.weight: Font.Medium
                                            elide: Text.ElideRight
                                            Layout.fillWidth: true
                                        }
                                        Text {
                                            visible: modelData.subtitle && modelData.subtitle.length > 0
                                            text: modelData.subtitle || ""
                                            color: Theme.sub
                                            font.family: "Inter"; font.pixelSize: 11
                                            elide: Text.ElideRight
                                            Layout.fillWidth: true
                                        }
                                    }
                                    Image {
                                        visible: isSel
                                        width: 14; height: 14; sourceSize: Qt.size(28, 28)
                                        source: "image://icon/chevron-right/" + Theme.hex(Theme.accent)
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onEntered: win.selectedIdx = index
                                    onClicked: { win.closeSpotlight(); Launcher.executeItem(modelData) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
