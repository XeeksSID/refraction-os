import QtQuick
import QtQuick.Window

QtObject {
    id: root

    function closeAllOverlays() {
        audioFlyout.closeFlyout()
        controlCenter.closePanel()
        dockMenu.closeNow()
        peekWindow.closeNow(false)
        startMenu.closeMenu()
        spotlight.closeSpotlight()
        taskView.closeTaskView()
        powerOverlay.closePower()
        taskManager.closeMonitor()
        clipboardPopup.closeClipboard()
    }

    function viewsSignature(views) {
        if (!views) return ""
        let sig = ""
        for (let i = 0; i < views.length; ++i) {
            sig += views[i].id + ":" + (views[i].title || "") + "|"
        }
        return sig
    }

    property DesktopSurface desktopSurface: DesktopSurface {}
    property DesktopClock desktopClock: DesktopClock {}
    property FocusCard focusCard: FocusCard {}
    property NotificationToast notificationToast: NotificationToast {}

    property TopIsland topIsland: TopIsland {
        id: topBar
        flyoutOpen: audioFlyout.visible
        controlOpen: controlCenter.visible
        onToggleAudioFlyout: {
            const wasOpen = audioFlyout.visible
            root.closeAllOverlays()
            if (!wasOpen) audioFlyout.openFlyout()
        }
        onToggleControlCenter: {
            const wasOpen = controlCenter.visible
            root.closeAllOverlays()
            if (!wasOpen) controlCenter.openPanel()
        }
    }

    property AudioFlyout audioFlyout: AudioFlyout {
        id: audioFlyout
        onRequestClose: audioFlyout.closeFlyout()
    }

    property ControlCenter controlCenter: ControlCenter {
        id: controlCenter
        onRequestPowerOverlay: {
            root.closeAllOverlays()
            powerOverlay.openPower()
        }
        onRequestAudioFlyout: {
            root.closeAllOverlays()
            audioFlyout.openFlyout()
        }
    }

    property Dock dock: Dock {
        id: dockBar
        peekOpen: peekWindow.visible
        pointerInPeek: peekWindow.pointerInside
        contextMenuOpen: dockMenu.visible || startMenu.visible
        activePeekKey: peekWindow.currentItem ? peekWindow.currentItem.key : ""

        onOpenPeekRequested: (itemData, screenCenterX) => peekWindow.openFor(itemData, screenCenterX)
        onClosePeekRequested: peekWindow.scheduleClose()
        onOpenContextMenuRequested: (itemData, screenCenterX) => {
            root.closeAllOverlays()
            dockMenu.openFor(itemData, screenCenterX)
        }
    }

    property PeekWindow peekWindow: PeekWindow {
        id: peekWindow
        dockHovered: dockBar.hoverKey.length > 0
    }

    property DockContextMenu dockMenu: DockContextMenu { id: dockMenu }

    property StartMenu startMenu: StartMenu {
        id: startMenu
        onRequestPowerOverlay: {
            root.closeAllOverlays()
            powerOverlay.openPower()
        }
    }

    property Spotlight spotlight: Spotlight { id: spotlight }
    property TaskView taskView: TaskView { id: taskView }
    property PowerOverlay powerOverlay: PowerOverlay { id: powerOverlay }
    property TaskManager taskManager: TaskManager { id: taskManager }
    property ClipboardPopup clipboardPopup: ClipboardPopup { id: clipboardPopup }

    property Connections overlayRouter: Connections {
        target: ShellIpc
        function onCommandReceived(cmd) {
            if (cmd === "toggle-start") {
                const wasOpen = startMenu.visible
                root.closeAllOverlays()
                if (!wasOpen) startMenu.openMenu()
            } else if (cmd === "toggle-spotlight") {
                const wasOpen = spotlight.visible
                root.closeAllOverlays()
                if (!wasOpen) spotlight.openSpotlight()
            } else if (cmd === "toggle-taskview") {
                const wasOpen = taskView.visible
                root.closeAllOverlays()
                if (!wasOpen) taskView.openTaskView()
            } else if (cmd === "toggle-power") {
                const wasOpen = powerOverlay.visible
                root.closeAllOverlays()
                if (!wasOpen) powerOverlay.openPower()
            } else if (cmd === "toggle-sysmon") {
                const wasOpen = taskManager.visible
                root.closeAllOverlays()
                if (!wasOpen) taskManager.openMonitor()
            } else if (cmd === "toggle-clipboard") {
                const wasOpen = clipboardPopup.visible
                root.closeAllOverlays()
                if (!wasOpen) clipboardPopup.openClipboard()
            } else if (cmd === "toggle-control") {
                const wasOpen = controlCenter.visible
                root.closeAllOverlays()
                if (!wasOpen) controlCenter.openPanel()
            } else if (cmd === "close-overlays") {
                root.closeAllOverlays()
            }
        }
    }

    property Connections livePeekSync: Connections {
        target: Apps
        function onDockItemsChanged() {
            if (!peekWindow.visible || !peekWindow.currentItem) return
            const targetKey = peekWindow.currentItem.key
            const oldSig = root.viewsSignature(peekWindow.currentItem.views)
            for (let i = 0; i < Apps.dockItems.length; ++i) {
                const it = Apps.dockItems[i]
                if (it.key === targetKey) {
                    if (it.views && it.views.length > 0) {
                        if (root.viewsSignature(it.views) !== oldSig) {
                            peekWindow.currentItem = it
                        }
                    } else {
                        peekWindow.closeNow(false)
                    }
                    return
                }
            }
            peekWindow.closeNow(false)
        }
    }

    property Window osdWindow: Window {
        id: osd
        width: 256
        height: 56
        minimumWidth: 256
        maximumWidth: 256
        minimumHeight: 56
        maximumHeight: 56
        color: "transparent"
        flags: Qt.FramelessWindowHint | Qt.WindowTransparentForInput
        visible: false

        property string kind: "volume"
        property int pct: 50
        property bool muted: false
        property bool shown: false

        Component.onCompleted: {
            Layer.configure(osd, "overlay", false, true, false, false, 0, 0, 84, 0, 0, "none", "refraction-osd")
            Layer.setClickThrough(osd, true)
            osd.visible = true
        }

        Timer {
            id: hideTimer
            interval: 1350
            onTriggered: osd.shown = false
        }

        Connections {
            target: ShellIpc
            function onOsdTriggered(k, p, m) {
                osd.kind = k
                osd.pct = p
                osd.muted = m
                osd.shown = true
                hideTimer.restart()
            }
        }

        Rectangle {
            anchors.centerIn: parent
            width: 248
            height: 48
            radius: 14
            color: Theme.glassBg
            border.width: 1
            border.color: Theme.border
            opacity: osd.shown ? 1.0 : 0.0
            transform: Translate {
                y: osd.shown ? 0 : 8
                Behavior on y { SpringAnimation { spring: Theme.springSheet; damping: Theme.dampSheet } }
            }
            Behavior on opacity { NumberAnimation { duration: osd.shown ? Theme.durEnter : Theme.durExit; easing.type: osd.shown ? Easing.OutQuint : Easing.InCubic } }

            Row {
                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 16
                spacing: 12

                Image {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 16; height: 16
                    sourceSize: Qt.size(32, 32)
                    source: "image://icon/" + (
                        osd.kind === "brightness"
                            ? "brightness"
                            : ((osd.muted || osd.pct <= 0) ? "vol-mute" : "vol-high")
                    ) + "/" + Theme.hex(osd.muted ? Theme.sub : Theme.fg)
                }

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 146
                    height: 6
                    radius: 3
                    color: Theme.inputBg

                    Rectangle {
                        width: osd.muted ? 0 : Math.max(0, Math.min(parent.width, parent.width * (osd.pct / 100.0)))
                        height: parent.height
                        radius: 3
                        color: Theme.accent
                        Behavior on width { NumberAnimation { duration: Theme.durMicro; easing.type: Easing.OutCubic } }
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: osd.muted ? "Mute" : (osd.pct + "%")
                    color: Theme.fg
                    font.family: "Inter"
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }
            }
        }
    }
}
