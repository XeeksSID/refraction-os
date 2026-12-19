import QtQuick

Rectangle {
    id: glass
    property bool modal: false
    property real topSheenOpacity: Theme.isLight ? 0.65 : 0.24

    radius: Theme.radius
    color: "transparent"
    border.width: 1
    border.color: Theme.shadowRim

    // 1. Smoked optical vertical vibrancy gradient (compresses background contrast for readability)
    Rectangle {
        anchors.fill: parent
        anchors.margins: 1
        radius: Math.max(0, glass.radius - 1)
        gradient: Gradient {
            GradientStop { position: 0.0; color: glass.modal ? Theme.glassModalTop : Theme.glassTop }
            GradientStop { position: 1.0; color: glass.modal ? Theme.glassModalBottom : Theme.glassBottom }
        }
    }

    // 2. Inner glass ring (subtle physical rim around the entire perimeter)
    Rectangle {
        anchors.fill: parent
        anchors.margins: 1
        radius: Math.max(0, glass.radius - 1)
        color: "transparent"
        border.width: 1
        border.color: Theme.border
    }

    // 3. Top-lit Apple specular glass edge highlight (inset by radius so corners stay clean)
    Rectangle {
        anchors.top: parent.top
        anchors.topMargin: 1
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: Math.min(width / 3, glass.radius)
        anchors.rightMargin: Math.min(width / 3, glass.radius)
        height: 1
        opacity: glass.topSheenOpacity
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: "transparent" }
            GradientStop { position: 0.22; color: Theme.specularTop }
            GradientStop { position: 0.78; color: Theme.specularTop }
            GradientStop { position: 1.0; color: "transparent" }
        }
    }
}
