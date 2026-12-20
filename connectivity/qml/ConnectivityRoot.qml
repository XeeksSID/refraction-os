import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window

Window {
    id: win
    color: "transparent"
    flags: Qt.FramelessWindowHint
    visible: false

    property bool shown: false
    property string expandedSsid: ""
    property bool showProps: false
    property bool showHiddenForm: false
    property bool showKnownTab: false
    property bool showPwChars: false
    property bool connectAutoCheck: true
    property string expandedBtPath: ""

    function dismiss() {
        if (!shown) {
            Qt.quit()
            return
        }
        Bt.stopScan()
        shown = false
        exitTimer.restart()
    }

    Component.onCompleted: {
        Layer.configureOverlay(win, "refraction-connectivity")
        visible = true
        openTimer.restart()
        keyTrap.forceActiveFocus()
    }

    Timer {
        id: openTimer
        interval: 16
        onTriggered: win.shown = true
    }

    Timer {
        id: exitTimer
        interval: 160
        onTriggered: Qt.quit()
    }

    Connections {
        target: Panel
        function onRequestToggleClose() { win.dismiss() }
        function onRequestBringUp() {
            exitTimer.stop()
            win.shown = true
        }
        function onTabChanged() {
            win.expandedSsid = ""
            win.showProps = false
            win.showHiddenForm = false
            win.expandedBtPath = ""
            Wifi.clearRevealedPassword()
        }
    }

    // Compact macOS / Win11 Toggle Switch Component
    component PillSwitch: Rectangle {
        id: sw
        property bool checked: false
        signal toggled(bool nextVal)
        width: 40; height: 22; radius: 11
        color: checked ? Theme.accent : Theme.inputBg
        border.width: 1
        border.color: checked ? Theme.accent : Theme.border
        Behavior on color { ColorAnimation { duration: 150 } }

        Rectangle {
            width: 16; height: 16; radius: 8
            anchors.verticalCenter: parent.verticalCenter
            x: sw.checked ? (sw.width - width - 3) : 3
            color: "#ffffff"
            Behavior on x { SpringAnimation { spring: 6.2; damping: 0.48; epsilon: 0.002 } }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: sw.toggled(!sw.checked)
        }
    }

    Item {
        id: keyTrap
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: win.dismiss()

        MouseArea {
            anchors.fill: parent
            onClicked: win.dismiss()
        }

        // macOS 27 Golden Gate Liquid Glass Connectivity Sheet
        Rectangle {
            id: card
            readonly property int targetH: Math.min(540, Math.max(190, mainCol.implicitHeight + 28))
            width: 376
            height: targetH
            clip: true
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.topMargin: 40
            radius: 18
            color: Theme.glassBg
            border.width: 1
            border.color: Theme.border
            transformOrigin: Item.Top

            opacity: win.shown ? 1.0 : 0.0
            scale: win.shown ? 1.0 : 0.94

            transform: Translate {
                y: win.shown ? 0 : -10
                Behavior on y {
                    NumberAnimation {
                        duration: win.shown ? 225 : 145
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
                    }
                }
            }
            Behavior on height {
                NumberAnimation {
                    duration: 210
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
                }
            }
            Behavior on scale {
                NumberAnimation {
                    duration: win.shown ? 225 : 145
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
                }
            }
            Behavior on opacity {
                NumberAnimation {
                    duration: win.shown ? 180 : 135
                    easing.type: win.shown ? Easing.OutQuint : Easing.InCubic
                }
            }

            // Upper specular lensing highlight
            Rectangle {
                anchors.fill: parent
                anchors.margins: 1
                radius: 17
                gradient: Gradient {
                    GradientStop {
                        position: 0.0
                        color: Theme.isLight ? Qt.rgba(1.0, 1.0, 1.0, 0.36) : Qt.rgba(1.0, 1.0, 1.0, 0.12)
                    }
                    GradientStop { position: 0.24; color: Qt.rgba(1.0, 1.0, 1.0, 0.0) }
                }
            }

            MouseArea { anchors.fill: parent }

            ColumnLayout {
                id: mainCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 14
                spacing: 10

                // =============================================================
                // HEADER: Compact Wi-Fi / Bluetooth Segmented Pill + Actions
                // =============================================================
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Rectangle {
                        height: 30
                        width: segRow.implicitWidth + 6
                        radius: 10
                        color: Theme.inputBg
                        border.width: 1
                        border.color: Theme.border

                        Row {
                            id: segRow
                            anchors.centerIn: parent
                            spacing: 2

                            Rectangle {
                                height: 24
                                width: wTabRow.implicitWidth + 16
                                radius: 8
                                color: Panel.activeTab === "wifi" ? Theme.cardHover : "transparent"
                                Behavior on color { ColorAnimation { duration: 130 } }

                                Row {
                                    id: wTabRow
                                    anchors.centerIn: parent
                                    spacing: 5
                                    Image {
                                        width: 13; height: 13; sourceSize: Qt.size(26, 26)
                                        anchors.verticalCenter: parent.verticalCenter
                                        source: "image://cicon/wifi/" + Theme.hex(Panel.activeTab === "wifi" ? Theme.accent : Theme.sub)
                                    }
                                    Text {
                                        text: "Wi-Fi"
                                        color: Panel.activeTab === "wifi" ? Theme.fg : Theme.sub
                                        font.family: "Inter"; font.pixelSize: 12; font.weight: Font.DemiBold
                                    }
                                }
                                MouseArea { anchors.fill: parent; onClicked: Panel.activeTab = "wifi" }
                            }

                            Rectangle {
                                height: 24
                                width: bTabRow.implicitWidth + 16
                                radius: 8
                                color: Panel.activeTab === "bluetooth" ? Theme.cardHover : "transparent"
                                Behavior on color { ColorAnimation { duration: 130 } }

                                Row {
                                    id: bTabRow
                                    anchors.centerIn: parent
                                    spacing: 5
                                    Image {
                                        width: 13; height: 13; sourceSize: Qt.size(26, 26)
                                        anchors.verticalCenter: parent.verticalCenter
                                        source: "image://cicon/bluetooth/" + Theme.hex(Panel.activeTab === "bluetooth" ? Theme.accent : Theme.sub)
                                    }
                                    Text {
                                        text: "Bluetooth"
                                        color: Panel.activeTab === "bluetooth" ? Theme.fg : Theme.sub
                                        font.family: "Inter"; font.pixelSize: 12; font.weight: Font.DemiBold
                                    }
                                }
                                MouseArea { anchors.fill: parent; onClicked: Panel.activeTab = "bluetooth" }
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // Hidden Network (+) button (Wi-Fi only)
                    Rectangle {
                        visible: Panel.activeTab === "wifi" && Wifi.wifiEnabled
                        width: 28; height: 28; radius: 9
                        color: win.showHiddenForm ? Theme.cardHover : (hidMa.containsMouse ? Theme.cardBg : "transparent")
                        border.width: win.showHiddenForm ? 1 : 0
                        border.color: Theme.accent
                        scale: hidMa.pressed ? 0.90 : 1.0
                        Behavior on scale { SpringAnimation { spring: 6.0; damping: 0.46; epsilon: 0.002 } }

                        Image {
                            anchors.centerIn: parent
                            width: 13; height: 13; sourceSize: Qt.size(26, 26)
                            source: "image://cicon/plus/" + Theme.hex(win.showHiddenForm ? Theme.accent : Theme.fg)
                        }
                        MouseArea {
                            id: hidMa
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: {
                                win.showHiddenForm = !win.showHiddenForm
                                if (win.showHiddenForm) {
                                    win.showProps = false
                                    win.expandedSsid = ""
                                    hiddenSsidField.forceActiveFocus()
                                }
                            }
                        }
                    }

                    // Refresh / Scan button (spins smoothly while scanning)
                    Rectangle {
                        visible: (Panel.activeTab === "wifi" && Wifi.wifiEnabled) || (Panel.activeTab === "bluetooth" && Bt.powered)
                        width: 28; height: 28; radius: 9
                        color: refMa.containsMouse ? Theme.cardBg : "transparent"
                        scale: refMa.pressed ? 0.90 : 1.0
                        Behavior on scale { SpringAnimation { spring: 6.0; damping: 0.46; epsilon: 0.002 } }

                        Image {
                            id: refIcon
                            anchors.centerIn: parent
                            width: 13; height: 13; sourceSize: Qt.size(26, 26)
                            source: "image://cicon/refresh/" + Theme.hex((Wifi.scanning || Bt.scanning) ? Theme.accent : Theme.fg)
                            RotationAnimation on rotation {
                                running: (Panel.activeTab === "wifi" && Wifi.scanning) || (Panel.activeTab === "bluetooth" && Bt.scanning)
                                loops: Animation.Infinite
                                from: 0; to: 360; duration: 900
                            }
                        }
                        MouseArea {
                            id: refMa
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: {
                                if (Panel.activeTab === "wifi") Wifi.refresh(true)
                                else if (Bt.scanning) Bt.stopScan()
                                else Bt.startScan()
                            }
                        }
                    }

                    // Master Radio Toggle Switch
                    PillSwitch {
                        checked: Panel.activeTab === "wifi" ? Wifi.wifiEnabled : Bt.powered
                        onToggled: (nextVal) => {
                            if (Panel.activeTab === "wifi") Wifi.setWifiEnabled(nextVal)
                            else Bt.setPowered(nextVal)
                        }
                    }
                }

                // =============================================================
                // WI-FI VIEW (Windows 11 Feature Parity)
                // =============================================================
                ColumnLayout {
                    visible: Panel.activeTab === "wifi"
                    Layout.fillWidth: true
                    spacing: 8

                    // Sub-bar: Available vs Known Networks + Status
                    RowLayout {
                        visible: Wifi.wifiEnabled
                        Layout.fillWidth: true
                        spacing: 6

                        Rectangle {
                            height: 22
                            width: avLbl.implicitWidth + 14
                            radius: 7
                            color: !win.showKnownTab ? Theme.cardHover : "transparent"
                            Text {
                                id: avLbl
                                anchors.centerIn: parent
                                text: "Available (" + Wifi.networks.length + ")"
                                color: !win.showKnownTab ? Theme.fg : Theme.sub
                                font.family: "Inter"; font.pixelSize: 11; font.weight: Font.Medium
                            }
                            MouseArea { anchors.fill: parent; onClicked: win.showKnownTab = false }
                        }

                        Rectangle {
                            height: 22
                            width: knLbl.implicitWidth + 14
                            radius: 7
                            color: win.showKnownTab ? Theme.cardHover : "transparent"
                            Text {
                                id: knLbl
                                anchors.centerIn: parent
                                text: "Known (" + Wifi.savedNetworks.length + ")"
                                color: win.showKnownTab ? Theme.fg : Theme.sub
                                font.family: "Inter"; font.pixelSize: 11; font.weight: Font.Medium
                            }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: {
                                    win.showKnownTab = true
                                    win.showHiddenForm = false
                                    win.showProps = false
                                }
                            }
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            visible: Wifi.statusText.length > 0
                            text: Wifi.statusText
                            color: Theme.accent
                            font.family: "Inter"; font.pixelSize: 11
                            elide: Text.ElideRight
                            Layout.maximumWidth: 165
                        }
                    }

                    // Hidden Network Join Form (+ button)
                    Rectangle {
                        visible: Wifi.wifiEnabled && win.showHiddenForm
                        Layout.fillWidth: true
                        implicitHeight: hidCol.implicitHeight + 20
                        radius: 12
                        color: Theme.cardBg
                        border.width: 1
                        border.color: Theme.accent

                        ColumnLayout {
                            id: hidCol
                            anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
                            anchors.margins: 10
                            spacing: 8

                            Text {
                                text: "Join Hidden Network"
                                color: Theme.fg; font.family: "Inter"; font.pixelSize: 12; font.weight: Font.DemiBold
                            }

                            TextField {
                                id: hiddenSsidField
                                Layout.fillWidth: true
                                placeholderText: "Network name (SSID)"
                                placeholderTextColor: Theme.sub
                                color: Theme.fg; font.family: "Inter"; font.pixelSize: 12
                                background: Rectangle { radius: 8; color: Theme.inputBg; border.width: 1; border.color: hiddenSsidField.activeFocus ? Theme.accent : Theme.border }
                            }

                            TextField {
                                id: hiddenPwField
                                Layout.fillWidth: true
                                placeholderText: "Password (leave blank if open)"
                                placeholderTextColor: Theme.sub
                                echoMode: TextInput.Password
                                color: Theme.fg; font.family: "Inter"; font.pixelSize: 12
                                background: Rectangle { radius: 8; color: Theme.inputBg; border.width: 1; border.color: hiddenPwField.activeFocus ? Theme.accent : Theme.border }
                                onAccepted: {
                                    Wifi.connectHidden(hiddenSsidField.text, hiddenPwField.text, win.connectAutoCheck)
                                    hiddenSsidField.text = ""
                                    hiddenPwField.text = ""
                                    win.showHiddenForm = false
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                Item { Layout.fillWidth: true }
                                Rectangle {
                                    height: 28; width: 68; radius: 8
                                    color: Theme.inputBg
                                    Text { anchors.centerIn: parent; text: "Cancel"; color: Theme.sub; font.family: "Inter"; font.pixelSize: 12 }
                                    MouseArea { anchors.fill: parent; onClicked: win.showHiddenForm = false }
                                }
                                Rectangle {
                                    height: 28; width: 78; radius: 8
                                    color: Theme.accent
                                    Text { anchors.centerIn: parent; text: "Connect"; color: Theme.accentFg; font.family: "Inter"; font.pixelSize: 12; font.weight: Font.DemiBold }
                                    MouseArea {
                                        anchors.fill: parent
                                        onClicked: {
                                            Wifi.connectHidden(hiddenSsidField.text, hiddenPwField.text, win.connectAutoCheck)
                                            hiddenSsidField.text = ""
                                            hiddenPwField.text = ""
                                            win.showHiddenForm = false
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Wi-Fi OFF Empty State
                    Rectangle {
                        visible: !Wifi.wifiEnabled
                        Layout.fillWidth: true
                        height: 92
                        radius: 13
                        color: Theme.cardBg
                        border.width: 1
                        border.color: Theme.border

                        Column {
                            anchors.centerIn: parent
                            spacing: 6
                            Image {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 22; height: 22; sourceSize: Qt.size(44, 44)
                                source: "image://cicon/wifi-off/" + Theme.hex(Theme.sub)
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "Wi-Fi is turned off"
                                color: Theme.sub; font.family: "Inter"; font.pixelSize: 12
                            }
                        }
                    }

                    // Scrollable Available Networks List
                    Flickable {
                        visible: Wifi.wifiEnabled && !win.showKnownTab
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(410, wifiCol.implicitHeight)
                        contentWidth: width
                        contentHeight: wifiCol.implicitHeight
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        ColumnLayout {
                            id: wifiCol
                            width: parent.width
                            spacing: 6

                            Repeater {
                                model: Wifi.networks

                                Rectangle {
                                    id: netCard
                                    required property var modelData
                                    readonly property bool isExpanded: win.expandedSsid === modelData.ssid
                                    readonly property bool isPropsOpen: modelData.connected && win.showProps

                                    Layout.fillWidth: true
                                    implicitHeight: netInner.implicitHeight + 18
                                    radius: 12
                                    color: modelData.connected
                                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                                        : (netRowMa.containsMouse || isExpanded ? Theme.cardHover : Theme.cardBg)
                                    border.width: 1
                                    border.color: (modelData.connected || isExpanded) ? Theme.accent : Theme.border

                                    Behavior on color { ColorAnimation { duration: 130 } }

                                    ColumnLayout {
                                        id: netInner
                                        anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
                                        anchors.margins: 9
                                        spacing: 8

                                        // Main Network Row
                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 10

                                            Rectangle {
                                                width: 32; height: 32; radius: 10
                                                color: modelData.connected ? Theme.accent : Theme.inputBg
                                                Image {
                                                    anchors.centerIn: parent
                                                    width: 16; height: 16; sourceSize: Qt.size(32, 32)
                                                    source: "image://cicon/" + modelData.icon + "/" + Theme.hex(modelData.connected ? Theme.accentFg : Theme.fg)
                                                }
                                            }

                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                spacing: 1

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 5
                                                    Text {
                                                        text: modelData.ssid
                                                        color: Theme.fg
                                                        font.family: "Inter"; font.pixelSize: 13; font.weight: Font.Medium
                                                        elide: Text.ElideRight
                                                        Layout.fillWidth: true
                                                    }
                                                    Rectangle {
                                                        visible: modelData.band.length > 0
                                                        height: 16; width: bandLbl.implicitWidth + 8; radius: 5
                                                        color: Theme.inputBg
                                                        Text {
                                                            id: bandLbl
                                                            anchors.centerIn: parent
                                                            text: modelData.band
                                                            color: Theme.sub; font.family: "Inter"; font.pixelSize: 10; font.weight: Font.Medium
                                                        }
                                                    }
                                                }

                                                RowLayout {
                                                    spacing: 5
                                                    Text {
                                                        text: modelData.connected
                                                            ? (modelData.secured ? "Connected, secured" : "Connected, open")
                                                            : (modelData.saved ? ("Saved · " + modelData.signal + "%") : (modelData.security + " · " + modelData.signal + "%"))
                                                        color: modelData.connected ? Theme.accent : Theme.sub
                                                        font.family: "Inter"; font.pixelSize: 11
                                                    }
                                                    Image {
                                                        visible: modelData.secured
                                                        width: 10; height: 10; sourceSize: Qt.size(20, 20)
                                                        source: "image://cicon/lock/" + Theme.hex(Theme.sub)
                                                    }
                                                }
                                            }

                                            // Properties button (Connected network only)
                                            Rectangle {
                                                visible: modelData.connected
                                                width: 26; height: 26; radius: 8
                                                color: netCard.isPropsOpen ? Theme.accent : Theme.inputBg
                                                Image {
                                                    anchors.centerIn: parent
                                                    width: 13; height: 13; sourceSize: Qt.size(26, 26)
                                                    source: "image://cicon/info/" + Theme.hex(netCard.isPropsOpen ? Theme.accentFg : Theme.fg)
                                                }
                                                MouseArea {
                                                    anchors.fill: parent
                                                    onClicked: {
                                                        win.showProps = !win.showProps
                                                        if (win.showProps) Wifi.loadActiveProperties(modelData.conName)
                                                    }
                                                }
                                            }

                                            // Disconnect pill (Connected network only)
                                            Rectangle {
                                                visible: modelData.connected
                                                height: 26; width: 78; radius: 8
                                                color: discMa.containsMouse ? Qt.rgba(0.86, 0.22, 0.22, 0.28) : Theme.inputBg
                                                border.width: 1
                                                border.color: discMa.containsMouse ? "#f87171" : Theme.border
                                                Text {
                                                    anchors.centerIn: parent
                                                    text: "Disconnect"
                                                    color: discMa.containsMouse ? "#fca5a5" : Theme.fg
                                                    font.family: "Inter"; font.pixelSize: 11; font.weight: Font.Medium
                                                }
                                                MouseArea {
                                                    id: discMa
                                                    anchors.fill: parent; hoverEnabled: true
                                                    onClicked: Wifi.disconnectActive()
                                                }
                                            }

                                            MouseArea {
                                                id: netRowMa
                                                anchors.fill: parent
                                                visible: !modelData.connected
                                                hoverEnabled: true
                                                onClicked: {
                                                    win.showHiddenForm = false
                                                    win.showProps = false
                                                    win.showPwChars = false
                                                    win.connectAutoCheck = modelData.autoconnect
                                                    win.expandedSsid = (win.expandedSsid === modelData.ssid) ? "" : modelData.ssid
                                                    if (win.expandedSsid === modelData.ssid && modelData.secured && !modelData.saved) {
                                                        pwInput.forceActiveFocus()
                                                    }
                                                }
                                            }
                                        }

                                        // Inline Windows 11 Connect Drawer (Available Networks)
                                        ColumnLayout {
                                            visible: !modelData.connected && netCard.isExpanded
                                            Layout.fillWidth: true
                                            spacing: 8

                                            Rectangle { Layout.fillWidth: true; height: 1; color: Theme.border }

                                            // Password box if secured & not already saved
                                            RowLayout {
                                                visible: modelData.secured && !modelData.saved
                                                Layout.fillWidth: true
                                                spacing: 6

                                                TextField {
                                                    id: pwInput
                                                    Layout.fillWidth: true
                                                    placeholderText: "Enter network security key"
                                                    placeholderTextColor: Theme.sub
                                                    echoMode: win.showPwChars ? TextInput.Normal : TextInput.Password
                                                    color: Theme.fg; font.family: "Inter"; font.pixelSize: 12
                                                    background: Rectangle {
                                                        radius: 8; color: Theme.inputBg
                                                        border.width: 1; border.color: pwInput.activeFocus ? Theme.accent : Theme.border
                                                    }
                                                    onAccepted: {
                                                        Wifi.connectNetwork(modelData.ssid, text, win.connectAutoCheck, false, modelData.conName)
                                                        text = ""
                                                        win.expandedSsid = ""
                                                    }
                                                }

                                                Rectangle {
                                                    width: 30; height: 30; radius: 8
                                                    color: Theme.inputBg
                                                    border.width: 1; border.color: Theme.border
                                                    Image {
                                                        anchors.centerIn: parent
                                                        width: 14; height: 14; sourceSize: Qt.size(28, 28)
                                                        source: "image://cicon/" + (win.showPwChars ? "eye-off" : "eye") + "/" + Theme.hex(Theme.fg)
                                                    }
                                                    MouseArea { anchors.fill: parent; onClicked: win.showPwChars = !win.showPwChars }
                                                }
                                            }

                                            // Connect Automatically Checkbox + Action Buttons
                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 8

                                                Row {
                                                    spacing: 6
                                                    Rectangle {
                                                        width: 16; height: 16; radius: 5
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        color: win.connectAutoCheck ? Theme.accent : "transparent"
                                                        border.width: 1; border.color: win.connectAutoCheck ? Theme.accent : Theme.sub
                                                        Image {
                                                            visible: win.connectAutoCheck
                                                            anchors.centerIn: parent
                                                            width: 10; height: 10; sourceSize: Qt.size(20, 20)
                                                            source: "image://cicon/check/" + Theme.hex(Theme.accentFg)
                                                        }
                                                    }
                                                    Text {
                                                        text: "Connect automatically"
                                                        color: Theme.sub; font.family: "Inter"; font.pixelSize: 11
                                                        anchors.verticalCenter: parent.verticalCenter
                                                    }
                                                    MouseArea {
                                                        anchors.fill: parent
                                                        onClicked: win.connectAutoCheck = !win.connectAutoCheck
                                                    }
                                                }

                                                Item { Layout.fillWidth: true }

                                                Rectangle {
                                                    visible: modelData.saved
                                                    height: 28; width: 62; radius: 8
                                                    color: fgMa.containsMouse ? Qt.rgba(0.86, 0.22, 0.22, 0.28) : Theme.inputBg
                                                    border.width: 1; border.color: fgMa.containsMouse ? "#f87171" : Theme.border
                                                    Text { anchors.centerIn: parent; text: "Forget"; color: fgMa.containsMouse ? "#fca5a5" : Theme.fg; font.family: "Inter"; font.pixelSize: 11 }
                                                    MouseArea {
                                                        id: fgMa; anchors.fill: parent; hoverEnabled: true
                                                        onClicked: {
                                                            Wifi.forgetNetwork(modelData.conName)
                                                            win.expandedSsid = ""
                                                        }
                                                    }
                                                }

                                                Rectangle {
                                                    height: 28; width: 78; radius: 8
                                                    color: Theme.accent
                                                    scale: cnMa.pressed ? 0.94 : 1.0
                                                    Behavior on scale { SpringAnimation { spring: 6.0; damping: 0.46; epsilon: 0.002 } }
                                                    Text { anchors.centerIn: parent; text: "Connect"; color: Theme.accentFg; font.family: "Inter"; font.pixelSize: 12; font.weight: Font.DemiBold }
                                                    MouseArea {
                                                        id: cnMa; anchors.fill: parent
                                                        onClicked: {
                                                            Wifi.connectNetwork(modelData.ssid, pwInput.text, win.connectAutoCheck, modelData.saved, modelData.conName)
                                                            pwInput.text = ""
                                                            win.expandedSsid = ""
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        // Inline Windows 11 Network Properties Drawer (Connected Network)
                                        ColumnLayout {
                                            visible: netCard.isPropsOpen
                                            Layout.fillWidth: true
                                            spacing: 7

                                            Rectangle { Layout.fillWidth: true; height: 1; color: Theme.border }

                                            RowLayout {
                                                Layout.fillWidth: true
                                                Text { text: "Connect automatically"; color: Theme.fg; font.family: "Inter"; font.pixelSize: 12; Layout.fillWidth: true }
                                                PillSwitch {
                                                    checked: Wifi.activeProps.autoconnect !== undefined ? Wifi.activeProps.autoconnect : true
                                                    onToggled: (v) => Wifi.setAutoconnect(modelData.conName, v)
                                                }
                                            }

                                            RowLayout {
                                                Layout.fillWidth: true
                                                Text { text: "Metered connection (hotspot)"; color: Theme.fg; font.family: "Inter"; font.pixelSize: 12; Layout.fillWidth: true }
                                                PillSwitch {
                                                    checked: Wifi.activeProps.metered === true
                                                    onToggled: (v) => Wifi.setMetered(modelData.conName, v)
                                                }
                                            }

                                            RowLayout {
                                                Layout.fillWidth: true
                                                Text { text: "Random hardware address"; color: Theme.fg; font.family: "Inter"; font.pixelSize: 12; Layout.fillWidth: true }
                                                PillSwitch {
                                                    checked: Wifi.activeProps.randomMac === true
                                                    onToggled: (v) => Wifi.setRandomMac(modelData.conName, v)
                                                }
                                            }

                                            Rectangle {
                                                Layout.fillWidth: true
                                                implicitHeight: infoGrid.implicitHeight + 14
                                                radius: 9
                                                color: Theme.inputBg

                                                GridLayout {
                                                    id: infoGrid
                                                    anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
                                                    anchors.margins: 7
                                                    columns: 2
                                                    rowSpacing: 3
                                                    columnSpacing: 10

                                                    Text { text: "IPv4 Address"; color: Theme.sub; font.family: "Inter"; font.pixelSize: 11 }
                                                    Text { text: Wifi.activeProps.ip || "—"; color: Theme.fg; font.family: "JetBrains Mono"; font.pixelSize: 11; Layout.alignment: Qt.AlignRight }
                                                    Text { text: "Gateway"; color: Theme.sub; font.family: "Inter"; font.pixelSize: 11 }
                                                    Text { text: Wifi.activeProps.gateway || "—"; color: Theme.fg; font.family: "JetBrains Mono"; font.pixelSize: 11; Layout.alignment: Qt.AlignRight }
                                                    Text { text: "DNS"; color: Theme.sub; font.family: "Inter"; font.pixelSize: 11 }
                                                    Text { text: Wifi.activeProps.dns || "—"; color: Theme.fg; font.family: "JetBrains Mono"; font.pixelSize: 11; Layout.alignment: Qt.AlignRight }
                                                    Text { text: "Speed / Band"; color: Theme.sub; font.family: "Inter"; font.pixelSize: 11 }
                                                    Text { text: (modelData.rate || "—") + (modelData.band ? (" · " + modelData.band) : ""); color: Theme.fg; font.family: "JetBrains Mono"; font.pixelSize: 11; Layout.alignment: Qt.AlignRight }
                                                    Text { text: "Security"; color: Theme.sub; font.family: "Inter"; font.pixelSize: 11 }
                                                    Text { text: modelData.security; color: Theme.fg; font.family: "Inter"; font.pixelSize: 11; Layout.alignment: Qt.AlignRight }
                                                }
                                            }

                                            // Wi-Fi Password Reveal + Forget
                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 6

                                                Rectangle {
                                                    height: 26
                                                    Layout.fillWidth: true
                                                    radius: 8
                                                    color: Theme.inputBg
                                                    border.width: 1; border.color: Theme.border

                                                    RowLayout {
                                                        anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8
                                                        Text {
                                                            text: Wifi.revealedPassword.length > 0 ? Wifi.revealedPassword : "Show Wi-Fi password"
                                                            color: Wifi.revealedPassword.length > 0 ? Theme.accent : Theme.fg
                                                            font.family: Wifi.revealedPassword.length > 0 ? "JetBrains Mono" : "Inter"
                                                            font.pixelSize: 11
                                                            elide: Text.ElideRight
                                                            Layout.fillWidth: true
                                                        }
                                                        Image {
                                                            width: 12; height: 12; sourceSize: Qt.size(24, 24)
                                                            source: "image://cicon/" + (Wifi.revealedPassword.length > 0 ? "copy" : "eye") + "/" + Theme.hex(Theme.sub)
                                                        }
                                                    }
                                                    MouseArea {
                                                        anchors.fill: parent
                                                        onClicked: {
                                                            if (Wifi.revealedPassword.length > 0) Wifi.copyText(Wifi.revealedPassword)
                                                            else Wifi.revealPassword(modelData.conName)
                                                        }
                                                    }
                                                }

                                                Rectangle {
                                                    height: 26; width: 64; radius: 8
                                                    color: fgtActMa.containsMouse ? Qt.rgba(0.86, 0.22, 0.22, 0.28) : Theme.inputBg
                                                    border.width: 1; border.color: fgtActMa.containsMouse ? "#f87171" : Theme.border
                                                    Text { anchors.centerIn: parent; text: "Forget"; color: fgtActMa.containsMouse ? "#fca5a5" : Theme.fg; font.family: "Inter"; font.pixelSize: 11 }
                                                    MouseArea {
                                                        id: fgtActMa; anchors.fill: parent; hoverEnabled: true
                                                        onClicked: Wifi.forgetNetwork(modelData.conName)
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Manage Known Networks Tab (Win 11 Parity)
                    Flickable {
                        visible: Wifi.wifiEnabled && win.showKnownTab
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(390, Math.max(80, knownCol.implicitHeight))
                        contentWidth: width
                        contentHeight: knownCol.implicitHeight
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        ColumnLayout {
                            id: knownCol
                            width: parent.width
                            spacing: 6

                            Text {
                                visible: Wifi.savedNetworks.length === 0
                                text: "No saved Wi-Fi networks yet."
                                color: Theme.sub; font.family: "Inter"; font.pixelSize: 12
                                Layout.alignment: Qt.AlignHCenter
                                Layout.topMargin: 24
                            }

                            Repeater {
                                model: Wifi.savedNetworks

                                Rectangle {
                                    required property var modelData
                                    Layout.fillWidth: true
                                    height: 48
                                    radius: 11
                                    color: Theme.cardBg
                                    border.width: 1
                                    border.color: modelData.connected ? Theme.accent : Theme.border

                                    RowLayout {
                                        anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10
                                        spacing: 8

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 1
                                            Text { text: modelData.name; color: Theme.fg; font.family: "Inter"; font.pixelSize: 13; font.weight: Font.Medium; elide: Text.ElideRight; Layout.fillWidth: true }
                                            Text {
                                                text: (modelData.connected ? "Connected · " : "") + (modelData.autoconnect ? "Auto-connect on" : "Manual connect")
                                                color: modelData.connected ? Theme.accent : Theme.sub
                                                font.family: "Inter"; font.pixelSize: 11
                                            }
                                        }

                                        PillSwitch {
                                            checked: modelData.autoconnect
                                            onToggled: (v) => Wifi.setAutoconnect(modelData.name, v)
                                        }

                                        Rectangle {
                                            width: 26; height: 26; radius: 8
                                            color: delKnMa.containsMouse ? Qt.rgba(0.86, 0.22, 0.22, 0.28) : Theme.inputBg
                                            Image {
                                                anchors.centerIn: parent
                                                width: 12; height: 12; sourceSize: Qt.size(24, 24)
                                                source: "image://cicon/trash/" + (delKnMa.containsMouse ? "fca5a5" : Theme.hex(Theme.sub))
                                            }
                                            MouseArea {
                                                id: delKnMa; anchors.fill: parent; hoverEnabled: true
                                                onClicked: Wifi.forgetNetwork(modelData.name)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // =============================================================
                // BLUETOOTH VIEW (Windows 11 Feature Parity + Live Battery %)
                // =============================================================
                ColumnLayout {
                    visible: Panel.activeTab === "bluetooth"
                    Layout.fillWidth: true
                    spacing: 8

                    // Bluetooth OFF State
                    Rectangle {
                        visible: !Bt.powered
                        Layout.fillWidth: true
                        height: 92
                        radius: 13
                        color: Theme.cardBg
                        border.width: 1
                        border.color: Theme.border

                        Column {
                            anchors.centerIn: parent
                            spacing: 6
                            Image {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 22; height: 22; sourceSize: Qt.size(44, 44)
                                source: "image://cicon/bluetooth/" + Theme.hex(Theme.sub)
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: Bt.hasAdapter ? "Bluetooth is turned off" : "No Bluetooth adapter found"
                                color: Theme.sub; font.family: "Inter"; font.pixelSize: 12
                            }
                        }
                    }

                    // Status + Scan / Add Device Bar
                    RowLayout {
                        visible: Bt.powered
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                            text: Bt.statusText.length > 0 ? Bt.statusText : "Your devices"
                            color: Bt.statusText.length > 0 ? Theme.accent : Theme.sub
                            font.family: "Inter"; font.pixelSize: 11; font.weight: Font.Medium
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }

                        Rectangle {
                            height: 24
                            width: scanLbl.implicitWidth + 18
                            radius: 8
                            color: Bt.scanning ? Theme.cardHover : Theme.inputBg
                            border.width: 1
                            border.color: Bt.scanning ? Theme.accent : Theme.border

                            Text {
                                id: scanLbl
                                anchors.centerIn: parent
                                text: Bt.scanning ? "Stop scan" : "+ Add device"
                                color: Bt.scanning ? Theme.accent : Theme.fg
                                font.family: "Inter"; font.pixelSize: 11; font.weight: Font.Medium
                            }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: Bt.scanning ? Bt.stopScan() : Bt.startScan()
                            }
                        }
                    }

                    Flickable {
                        visible: Bt.powered
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(410, Math.max(70, btCol.implicitHeight))
                        contentWidth: width
                        contentHeight: btCol.implicitHeight
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        ColumnLayout {
                            id: btCol
                            width: parent.width
                            spacing: 6

                            Text {
                                visible: Bt.pairedDevices.length === 0 && !Bt.scanning
                                text: "No paired devices yet. Click '+ Add device' to pair earbuds or speakers."
                                color: Theme.sub; font.family: "Inter"; font.pixelSize: 12
                                wrapMode: Text.WordWrap
                                horizontalAlignment: Text.AlignHCenter
                                Layout.fillWidth: true
                                Layout.topMargin: 18
                            }

                            // Paired & Connected Devices
                            Repeater {
                                model: Bt.pairedDevices

                                Rectangle {
                                    id: btCard
                                    required property var modelData
                                    readonly property bool isBusy: Bt.busyPath === modelData.path
                                    readonly property bool isExp: win.expandedBtPath === modelData.path
                                    readonly property bool hasBat: modelData.connected && modelData.battery >= 0
                                    readonly property color batCol: modelData.battery <= 15 ? "#f25252" : (modelData.battery <= 25 ? "#f5b838" : "#4ade80")

                                    Layout.fillWidth: true
                                    implicitHeight: btInner.implicitHeight + 18
                                    radius: 12
                                    color: modelData.connected
                                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                                        : (btMa.containsMouse || isExp ? Theme.cardHover : Theme.cardBg)
                                    border.width: 1
                                    border.color: (modelData.connected || isExp) ? Theme.accent : Theme.border

                                    Behavior on color { ColorAnimation { duration: 130 } }

                                    ColumnLayout {
                                        id: btInner
                                        anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
                                        anchors.margins: 9
                                        spacing: 8

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 10

                                            Rectangle {
                                                width: 34; height: 34; radius: 10
                                                color: modelData.connected ? Theme.accent : Theme.inputBg
                                                Image {
                                                    anchors.centerIn: parent
                                                    width: 17; height: 17; sourceSize: Qt.size(34, 34)
                                                    source: "image://cicon/" + modelData.icon + "/" + Theme.hex(modelData.connected ? Theme.accentFg : Theme.fg)
                                                }
                                            }

                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                spacing: 2

                                                Text {
                                                    text: modelData.name
                                                    color: Theme.fg
                                                    font.family: "Inter"; font.pixelSize: 13; font.weight: Font.Medium
                                                    elide: Text.ElideRight
                                                    Layout.fillWidth: true
                                                }

                                                RowLayout {
                                                    spacing: 6
                                                    Text {
                                                        text: btCard.isBusy
                                                            ? (modelData.connected ? "Disconnecting..." : "Connecting...")
                                                            : (modelData.connected ? ("Connected · " + modelData.category) : "Paired")
                                                        color: modelData.connected ? Theme.accent : Theme.sub
                                                        font.family: "Inter"; font.pixelSize: 11
                                                    }

                                                    // Live Windows 11-style Battery % Badge
                                                    Rectangle {
                                                        visible: btCard.hasBat
                                                        height: 17
                                                        width: batPillRow.implicitWidth + 10
                                                        radius: 6
                                                        color: Qt.rgba(btCard.batCol.r, btCard.batCol.g, btCard.batCol.b, 0.18)

                                                        Row {
                                                            id: batPillRow
                                                            anchors.centerIn: parent
                                                            spacing: 3
                                                            Image {
                                                                width: 11; height: 11; sourceSize: Qt.size(22, 22)
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                source: "image://cicon/battery/" + Theme.hex(btCard.batCol)
                                                            }
                                                            Text {
                                                                text: modelData.battery + "%"
                                                                color: btCard.batCol
                                                                font.family: "Inter"; font.pixelSize: 10; font.weight: Font.DemiBold
                                                            }
                                                        }
                                                    }
                                                }

                                                MouseArea {
                                                    id: btMa
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    onClicked: win.expandedBtPath = (win.expandedBtPath === modelData.path) ? "" : modelData.path
                                                }
                                            }

                                            // Expand Chevron
                                            Rectangle {
                                                width: 24; height: 24; radius: 7
                                                color: btCard.isExp ? Theme.cardHover : "transparent"
                                                Image {
                                                    anchors.centerIn: parent
                                                    width: 12; height: 12; sourceSize: Qt.size(24, 24)
                                                    rotation: btCard.isExp ? 180 : 0
                                                    Behavior on rotation { NumberAnimation { duration: 150 } }
                                                    source: "image://cicon/chevron-down/" + Theme.hex(Theme.sub)
                                                }
                                                MouseArea {
                                                    anchors.fill: parent
                                                    onClicked: win.expandedBtPath = (win.expandedBtPath === modelData.path) ? "" : modelData.path
                                                }
                                            }

                                            // Connect / Disconnect Pill
                                            Rectangle {
                                                height: 28; width: 82; radius: 8
                                                color: modelData.connected
                                                    ? (btActMa.containsMouse ? Qt.rgba(0.86, 0.22, 0.22, 0.28) : Theme.inputBg)
                                                    : Theme.accent
                                                border.width: modelData.connected ? 1 : 0
                                                border.color: btActMa.containsMouse ? "#f87171" : Theme.border
                                                scale: btActMa.pressed ? 0.94 : 1.0
                                                Behavior on scale { SpringAnimation { spring: 6.0; damping: 0.46; epsilon: 0.002 } }

                                                Text {
                                                    anchors.centerIn: parent
                                                    text: modelData.connected ? "Disconnect" : "Connect"
                                                    color: modelData.connected
                                                        ? (btActMa.containsMouse ? "#fca5a5" : Theme.fg)
                                                        : Theme.accentFg
                                                    font.family: "Inter"; font.pixelSize: 11; font.weight: Font.DemiBold
                                                }
                                                MouseArea {
                                                    id: btActMa
                                                    anchors.fill: parent; hoverEnabled: true
                                                    enabled: !btCard.isBusy
                                                    onClicked: {
                                                        if (modelData.connected) Bt.disconnectDevice(modelData.path)
                                                        else Bt.connectDevice(modelData.path)
                                                    }
                                                }
                                            }
                                        }

                                        // Expandable Device Options (Auto-Connect / Trusted + MAC + Remove)
                                        ColumnLayout {
                                            visible: btCard.isExp
                                            Layout.fillWidth: true
                                            spacing: 7

                                            Rectangle { Layout.fillWidth: true; height: 1; color: Theme.border }

                                            RowLayout {
                                                Layout.fillWidth: true
                                                Text { text: "Auto-connect when in range"; color: Theme.fg; font.family: "Inter"; font.pixelSize: 12; Layout.fillWidth: true }
                                                PillSwitch {
                                                    checked: modelData.trusted
                                                    onToggled: (v) => Bt.setTrusted(modelData.path, v)
                                                }
                                            }

                                            RowLayout {
                                                Layout.fillWidth: true
                                                Text {
                                                    text: "MAC: " + modelData.address
                                                    color: Theme.sub; font.family: "JetBrains Mono"; font.pixelSize: 11
                                                    Layout.fillWidth: true
                                                }
                                                Rectangle {
                                                    height: 26; width: 102; radius: 8
                                                    color: rmMa.containsMouse ? Qt.rgba(0.86, 0.22, 0.22, 0.28) : Theme.inputBg
                                                    border.width: 1; border.color: rmMa.containsMouse ? "#f87171" : Theme.border
                                                    Text { anchors.centerIn: parent; text: "Remove device"; color: rmMa.containsMouse ? "#fca5a5" : Theme.fg; font.family: "Inter"; font.pixelSize: 11 }
                                                    MouseArea {
                                                        id: rmMa; anchors.fill: parent; hoverEnabled: true
                                                        onClicked: {
                                                            win.expandedBtPath = ""
                                                            Bt.removeDevice(modelData.path)
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // Available Nearby Devices (shown when discovered)
                            Text {
                                visible: Bt.availableDevices.length > 0
                                text: "Available devices"
                                color: Theme.sub; font.family: "Inter"; font.pixelSize: 11; font.weight: Font.Medium
                                Layout.topMargin: 6
                            }

                            Repeater {
                                model: Bt.availableDevices

                                Rectangle {
                                    required property var modelData
                                    readonly property bool isBusy: Bt.busyPath === modelData.path
                                    Layout.fillWidth: true
                                    height: 50
                                    radius: 12
                                    color: avBtMa.containsMouse ? Theme.cardHover : Theme.cardBg
                                    border.width: 1; border.color: Theme.border
                                    Behavior on color { ColorAnimation { duration: 120 } }

                                    RowLayout {
                                        anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10
                                        spacing: 10

                                        Rectangle {
                                            width: 32; height: 32; radius: 10
                                            color: Theme.inputBg
                                            Image {
                                                anchors.centerIn: parent
                                                width: 16; height: 16; sourceSize: Qt.size(32, 32)
                                                source: "image://cicon/" + modelData.icon + "/" + Theme.hex(Theme.fg)
                                            }
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 1
                                            Text { text: modelData.name; color: Theme.fg; font.family: "Inter"; font.pixelSize: 13; font.weight: Font.Medium; elide: Text.ElideRight; Layout.fillWidth: true }
                                            Text { text: isBusy ? "Pairing..." : modelData.category; color: Theme.sub; font.family: "Inter"; font.pixelSize: 11 }
                                        }

                                        Rectangle {
                                            height: 28; width: 68; radius: 8
                                            color: Theme.accent
                                            Text { anchors.centerIn: parent; text: "Pair"; color: Theme.accentFg; font.family: "Inter"; font.pixelSize: 11; font.weight: Font.DemiBold }
                                            MouseArea {
                                                id: avBtMa
                                                anchors.fill: parent; hoverEnabled: true
                                                enabled: !isBusy
                                                onClicked: Bt.pairAndConnect(modelData.path)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
