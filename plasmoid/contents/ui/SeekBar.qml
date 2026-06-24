import QtQuick 2.15
import QtQuick.Layouts 1.15
import org.kde.plasma.components 3.0 as PlasmaComponents

ColumnLayout {
    id: root
    spacing: 4

    property real position: 0   // seconds
    property real duration: 0   // seconds
    signal seekRequested(real pos)

    Item {
        Layout.fillWidth: true
        height: 16  // generous hit area

        // Track
        Rectangle {
            id: track
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            height: 3
            radius: 2
            color: Theme.textHairline

            // Fill
            Rectangle {
                width: root.duration > 0 ? track.width * Math.min(root.position / root.duration, 1) : 0
                height: parent.height
                radius: parent.radius
                color: Theme.accent
            }
        }

        // Thumb — appears on hover
        Rectangle {
            id: thumb
            anchors.verticalCenter: parent.verticalCenter
            x: root.duration > 0
               ? track.width * Math.min(root.position / root.duration, 1) - width / 2
               : -width
            width:  seekArea.containsMouse ? 10 : 0
            height: seekArea.containsMouse ? 10 : 0
            radius: 5
            color: "white"
            Behavior on width  { NumberAnimation { duration: 80 } }
            Behavior on height { NumberAnimation { duration: 80 } }
        }

        MouseArea {
            id: seekArea
            anchors.fill: parent
            hoverEnabled: true
            onClicked: function(mouse) {
                if (root.duration > 0)
                    root.seekRequested(root.duration * (mouse.x / width))
            }
        }
    }

    RowLayout {
        Layout.fillWidth: true

        PlasmaComponents.Label {
            text: root._fmt(root.position)
            font.pixelSize: 10
            color: Theme.textDisabled
        }
        Item { Layout.fillWidth: true }
        PlasmaComponents.Label {
            text: root._fmt(root.duration)
            font.pixelSize: 10
            color: Theme.textDisabled
        }
    }

    function _fmt(s) {
        var t = Math.max(0, Math.floor(s))
        return Math.floor(t / 60) + ":" + String(t % 60).padStart(2, "0")
    }
}
