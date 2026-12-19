import QtQuick
import QtQuick.Layouts
import QtQuick.Window

Window {
    id: win
    color: "transparent"
    flags: Qt.FramelessWindowHint
    visible: false

    signal requestPowerOverlay()
    signal requestAudioFlyout()

    property bool animShown: false
    property bool outputExpanded: false

    function openPanel() {
        if (visible) return
        outputExpanded = false
        Control.refresh()
        Notifs.hideToast()
        Layer.configure(win, "overlay", true, true, true, true, -1, 0, 0, 0, 0, "exclusive", "refraction-control-center")
        visible = true
        animShown = true
        keyTrap.forceActiveFocus()
    }

    function closePanel() {
        if (!visible) return
        animShown = false
        closeDelay.restart()
    }

    Timer {
        id: closeDelay
        interval: Theme.durExit
        onTriggered: win.visible = false
    }

    // Soft macOS backdrop scrim (paired with real GPU Wayfire Kawase blur!)
    Rectangle {
        id: keyTrap
        anchors.fill: parent
        color: Theme.scrim
        opacity: win.animShown ? 1.0 : 0.0
        Behavior on opacity { NumberAnimation { duration: win.animShown ? Theme.durEnter : Theme.durExit; easing.type: Easing.OutCubic } }
        focus: true
        Keys.onEscapePressed: win.closePanel()

        MouseArea {
            anchors.fill: parent
            onClicked: win.closePanel()
        }

        // Centered macOS Control Center morphing directly from beneath the Top Dynamic Island
        GlassSurface {
            id: panel
            modal: true
            width: 376
            height: Math.min(Screen.height - 134, Math.ceil(panelCol.implicitHeight + 28))
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.topMargin: 48
            radius: Theme.radius + 5

            opacity: win.animShown ? 1.0 : 0.0
            scale: win.animShown ? 1.0 : 0.93
            transformOrigin: Item.Top
            transform: Translate {
                y: win.animShown ? 0 : -12
                Behavior on y { SpringAnimation { spring: Theme.springSheet; damping: Theme.dampSheet } }
            }
            Behavior on opacity { NumberAnimation { duration: win.animShown ? Theme.durEnter : Theme.durExit; easing.type: win.animShown ? Easing.OutQuint : Easing.InCubic } }
            Behavior on scale { SpringAnimation { spring: Theme.springSheet; damping: Theme.dampSheet } }
            Behavior on height { SpringAnimation { spring: Theme.springSheet; damping: Theme.dampSheet } }

            MouseArea { anchors.fill: parent }

            ColumnLayout {
                id: panelCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 14
                spacing: 10

                // 1. 2x2 macOS Bento Connectivity & Focus Grid
                GridLayout {
                    Layout.fillWidth: true
                    columns: 2
                    rowSpacing: 8
                    columnSpacing: 8

                    // Wi-Fi Tile
                    Rectangle {
                        Layout.fillWidth: true
                        height: 56
                        radius: 13
                        color: wifiCardMa.containsMouse ? Theme.cardHover : Theme.cardBg
                        border.width: 1
                        border.color: Control.wifiEnabled ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.36) : Theme.border
                        scale: wifiCardMa.pressed ? 0.96 : 1.0
                        Behavior on scale { SpringAnimation { spring: Theme.springSnappy; damping: Theme.dampSnappy } }
                        Behavior on color { ColorAnimation { duration: Theme.durMicro } }

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 10

                            Rectangle {
                                width: 32; height: 32; radius: 16
                                color: Control.wifiEnabled ? Theme.accent : Theme.inputBg
                                Behavior on color { ColorAnimation { duration: Theme.durEnter } }
                                Image {
                                    anchors.centerIn: parent
                                    width: 15; height: 15; sourceSize: Qt.size(30, 30)
                                    source: "image://icon/" + (Control.wifiEnabled ? "wifi" : "wifi-off") + "/" + Theme.hex(Control.wifiEnabled ? Theme.accentFg : Theme.sub)
                                }
                                MouseArea { anchors.fill: parent; onClicked: Control.toggleWifi() }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1
                                Text { text: "Wi-Fi"; color: Theme.fg; font.family: "Inter"; font.pixelSize: 12; font.weight: Font.DemiBold }
                                Text {
                                    text: Control.wifiEnabled ? (Telemetry.wifiConnected && Telemetry.wifiSsid.length > 0 ? Telemetry.wifiSsid : "On") : "Off"
                                    color: Theme.sub; font.family: "Inter"; font.pixelSize: 11; elide: Text.ElideRight; Layout.fillWidth: true
                                }
                            }
                        }

                        MouseArea {
                            id: wifiCardMa
                            anchors.fill: parent
                            anchors.leftMargin: 44
                            hoverEnabled: true
                            onClicked: {
                                win.closePanel()
                                Telemetry.launchDetached("/usr/local/bin/refraction-wifi", [])
                            }
                        }
                    }

                    // Bluetooth Tile
                    Rectangle {
                        Layout.fillWidth: true
                        height: 56
                        radius: 13
                        color: btCardMa.containsMouse ? Theme.cardHover : Theme.cardBg
                        border.width: 1
                        border.color: Control.bluetoothEnabled ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.36) : Theme.border
                        scale: btCardMa.pressed ? 0.96 : 1.0
                        Behavior on scale { SpringAnimation { spring: Theme.springSnappy; damping: Theme.dampSnappy } }
                        Behavior on color { ColorAnimation { duration: Theme.durMicro } }

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 10

                            Rectangle {
                                width: 32; height: 32; radius: 16
                                color: Control.bluetoothEnabled ? Theme.accent : Theme.inputBg
                                Behavior on color { ColorAnimation { duration: Theme.durEnter } }
                                Image {
                                    anchors.centerIn: parent
                                    width: 15; height: 15; sourceSize: Qt.size(30, 30)
                                    source: "image://icon/bluetooth/" + Theme.hex(Control.bluetoothEnabled ? Theme.accentFg : Theme.sub)
                                }
                                MouseArea { anchors.fill: parent; onClicked: Control.toggleBluetooth() }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1
                                Text { text: "Bluetooth"; color: Theme.fg; font.family: "Inter"; font.pixelSize: 12; font.weight: Font.DemiBold }
                                Text { text: Control.bluetoothEnabled ? "On" : "Off"; color: Theme.sub; font.family: "Inter"; font.pixelSize: 11 }
                            }
                        }

                        MouseArea {
                            id: btCardMa
                            anchors.fill: parent
                            anchors.leftMargin: 44
                            hoverEnabled: true
                            onClicked: {
                                win.closePanel()
                                Telemetry.launchDetached("/usr/local/bin/refraction-bluetooth", [])
                            }
                        }
                    }

                    // Night Shift Tile
                    Rectangle {
                        Layout.fillWidth: true
                        height: 56
                        radius: 13
                        color: nlMa.containsMouse ? Theme.cardHover : Theme.cardBg
                        border.width: 1
                        border.color: Control.nightLight ? Qt.rgba(0.96, 0.72, 0.22, 0.45) : Theme.border
                        scale: nlMa.pressed ? 0.96 : 1.0
                        Behavior on scale { SpringAnimation { spring: Theme.springSnappy; damping: Theme.dampSnappy } }
                        Behavior on color { ColorAnimation { duration: Theme.durMicro } }

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 10

                            Rectangle {
                                width: 32; height: 32; radius: 16
                                color: Control.nightLight ? "#f5b838" : Theme.inputBg
                                Behavior on color { ColorAnimation { duration: Theme.durEnter } }
                                Image {
                                    anchors.centerIn: parent
                                    width: 15; height: 15; sourceSize: Qt.size(30, 30)
                                    source: "image://icon/moon/" + Theme.hex(Control.nightLight ? "#14181f" : Theme.sub)
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1
                                Text { text: "Night Shift"; color: Theme.fg; font.family: "Inter"; font.pixelSize: 12; font.weight: Font.DemiBold }
                                Text { text: Control.nightLight ? "Warm" : "Off"; color: Theme.sub; font.family: "Inter"; font.pixelSize: 11 }
                            }
                        }

                        MouseArea { id: nlMa; anchors.fill: parent; hoverEnabled: true; onClicked: Control.toggleNightLight() }
                    }

                    // Focus DND Tile
                    Rectangle {
                        Layout.fillWidth: true
                        height: 56
                        radius: 13
                        color: dndMa.containsMouse ? Theme.cardHover : Theme.cardBg
                        border.width: 1
                        border.color: Control.dnd ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.42) : Theme.border
                        scale: dndMa.pressed ? 0.96 : 1.0
                        Behavior on scale { SpringAnimation { spring: Theme.springSnappy; damping: Theme.dampSnappy } }
                        Behavior on color { ColorAnimation { duration: Theme.durMicro } }

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 10

                            Rectangle {
                                width: 32; height: 32; radius: 16
                                color: Control.dnd ? Theme.accent : Theme.inputBg
                                Behavior on color { ColorAnimation { duration: Theme.durEnter } }
                                Image {
                                    anchors.centerIn: parent
                                    width: 15; height: 15; sourceSize: Qt.size(30, 30)
                                    source: "image://icon/bell-off/" + Theme.hex(Control.dnd ? Theme.accentFg : Theme.sub)
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1
                                Text { text: "Focus DND"; color: Theme.fg; font.family: "Inter"; font.pixelSize: 12; font.weight: Font.DemiBold }
                                Text { text: Control.dnd ? "Silenced" : "Off"; color: Theme.sub; font.family: "Inter"; font.pixelSize: 11 }
                            }
                        }

                        MouseArea { id: dndMa; anchors.fill: parent; hoverEnabled: true; onClicked: Control.toggleDnd() }
                    }
                }

                // 2. Quick Study Action Row (Keep Awake + One-Click Dark/Light + Snip)
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Rectangle {
                        Layout.fillWidth: true
                        height: 36
                        radius: 11
                        color: Telemetry.caffeine ? Qt.rgba(0.96, 0.72, 0.22, 0.22) : (cafMa.containsMouse ? Theme.cardHover : Theme.cardBg)
                        border.width: 1
                        border.color: Telemetry.caffeine ? "#f5b838" : Theme.border
                        scale: cafMa.pressed ? 0.96 : 1.0
                        Behavior on scale { SpringAnimation { spring: Theme.springSnappy; damping: Theme.dampSnappy } }

                        Row {
                            anchors.centerIn: parent
                            spacing: 6
                            Image { width: 13; height: 13; sourceSize: Qt.size(26, 26); anchors.verticalCenter: parent.verticalCenter; source: "image://icon/coffee/" + Theme.hex(Telemetry.caffeine ? "#f5b838" : Theme.fg) }
                            Text { anchors.verticalCenter: parent.verticalCenter; text: Telemetry.caffeine ? "Awake" : "Keep Awake"; color: Theme.fg; font.family: "Inter"; font.pixelSize: 11; font.weight: Font.Medium }
                        }
                        MouseArea { id: cafMa; anchors.fill: parent; hoverEnabled: true; onClicked: Telemetry.toggleCaffeine() }
                    }

                    // One-Click Dark / Warm Paper Light Mode Toggle
                    Rectangle {
                        Layout.fillWidth: true
                        height: 36
                        radius: 11
                        color: appMa.containsMouse ? Theme.cardHover : Theme.cardBg
                        border.width: 1
                        border.color: Theme.border
                        scale: appMa.pressed ? 0.96 : 1.0
                        Behavior on scale { SpringAnimation { spring: Theme.springSnappy; damping: Theme.dampSnappy } }

                        Row {
                            anchors.centerIn: parent
                            spacing: 6
                            Image { width: 13; height: 13; sourceSize: Qt.size(26, 26); anchors.verticalCenter: parent.verticalCenter; source: "image://icon/" + (Theme.isLight ? "sun" : "moon") + "/" + Theme.hex(Theme.accent) }
                            Text { anchors.verticalCenter: parent.verticalCenter; text: Theme.isLight ? "Light" : "Dark"; color: Theme.fg; font.family: "Inter"; font.pixelSize: 11; font.weight: Font.Medium }
                        }
                        MouseArea { id: appMa; anchors.fill: parent; hoverEnabled: true; onClicked: Control.toggleAppearance() }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        height: 36
                        radius: 11
                        color: snipMa.containsMouse ? Theme.cardHover : Theme.cardBg
                        border.width: 1
                        border.color: Theme.border
                        scale: snipMa.pressed ? 0.96 : 1.0
                        Behavior on scale { SpringAnimation { spring: Theme.springSnappy; damping: Theme.dampSnappy } }

                        Row {
                            anchors.centerIn: parent
                            spacing: 6
                            Image { width: 13; height: 13; sourceSize: Qt.size(26, 26); anchors.verticalCenter: parent.verticalCenter; source: "image://icon/camera/" + Theme.hex(Theme.fg) }
                            Text { anchors.verticalCenter: parent.verticalCenter; text: "Snip"; color: Theme.fg; font.family: "Inter"; font.pixelSize: 11; font.weight: Font.Medium }
                        }
                        MouseArea {
                            id: snipMa; anchors.fill: parent; hoverEnabled: true
                            onClicked: {
                                win.closePanel()
                                Telemetry.launchDetached("bash", ["-c", "sleep 0.22 && /usr/local/bin/refraction-screenshot area"])
                            }
                        }
                    }
                }

                // 3. macOS 26px Capsule Display Brightness Slider
                Rectangle {
                    visible: Control.hasBrightness
                    Layout.fillWidth: true
                    height: 62
                    radius: 13
                    color: Theme.cardBg
                    border.width: 1
                    border.color: Theme.border

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            Text { text: "Display"; color: Theme.fg; font.family: "Inter"; font.pixelSize: 11; font.weight: Font.DemiBold; Layout.fillWidth: true }
                            Text { text: Control.brightness + "%"; color: Theme.sub; font.family: "Inter"; font.pixelSize: 11; font.features: ({ "tnum": 1 }) }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            height: 26
                            radius: 13
                            color: Theme.inputBg
                            border.width: 1
                            border.color: Theme.border
                            clip: true

                            Rectangle {
                                width: Math.max(26, parent.width * (Control.brightness / 100.0))
                                height: parent.height
                                radius: 13
                                color: Theme.isLight ? Theme.accent : Qt.rgba(0.94, 0.96, 0.99, 0.92)
                                Behavior on width { NumberAnimation { duration: brMouse.pressed ? 30 : Theme.durMicro; easing.type: Easing.OutCubic } }

                                Rectangle {
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.rightMargin: 2
                                    width: 22; height: 22; radius: 11
                                    color: "#ffffff"
                                    border.width: 1
                                    border.color: Qt.rgba(0, 0, 0, 0.14)
                                }
                            }

                            Image {
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: 7
                                width: 12; height: 12; sourceSize: Qt.size(24, 24)
                                source: "image://icon/brightness/" + (Theme.isLight ? "ffffff" : "131922")
                            }

                            MouseArea {
                                id: brMouse
                                anchors.fill: parent
                                function applyX(mx) { Control.setBrightness(Math.round(Math.max(5, Math.min(100, (mx / width) * 100)))) }
                                onPressed: (mouse) => applyX(mouse.x)
                                onPositionChanged: (mouse) => { if (pressed) applyX(mouse.x) }
                            }
                        }
                    }
                }

                // 4. macOS 26px Sound Capsule Slider + Inline Accordion Output Switcher
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: soundCol.implicitHeight + 20
                    radius: 13
                    color: Theme.cardBg
                    border.width: 1
                    border.color: Theme.border
                    clip: true
                    Behavior on implicitHeight { SpringAnimation { spring: Theme.springSheet; damping: Theme.dampSheet } }

                    ColumnLayout {
                        id: soundCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 10
                        spacing: 7

                        RowLayout {
                            Layout.fillWidth: true
                            Text { text: "Sound"; color: Theme.fg; font.family: "Inter"; font.pixelSize: 11; font.weight: Font.DemiBold; Layout.fillWidth: true }
                            Text { text: Audio.muted ? "Muted" : (Audio.volume + "%"); color: Theme.sub; font.family: "Inter"; font.pixelSize: 11; font.features: ({ "tnum": 1 }) }

                            Rectangle {
                                width: 52; height: 18; radius: 9
                                color: win.outputExpanded ? Theme.cardHover : (outMa.containsMouse ? Theme.cardHover : Theme.inputBg)
                                border.width: win.outputExpanded ? 1 : 0
                                border.color: Theme.accent
                                Text { anchors.centerIn: parent; text: "Output"; color: Theme.accent; font.family: "Inter"; font.pixelSize: 10; font.weight: Font.DemiBold }
                                MouseArea {
                                    id: outMa; anchors.fill: parent; hoverEnabled: true
                                    onClicked: win.outputExpanded = !win.outputExpanded
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            height: 26
                            radius: 13
                            color: Theme.inputBg
                            border.width: 1
                            border.color: Theme.border
                            clip: true

                            Rectangle {
                                width: Audio.muted ? 26 : Math.max(26, parent.width * (Audio.volume / 100.0))
                                height: parent.height
                                radius: 13
                                color: Audio.muted ? Theme.sub : (Theme.isLight ? Theme.accent : Qt.rgba(0.94, 0.96, 0.99, 0.92))
                                Behavior on width { NumberAnimation { duration: volMouse.pressed ? 30 : Theme.durMicro; easing.type: Easing.OutCubic } }

                                Rectangle {
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.rightMargin: 2
                                    width: 22; height: 22; radius: 11
                                    color: "#ffffff"
                                    border.width: 1
                                    border.color: Qt.rgba(0, 0, 0, 0.14)
                                }
                            }

                            Image {
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: 7
                                width: 12; height: 12; sourceSize: Qt.size(24, 24)
                                source: "image://icon/" + ((Audio.muted || Audio.volume <= 0) ? "vol-mute" : "vol-high") + "/" + (Theme.isLight ? "ffffff" : "131922")
                            }

                            MouseArea {
                                id: volMouse
                                anchors.fill: parent
                                function applyX(mx) { Audio.setVolume(Math.round(Math.max(0, Math.min(100, (mx / width) * 100)))) }
                                onPressed: (mouse) => {
                                    if (mouse.x < 26) Audio.toggleMute()
                                    else applyX(mouse.x)
                                }
                                onPositionChanged: (mouse) => { if (pressed && mouse.x >= 22) applyX(mouse.x) }
                            }
                        }

                        // Inline Accordion PipeWire Sink List
                        ColumnLayout {
                            visible: win.outputExpanded
                            Layout.fillWidth: true
                            Layout.topMargin: 2
                            spacing: 4

                            Repeater {
                                model: Audio.sinks

                                Rectangle {
                                    required property var modelData
                                    Layout.fillWidth: true
                                    height: 30
                                    radius: 8
                                    color: modelData.active ? Theme.cardHover : (skMa.containsMouse ? Theme.inputBg : "transparent")
                                    border.width: modelData.active ? 1 : 0
                                    border.color: Theme.accent

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 8
                                        anchors.rightMargin: 8
                                        spacing: 7
                                        Rectangle {
                                            width: 6; height: 6; radius: 3
                                            color: modelData.active ? Theme.accent : "transparent"
                                            border.width: modelData.active ? 0 : 1
                                            border.color: Theme.sub
                                        }
                                        Text {
                                            text: modelData.description
                                            color: Theme.fg
                                            font.family: "Inter"
                                            font.pixelSize: 11
                                            font.weight: modelData.active ? Font.DemiBold : Font.Normal
                                            elide: Text.ElideRight
                                            Layout.fillWidth: true
                                        }
                                    }

                                    MouseArea {
                                        id: skMa; anchors.fill: parent; hoverEnabled: true
                                        onClicked: Audio.setDefaultSink(modelData.name)
                                    }
                                }
                            }
                        }
                    }
                }

                // 5. Compact Now Playing Media Strip
                Rectangle {
                    visible: Telemetry.mediaTitle.length > 0
                    Layout.fillWidth: true
                    height: 42
                    radius: 12
                    color: Theme.cardBg
                    border.width: 1
                    border.color: Theme.border

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 10
                        spacing: 8

                        Text {
                            text: Telemetry.mediaTitle
                            color: Theme.fg; font.family: "Inter"; font.pixelSize: 12; font.weight: Font.Medium
                            elide: Text.ElideRight; Layout.fillWidth: true
                        }

                        Rectangle {
                            width: 26; height: 26; radius: 13
                            color: mpMa.containsMouse ? Theme.cardHover : Theme.inputBg
                            Image { anchors.centerIn: parent; width: 12; height: 12; sourceSize: Qt.size(24, 24); source: "image://icon/" + (Telemetry.mediaPlaying ? "pause" : "play") + "/" + Theme.hex(Theme.accent) }
                            MouseArea { id: mpMa; anchors.fill: parent; hoverEnabled: true; onClicked: Telemetry.mediaPlayPause() }
                        }

                        Rectangle {
                            width: 26; height: 26; radius: 13
                            color: mnMa.containsMouse ? Theme.cardHover : Theme.inputBg
                            Image { anchors.centerIn: parent; width: 12; height: 12; sourceSize: Qt.size(24, 24); source: "image://icon/chevron-right/" + Theme.hex(Theme.fg) }
                            MouseArea { id: mnMa; anchors.fill: parent; hoverEnabled: true; onClicked: Telemetry.mediaNext() }
                        }
                    }
                }

                // 6. Compact Notifications Section (bounded height so panel never crowds the Dock)
                Rectangle { Layout.fillWidth: true; height: 1; color: Theme.border }

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        text: Notifs.count > 0 ? ("Notifications (" + Notifs.count + ")") : "Notifications"
                        color: Theme.sub; font.family: "Inter"; font.pixelSize: 11; font.weight: Font.DemiBold
                        Layout.fillWidth: true
                    }
                    Rectangle {
                        visible: Notifs.count > 0
                        width: 44; height: 20; radius: 10
                        color: clrMa.containsMouse ? Theme.cardHover : "transparent"
                        Text { anchors.centerIn: parent; text: "Clear"; color: clrMa.containsMouse ? Theme.accent : Theme.sub; font.family: "Inter"; font.pixelSize: 11 }
                        MouseArea { id: clrMa; anchors.fill: parent; hoverEnabled: true; onClicked: Notifs.clearAll() }
                    }
                }

                Text {
                    visible: Notifs.count === 0
                    text: "All caught up"
                    color: Theme.ter
                    font.family: "Inter"
                    font.pixelSize: 12
                    Layout.alignment: Qt.AlignHCenter
                }

                ListView {
                    visible: Notifs.count > 0
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.min(112, contentHeight)
                    clip: true
                    spacing: 5
                    model: Notifs.items

                    delegate: Rectangle {
                        required property var modelData
                        width: ListView.view.width
                        height: nCol.implicitHeight + 12
                        radius: 10
                        color: Theme.cardBg
                        border.width: 1
                        border.color: Theme.border

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 7
                            spacing: 6

                            ColumnLayout {
                                id: nCol
                                Layout.fillWidth: true
                                spacing: 1
                                RowLayout {
                                    Layout.fillWidth: true
                                    Text { text: modelData.summary; color: Theme.fg; font.family: "Inter"; font.pixelSize: 12; font.weight: Font.DemiBold; elide: Text.ElideRight; Layout.fillWidth: true }
                                    Text { text: modelData.time; color: Theme.ter; font.family: "Inter"; font.pixelSize: 10; font.features: ({ "tnum": 1 }) }
                                }
                                Text {
                                    visible: modelData.body.length > 0
                                    text: modelData.body; color: Theme.sub; font.family: "Inter"; font.pixelSize: 11
                                    elide: Text.ElideRight; maximumLineCount: 1; Layout.fillWidth: true
                                }
                            }

                            Rectangle {
                                width: 18; height: 18; radius: 9
                                Layout.alignment: Qt.AlignTop
                                color: ndMa.containsMouse ? Theme.cardHover : "transparent"
                                Image { anchors.centerIn: parent; width: 10; height: 10; sourceSize: Qt.size(20, 20); source: "image://icon/close/" + Theme.hex(Theme.sub) }
                                MouseArea { id: ndMa; anchors.fill: parent; hoverEnabled: true; onClicked: Notifs.dismiss(modelData.id) }
                            }
                        }
                    }
                }

                // 7. Utility Footer
                Rectangle { Layout.fillWidth: true; height: 1; color: Theme.border }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Repeater {
                        model: [
                            { icon: "palette", label: "Studio", act: "studio", danger: false },
                            { icon: "refresh", label: "Updates", act: "updates", danger: false },
                            { icon: "lock", label: "Lock", act: "lock", danger: false },
                            { icon: "power", label: "Power", act: "power", danger: true }
                        ]

                        Rectangle {
                            required property var modelData
                            Layout.fillWidth: true
                            height: 32
                            radius: 10
                            color: ftMa.containsMouse
                                ? (modelData.danger ? Qt.rgba(0.86, 0.20, 0.20, 0.28) : Theme.cardHover)
                                : Theme.cardBg
                            border.width: 1
                            border.color: (ftMa.containsMouse && modelData.danger) ? "#f87171" : Theme.border
                            scale: ftMa.pressed ? 0.95 : 1.0
                            Behavior on scale { SpringAnimation { spring: Theme.springSnappy; damping: Theme.dampSnappy } }

                            Row {
                                anchors.centerIn: parent
                                spacing: 5
                                Image {
                                    width: 12; height: 12; sourceSize: Qt.size(24, 24)
                                    anchors.verticalCenter: parent.verticalCenter
                                    source: "image://icon/" + modelData.icon + "/" + ((ftMa.containsMouse && modelData.danger) ? "fca5a5" : Theme.hex(Theme.fg))
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: modelData.label
                                    color: (ftMa.containsMouse && modelData.danger) ? "#fca5a5" : Theme.fg
                                    font.family: "Inter"; font.pixelSize: 11; font.weight: Font.Medium
                                }
                            }

                            MouseArea {
                                id: ftMa; anchors.fill: parent; hoverEnabled: true
                                onClicked: {
                                    win.closePanel()
                                    if (modelData.act === "studio") Telemetry.launchDetached("/usr/local/bin/refraction-studio", [])
                                    else if (modelData.act === "updates") Telemetry.launchDetached("/usr/local/bin/refraction-update", [])
                                    else if (modelData.act === "lock") Launcher.triggerLock()
                                    else if (modelData.act === "power") win.requestPowerOverlay()
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
