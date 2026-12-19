import QtQuick
import QtQuick.Window

Window {
    id: win
    width: 780
    height: 48
    minimumWidth: 780
    maximumWidth: 780
    minimumHeight: 48
    maximumHeight: 48
    color: "transparent"
    flags: Qt.FramelessWindowHint
    visible: false

    property bool flyoutOpen: false
    property bool controlOpen: false
    signal toggleAudioFlyout()
    signal toggleControlCenter()

    property bool manualForceShow: false
    property bool debouncedBlocked: Wayfire.topBlocked
    property bool peeking: false

    readonly property bool hasActiveWin: Wayfire.activeWindow && Wayfire.activeWindow.id !== undefined && Wayfire.activeWindow.id >= 0
    readonly property bool wantShow: (!debouncedBlocked) || manualForceShow || islandHover.hovered || flyoutOpen || controlOpen || peeking

    readonly property color warnAmber: "#f5b838"
    readonly property color warnRed: "#f25252"
    readonly property color batColor: (!Telemetry.batteryCharging && Telemetry.batteryPercent <= 10)
        ? warnRed
        : ((!Telemetry.batteryCharging && Telemetry.batteryPercent <= 20) ? warnAmber : Theme.fg)

    function resolveActiveIcon() {
        if (!hasActiveWin) return ""
        const appId = (Wayfire.activeWindow.appId || "").toLowerCase()
        if (appId.indexOf("gemini") >= 0) return "/usr/share/refraction/icons/gemini.svg"
        if (appId.indexOf("brave") >= 0) return "/usr/share/refraction/icons/brave.png"
        if (appId.indexOf("edge") >= 0 || appId.indexOf("msedge") >= 0) return "/usr/share/refraction/icons/edge.png"
        if (appId.indexOf("sumatrapdf") >= 0 || appId.indexOf("evince") >= 0) return "/usr/share/refraction/icons/pdf.svg"
        if (appId.indexOf("vlc") >= 0) return "/usr/share/refraction/icons/video.svg"
        if (appId.indexOf("thunar") >= 0) return "/usr/share/refraction/icons/files.svg"
        if (appId.indexOf("studio") >= 0) return "/usr/share/refraction/icons/studio.svg"
        return appId
    }

    function syncInputRegion() {
        if (!win.visible) return
        if (!wantShow) {
            Layer.setInputRect(win, Math.round((win.width - 280) / 2), 0, 280, 4)
        } else {
            const pw = Math.max(240, Math.min(win.width, Math.ceil(pill.width) + 12))
            const px = Math.max(0, Math.round((win.width - pw) / 2))
            Layer.setInputRect(win, px, 0, pw, win.height)
        }
    }

    Component.onCompleted: {
        Layer.configure(win, "top", true, false, false, false, 0, 0, 0, 0, 0, "none", "refraction-topbar")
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
        interval: 200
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
            width: Math.min(win.width - 16, Math.max(240, Math.ceil(pillContent.implicitWidth + 18)))
            height: 34
            radius: 17
            anchors.horizontalCenter: parent.horizontalCenter
            y: win.wantShow ? 7 : -44
            opacity: win.wantShow ? 1.0 : 0.0
            color: Theme.glassBg
            border.width: 1
            border.color: Theme.border

            onWidthChanged: {
                if (win.visible && win.wantShow) win.syncInputRegion()
            }

            Behavior on y { SpringAnimation { spring: Theme.springSheet; damping: Theme.dampSheet } }
            Behavior on opacity { NumberAnimation { duration: win.wantShow ? Theme.durEnter : Theme.durExit; easing.type: win.wantShow ? Easing.OutQuint : Easing.InCubic } }

            Row {
                id: pillContent
                anchors.centerIn: parent
                spacing: 4

                // Active App Icon + Unified Windows-Sequence Traffic Lights (Minimize -> Maximize -> Close)
                Row {
                    visible: win.hasActiveWin
                    height: 26
                    spacing: 7
                    leftPadding: 6
                    rightPadding: 6

                    Image {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 15; height: 15
                        sourceSize: Qt.size(30, 30)
                        smooth: true
                        source: win.hasActiveWin ? ("image://appicon/" + Apps.encodeIcon(win.resolveActiveIcon())) : ""
                    }

                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6

                        // Minimize (Yellow)
                        Rectangle {
                            width: 11; height: 11; radius: 6
                            color: "#febc2e"
                            border.width: 1
                            border.color: Qt.rgba(0, 0, 0, 0.22)
                            scale: btnMinMa.pressed ? 0.88 : (btnMinMa.containsMouse ? 1.15 : 1.0)
                            Behavior on scale { SpringAnimation { spring: Theme.springSnappy; damping: Theme.dampSnappy } }
                            MouseArea { id: btnMinMa; anchors.fill: parent; hoverEnabled: true; onClicked: Wayfire.setMinimized(Wayfire.activeWindow.id, true) }
                        }

                        // Maximize / Restore (Green)
                        Rectangle {
                            width: 11; height: 11; radius: 6
                            color: "#28c840"
                            border.width: 1
                            border.color: Qt.rgba(0, 0, 0, 0.22)
                            scale: btnMaxMa.pressed ? 0.88 : (btnMaxMa.containsMouse ? 1.15 : 1.0)
                            Behavior on scale { SpringAnimation { spring: Theme.springSnappy; damping: Theme.dampSnappy } }
                            MouseArea { id: btnMaxMa; anchors.fill: parent; hoverEnabled: true; onClicked: Wayfire.toggleMaximizeView(Wayfire.activeWindow.id) }
                        }

                        // Close (Red)
                        Rectangle {
                            width: 11; height: 11; radius: 6
                            color: "#ff5f57"
                            border.width: 1
                            border.color: Qt.rgba(0, 0, 0, 0.22)
                            scale: btnCloseMa.pressed ? 0.88 : (btnCloseMa.containsMouse ? 1.15 : 1.0)
                            Behavior on scale { SpringAnimation { spring: Theme.springSnappy; damping: Theme.dampSnappy } }
                            MouseArea { id: btnCloseMa; anchors.fill: parent; hoverEnabled: true; onClicked: Wayfire.closeView(Wayfire.activeWindow.id) }
                        }
                    }

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 1; height: 14
                        color: Theme.border
                    }
                }

                // MPRIS Media Pill
                Rectangle {
                    visible: Telemetry.mediaTitle.length > 0
                    height: 26
                    width: mediaRow.implicitWidth + 16
                    radius: 13
                    color: mediaMa.containsMouse
                        ? Theme.cardHover
                        : (Telemetry.mediaPlaying ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16) : "transparent")
                    Behavior on color { ColorAnimation { duration: Theme.durMicro } }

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

                // Caffeine
                Rectangle {
                    height: 26
                    width: 30
                    radius: 13
                    color: Telemetry.caffeine
                        ? Qt.rgba(0.96, 0.72, 0.22, cafMa.containsMouse ? 0.28 : 0.18)
                        : (cafMa.containsMouse ? Theme.cardBg : "transparent")
                    Behavior on color { ColorAnimation { duration: Theme.durMicro } }

                    Image {
                        anchors.centerIn: parent
                        width: 14; height: 14
                        sourceSize: Qt.size(28, 28)
                        source: "image://icon/coffee/" + Theme.hex(Telemetry.caffeine ? win.warnAmber : Theme.sub)
                    }

                    MouseArea { id: cafMa; anchors.fill: parent; hoverEnabled: true; onClicked: Telemetry.toggleCaffeine() }
                }

                // Wi-Fi
                Rectangle {
                    height: 26
                    width: wifiRow.implicitWidth + 16
                    radius: 13
                    color: wifiMa.containsMouse ? Theme.cardBg : "transparent"
                    Behavior on color { ColorAnimation { duration: Theme.durMicro } }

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

                // Volume + Output Switcher
                Rectangle {
                    height: 26
                    width: volRow.implicitWidth + 16
                    radius: 13
                    color: win.flyoutOpen
                        ? Theme.cardHover
                        : (volMa.containsMouse ? Theme.cardBg : "transparent")
                    Behavior on color { ColorAnimation { duration: Theme.durMicro } }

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

                // Battery
                Rectangle {
                    visible: Telemetry.hasBattery
                    height: 26
                    width: batRow.implicitWidth + 14
                    radius: 13
                    color: batMa.containsMouse ? Theme.cardBg : "transparent"
                    Behavior on color { ColorAnimation { duration: Theme.durMicro } }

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

                    MouseArea { id: batMa; anchors.fill: parent; hoverEnabled: true; onClicked: win.toggleControlCenter() }
                }

                // Clock + Native Control Center Trigger
                Rectangle {
                    height: 26
                    width: clkRow.implicitWidth + 16
                    radius: 13
                    color: win.controlOpen ? Theme.cardHover : (clkMa.containsMouse ? Theme.cardBg : "transparent")
                    Behavior on color { ColorAnimation { duration: Theme.durMicro } }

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
                            source: "image://icon/sliders/" + Theme.hex(win.controlOpen ? Theme.accent : Theme.sub)
                        }
                        Rectangle {
                            visible: Notifs.count > 0 && !Control.dnd
                            anchors.verticalCenter: parent.verticalCenter
                            width: 6; height: 6; radius: 3
                            color: Theme.accent
                        }
                    }

                    MouseArea { id: clkMa; anchors.fill: parent; hoverEnabled: true; onClicked: win.toggleControlCenter() }
                }
            }
        }
    }
}
