import QtQuick
import QtQuick.Window

Window {
    id: win
    width: 780
    height: 40
    minimumWidth: 780
    maximumWidth: 780
    minimumHeight: 40
    maximumHeight: 40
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
            // Wide 680px top-edge sensor makes summoning maximized window traffic lights effortless
            Layer.setInputRect(win, Math.round((win.width - 680) / 2), 0, 680, 4)
        } else {
            const pw = Math.max(220, Math.min(win.width, Math.ceil(pill.width) + 12))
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
        interval: 90
        onTriggered: win.debouncedBlocked = Wayfire.topBlocked
    }

    Timer {
        id: peekTimer
        interval: 1800
        onTriggered: win.peeking = false
    }

    Timer {
        id: hideMaskTimer
        interval: 210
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

        // macOS 27 Whisper-Thin 28px Liquid Glass Dynamic Island
        Rectangle {
            id: pill
            width: Math.min(win.width - 16, Math.max(220, Math.ceil(pillContent.implicitWidth + 14)))
            height: 28
            radius: 14
            clip: true
            anchors.horizontalCenter: parent.horizontalCenter
            y: win.wantShow ? 5 : -34
            opacity: win.wantShow ? 1.0 : 0.0
            scale: win.wantShow ? 1.0 : 0.96
            color: Theme.glassBg
            border.width: 1
            border.color: Theme.border

            onWidthChanged: {
                if (win.visible && win.wantShow) win.syncInputRegion()
            }

            Behavior on width { SpringAnimation { spring: 6.2; damping: 0.70; epsilon: 0.25 } }
            Behavior on y { SpringAnimation { spring: 5.8; damping: 0.74; epsilon: 0.25 } }
            Behavior on scale { SpringAnimation { spring: 6.2; damping: 0.72; epsilon: 0.002 } }
            Behavior on opacity {
                NumberAnimation {
                    duration: win.wantShow ? 175 : 130
                    easing.type: win.wantShow ? Easing.OutQuint : Easing.InCubic
                }
            }

            Rectangle {
                anchors.fill: parent
                anchors.margins: 1
                radius: Math.max(4, pill.radius - 1)
                gradient: Gradient {
                    GradientStop {
                        position: 0.0
                        color: Theme.isLight ? Qt.rgba(1.0, 1.0, 1.0, 0.42) : Qt.rgba(1.0, 1.0, 1.0, 0.14)
                    }
                    GradientStop { position: 0.48; color: Qt.rgba(1.0, 1.0, 1.0, 0.0) }
                }
            }

            Row {
                id: pillContent
                anchors.centerIn: parent
                spacing: 3

                // Active App Icon + macOS Group-Hover Traffic Lights (Yellow Min -> Green Max -> Red Close)
                Row {
                    visible: win.hasActiveWin
                    height: 22
                    spacing: 6
                    leftPadding: 5
                    rightPadding: 5

                    Image {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 14; height: 14
                        sourceSize: Qt.size(28, 28)
                        smooth: true
                        source: win.hasActiveWin ? ("image://appicon/" + Apps.encodeIcon(win.resolveActiveIcon())) : ""
                    }

                    Item {
                        id: trafficWrap
                        anchors.verticalCenter: parent.verticalCenter
                        width: trafficRow.implicitWidth
                        height: 18
                        readonly property bool groupHovered: btnMinMa.containsMouse || btnMaxMa.containsMouse || btnCloseMa.containsMouse

                        Row {
                            id: trafficRow
                            anchors.centerIn: parent
                            spacing: 5

                            Rectangle {
                                width: 11; height: 11; radius: 6
                                color: "#febc2e"
                                border.width: 1
                                border.color: Qt.rgba(0, 0, 0, 0.24)
                                scale: btnMinMa.pressed ? 0.86 : (btnMinMa.containsMouse ? 1.15 : 1.0)
                                Behavior on scale { SpringAnimation { spring: 6.4; damping: 0.46; epsilon: 0.002 } }
                                Text {
                                    anchors.centerIn: parent
                                    text: "−"
                                    color: Qt.rgba(0.18, 0.10, 0.0, 0.80)
                                    font.family: "Inter"
                                    font.pixelSize: 9
                                    font.weight: Font.Bold
                                    opacity: trafficWrap.groupHovered ? 1.0 : 0.0
                                    Behavior on opacity { NumberAnimation { duration: 100 } }
                                }
                                MouseArea {
                                    id: btnMinMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: {
                                        if (win.hasActiveWin) Wayfire.setMinimized(Wayfire.activeWindow.id, true)
                                    }
                                }
                            }

                            Rectangle {
                                width: 11; height: 11; radius: 6
                                color: "#28c840"
                                border.width: 1
                                border.color: Qt.rgba(0, 0, 0, 0.24)
                                scale: btnMaxMa.pressed ? 0.86 : (btnMaxMa.containsMouse ? 1.15 : 1.0)
                                Behavior on scale { SpringAnimation { spring: 6.4; damping: 0.46; epsilon: 0.002 } }
                                Text {
                                    anchors.centerIn: parent
                                    text: "+"
                                    color: Qt.rgba(0.0, 0.22, 0.04, 0.82)
                                    font.family: "Inter"
                                    font.pixelSize: 9
                                    font.weight: Font.Bold
                                    opacity: trafficWrap.groupHovered ? 1.0 : 0.0
                                    Behavior on opacity { NumberAnimation { duration: 100 } }
                                }
                                MouseArea {
                                    id: btnMaxMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: {
                                        if (!win.hasActiveWin) return
                                        if (typeof Wayfire.toggleMaximize === "function") {
                                            Wayfire.toggleMaximize(Wayfire.activeWindow.id)
                                        } else if (typeof Wayfire.toggleMaximizeActive === "function") {
                                            Wayfire.toggleMaximizeActive()
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                width: 11; height: 11; radius: 6
                                color: "#ff5f57"
                                border.width: 1
                                border.color: Qt.rgba(0, 0, 0, 0.24)
                                scale: btnCloseMa.pressed ? 0.86 : (btnCloseMa.containsMouse ? 1.15 : 1.0)
                                Behavior on scale { SpringAnimation { spring: 6.4; damping: 0.46; epsilon: 0.002 } }
                                Text {
                                    anchors.centerIn: parent
                                    text: "×"
                                    color: Qt.rgba(0.28, 0.02, 0.02, 0.82)
                                    font.family: "Inter"
                                    font.pixelSize: 9
                                    font.weight: Font.Bold
                                    opacity: trafficWrap.groupHovered ? 1.0 : 0.0
                                    Behavior on opacity { NumberAnimation { duration: 100 } }
                                }
                                MouseArea {
                                    id: btnCloseMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: {
                                        if (win.hasActiveWin) Wayfire.closeView(Wayfire.activeWindow.id)
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 1; height: 12
                        color: Theme.border
                    }
                }

                // MPRIS Media Pill
                Rectangle {
                    visible: Telemetry.mediaTitle.length > 0
                    height: 22
                    width: mediaRow.implicitWidth + 14
                    radius: 11
                    color: mediaMa.containsMouse
                           ? Theme.cardHover
                           : (Telemetry.mediaPlaying ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16) : "transparent")
                    Behavior on color { ColorAnimation { duration: 130 } }

                    Row {
                        id: mediaRow
                        anchors.centerIn: parent
                        spacing: 5
                        Image {
                            width: 11; height: 11
                            sourceSize: Qt.size(22, 22)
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
                    height: 22
                    width: 26
                    radius: 11
                    color: Telemetry.caffeine
                           ? Qt.rgba(0.96, 0.72, 0.22, cafMa.containsMouse ? 0.28 : 0.18)
                           : (cafMa.containsMouse ? Theme.cardBg : "transparent")
                    Behavior on color { ColorAnimation { duration: 130 } }

                    Image {
                        anchors.centerIn: parent
                        width: 13; height: 13
                        sourceSize: Qt.size(26, 26)
                        source: "image://icon/coffee/" + Theme.hex(Telemetry.caffeine ? win.warnAmber : Theme.fg)
                    }
                    MouseArea {
                        id: cafMa
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: Telemetry.toggleCaffeine()
                    }
                }

                // Wi-Fi
                Rectangle {
                    height: 22
                    width: wifiRow.implicitWidth + 14
                    radius: 11
                    color: wifiMa.containsMouse ? Theme.cardBg : "transparent"
                    Behavior on color { ColorAnimation { duration: 130 } }

                    Row {
                        id: wifiRow
                        anchors.centerIn: parent
                        spacing: 5
                        Image {
                            width: 13; height: 13
                            sourceSize: Qt.size(26, 26)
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
                    height: 22
                    width: volRow.implicitWidth + 14
                    radius: 11
                    color: win.flyoutOpen
                           ? Theme.cardHover
                           : (volMa.containsMouse ? Theme.cardBg : "transparent")
                    Behavior on color { ColorAnimation { duration: 130 } }

                    Row {
                        id: volRow
                        anchors.centerIn: parent
                        spacing: 4
                        Image {
                            width: 13; height: 13
                            sourceSize: Qt.size(26, 26)
                            anchors.verticalCenter: parent.verticalCenter
                            source: "image://icon/" + ((Audio.muted || Audio.volume <= 0) ? "vol-mute" : "vol-high") + "/" + Theme.hex(Audio.muted ? Theme.sub : Theme.fg)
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
                    height: 22
                    width: batRow.implicitWidth + 12
                    radius: 11
                    color: batMa.containsMouse ? Theme.cardBg : "transparent"
                    Behavior on color { ColorAnimation { duration: 130 } }

                    Row {
                        id: batRow
                        anchors.centerIn: parent
                        spacing: 4
                        Image {
                            width: 14; height: 14
                            sourceSize: Qt.size(28, 28)
                            anchors.verticalCenter: parent.verticalCenter
                            source: "image://icon/" + (Telemetry.batteryCharging ? "battery-charging" : "battery") + "/" + Theme.hex(win.batColor)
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
                        onClicked: win.toggleControlCenter()
                    }
                }

                // Clock + Control Center Trigger
                Rectangle {
                    height: 22
                    width: clkRow.implicitWidth + 14
                    radius: 11
                    color: win.controlOpen ? Theme.cardHover : (clkMa.containsMouse ? Theme.cardBg : "transparent")
                    Behavior on color { ColorAnimation { duration: 130 } }

                    Row {
                        id: clkRow
                        anchors.centerIn: parent
                        spacing: 6
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: Telemetry.clockText
                            color: Theme.fg
                            font.family: "Inter"
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }
                        Image {
                            width: 12; height: 12
                            sourceSize: Qt.size(24, 24)
                            anchors.verticalCenter: parent.verticalCenter
                            source: "image://icon/sliders/" + Theme.hex(win.controlOpen ? Theme.accent : Theme.fg)
                        }
                        Rectangle {
                            visible: Notifs.count > 0 && !Control.dnd
                            anchors.verticalCenter: parent.verticalCenter
                            width: 6; height: 6; radius: 3
                            color: Theme.accent
                        }
                    }
                    MouseArea {
                        id: clkMa
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: win.toggleControlCenter()
                    }
                }
            }
        }
    }
}
