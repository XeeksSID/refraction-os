import QtQuick
import QtQuick.Window

Window {
    id: win
    height: 48
    width: Math.max(280, Math.ceil(pillContent.implicitWidth + 24) + 24)
    color: "transparent"
    flags: Qt.FramelessWindowHint
    visible: true

    property bool flyoutOpen: false
    signal toggleAudioFlyout()

    property bool manualForceShow: false
    property bool debouncedBlocked: Wayfire.topBlocked
    property bool peeking: false

    readonly property bool wantShow: (!debouncedBlocked) || manualForceShow || islandHover.hovered || flyoutOpen || peeking

    readonly property color warnAmber: "#f5b838"
    readonly property color warnRed: "#f25252"
    readonly property color batColor: (!Telemetry.batteryCharging && Telemetry.batteryPercent <= 10)
        ? warnRed
        : ((!Telemetry.batteryCharging && Telemetry.batteryPercent <= 20) ? warnAmber : Theme.fg)

    function syncInputRegion() {
        if (!wantShow) {
            const tw = Math.min(win.width, 260)
            const tx = Math.max(0, Math.round((win.width - tw) / 2))
            Layer.setInputRect(win, tx, 0, tw, 4)
        } else {
            Layer.clearInputMask(win)
        }
    }

    Component.onCompleted: {
        Layer.configure(win, "top", true, false, false, false, 0, 0, 0, 0, 0, "none", "refraction-topbar")
        syncInputRegion()
    }

    onWidthChanged: {
        if (!wantShow) syncInputRegion()
    }

    onWantShowChanged: {
        if (wantShow) {
            hideMaskTimer.stop()
            Layer.clearInputMask(win)
        } else {
            hideMaskTimer.restart()
        }
    }

    // 140ms hysteresis prevents strobing while dragging floating windows near the top edge
    Connections {
        target: Wayfire
        function onStateChanged() {
            if (Wayfire.topBlocked !== win.debouncedBlocked) {
                blockDebounce.restart()
            }
        }
    }

    Timer {
        id: blockDebounce
        interval: 140
        onTriggered: win.debouncedBlocked = Wayfire.topBlocked
    }

    Timer {
        id: peekTimer
        interval: 2500
        onTriggered: win.peeking = false
    }

    Timer {
        id: hideMaskTimer
        interval: 220
        onTriggered: win.syncInputRegion()
    }

    Connections {
        target: ShellIpc
        function onCommandReceived(cmd) {
            if (cmd === "toggle-topbar") {
                win.manualForceShow = !win.manualForceShow
            }
        }
    }

    Item {
        anchors.fill: parent

        HoverHandler {
            id: islandHover
            onHoveredChanged: {
                if (hovered) {
                    win.peeking = true
                    peekTimer.restart()
                } else if (win.debouncedBlocked) {
                    peekTimer.restart()
                }
            }
        }

        Rectangle {
            id: pill
            width: Math.ceil(pillContent.implicitWidth + 16)
            height: 34
            radius: 17
            anchors.horizontalCenter: parent.horizontalCenter
            y: win.wantShow ? 7 : -44
            opacity: win.wantShow ? 1.0 : 0.0
            color: Theme.glassBg
            border.width: 1
            border.color: Theme.border

            Behavior on y { SpringAnimation { spring: 5.2; damping: 0.44 } }
            Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

            Row {
                id: pillContent
                anchors.centerIn: parent
                spacing: 4

                // 1. MPRIS Media Pill
                Rectangle {
                    visible: Telemetry.mediaTitle.length > 0
                    height: 26
                    width: mediaRow.implicitWidth + 16
                    radius: 13
                    color: mediaMa.containsMouse
                        ? Theme.cardHover
                        : (Telemetry.mediaPlaying ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16) : "transparent")
                    Behavior on color { ColorAnimation { duration: 120 } }

                    Row {
                        id: mediaRow
                        anchors.centerIn: parent
                        spacing: 6
                        Image {
                            width: 12; height: 12
                            sourceSize: Qt.size(24, 24)
                            anchors.verticalCenter: parent.verticalCenter
                            source: "image://icon/" + (Telemetry.mediaPlaying ? "pause" : "play") + "/" + Theme.hex(Theme.accent)
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: Telemetry.mediaTitle
                            color: Theme.fg
                            font.family: "Inter"
                            font.pixelSize: 12
                            font.weight: Font.Medium
                        }
                    }

                    MouseArea {
                        id: mediaMa
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: (mouse) => {
                            if (mouse.button === Qt.RightButton) Telemetry.mediaNext()
                            else Telemetry.mediaPlayPause()
                        }
                    }
                }

                // 2. Caffeine / Study Keep-Awake Toggle
                Rectangle {
                    height: 26
                    width: 30
                    radius: 13
                    color: Telemetry.caffeine
                        ? Qt.rgba(0.96, 0.72, 0.22, cafMa.containsMouse ? 0.28 : 0.18)
                        : (cafMa.containsMouse ? Theme.cardBg : "transparent")
                    Behavior on color { ColorAnimation { duration: 120 } }

                    Image {
                        anchors.centerIn: parent
                        width: 14; height: 14
                        sourceSize: Qt.size(28, 28)
                        source: "image://icon/coffee/" + Theme.hex(Telemetry.caffeine ? win.warnAmber : Theme.sub)
                    }

                    MouseArea {
                        id: cafMa
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: Telemetry.toggleCaffeine()
                    }
                }

                // 3. Wi-Fi Status Pill
                Rectangle {
                    height: 26
                    width: wifiRow.implicitWidth + 16
                    radius: 13
                    color: wifiMa.containsMouse ? Theme.cardBg : "transparent"
                    Behavior on color { ColorAnimation { duration: 120 } }

                    Row {
                        id: wifiRow
                        anchors.centerIn: parent
                        spacing: 6
                        Image {
                            width: 14; height: 14
                            sourceSize: Qt.size(28, 28)
                            anchors.verticalCenter: parent.verticalCenter
                            source: "image://icon/" + (Telemetry.wifiConnected ? "wifi" : "wifi-off") + "/" + Theme.hex(Telemetry.wifiConnected ? Theme.fg : Theme.sub)
                        }
                        Text {
                            visible: Telemetry.wifiConnected && Telemetry.wifiSsid.length > 0
                            anchors.verticalCenter: parent.verticalCenter
                            text: Telemetry.wifiSsid
                            color: Theme.fg
                            font.family: "Inter"
                            font.pixelSize: 12
                            font.weight: Font.Medium
                        }
                    }

                    MouseArea {
                        id: wifiMa
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: Telemetry.launchDetached("/usr/local/bin/refraction-wifi", [])
                    }
                }

                // 4. Native PipeWire Volume + Output Switcher Pill
                Rectangle {
                    height: 26
                    width: volRow.implicitWidth + 16
                    radius: 13
                    color: win.flyoutOpen
                        ? Theme.cardHover
                        : (volMa.containsMouse ? Theme.cardBg : "transparent")
                    Behavior on color { ColorAnimation { duration: 120 } }

                    Row {
                        id: volRow
                        anchors.centerIn: parent
                        spacing: 5
                        Image {
                            width: 14; height: 14
                            sourceSize: Qt.size(28, 28)
                            anchors.verticalCenter: parent.verticalCenter
                            source: "image://icon/" + ((Audio.muted || Audio.volume <= 0) ? "vol-mute" : (Audio.volume < 45 ? "vol-low" : "vol-high")) + "/" + Theme.hex(Audio.muted ? Theme.sub : Theme.fg)
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: Audio.muted ? "Mute" : (Audio.volume + "%")
                            color: Audio.muted ? Theme.sub : Theme.fg
                            font.family: "Inter"
                            font.pixelSize: 12
                            font.weight: Font.Medium
                        }
                    }

                    MouseArea {
                        id: volMa
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: (mouse) => {
                            if (mouse.button === Qt.RightButton) Audio.toggleMute()
                            else win.toggleAudioFlyout()
                        }
                        onWheel: (wheel) => {
                            if (wheel.angleDelta.y > 0) Audio.adjustVolume(5)
                            else if (wheel.angleDelta.y < 0) Audio.adjustVolume(-5)
                        }
                    }
                }

                // 5. Battery Pill (zero-fork sysfs)
                Rectangle {
                    visible: Telemetry.hasBattery
                    height: 26
                    width: batRow.implicitWidth + 14
                    radius: 13
                    color: batMa.containsMouse ? Theme.cardBg : "transparent"
                    Behavior on color { ColorAnimation { duration: 120 } }

                    Row {
                        id: batRow
                        anchors.centerIn: parent
                        spacing: 5
                        Image {
                            width: 15; height: 15
                            sourceSize: Qt.size(30, 30)
                            anchors.verticalCenter: parent.verticalCenter
                            source: "image://icon/" + (Telemetry.batteryCharging ? "battery-charging" : "battery") + "/" + Theme.hex(Telemetry.batteryCharging ? Theme.accent : win.batColor)
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: Telemetry.batteryPercent + "%"
                            color: win.batColor
                            font.family: "Inter"
                            font.pixelSize: 12
                            font.weight: Font.Medium
                        }
                    }

                    MouseArea {
                        id: batMa
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: Telemetry.launchDetached("swaync-client", ["-t", "-sw"])
                    }
                }

                // 6. Clock + Control Center Trigger
                Rectangle {
                    height: 26
                    width: clkRow.implicitWidth + 16
                    radius: 13
                    color: clkMa.containsMouse ? Theme.cardBg : "transparent"
                    Behavior on color { ColorAnimation { duration: 120 } }

                    Row {
                        id: clkRow
                        anchors.centerIn: parent
                        spacing: 7
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: Telemetry.clockText
                            color: Theme.fg
                            font.family: "Inter"
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }
                        Image {
                            width: 13; height: 13
                            sourceSize: Qt.size(26, 26)
                            anchors.verticalCenter: parent.verticalCenter
                            source: "image://icon/sliders/" + Theme.hex(Theme.sub)
                        }
                    }

                    MouseArea {
                        id: clkMa
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: Telemetry.launchDetached("swaync-client", ["-t", "-sw"])
                    }
                }
            }
        }
    }
}
