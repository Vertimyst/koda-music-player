import QtQuick 2.15
import QtQuick.Layouts 1.15
import org.kde.plasma.components 3.0 as PlasmaComponents
import org.kde.kirigami 2.20 as Kirigami

Item {
    id: root

    property var trackData: ({})
    signal addClicked()

    implicitHeight: 56
    implicitWidth: 200

    // Hover highlight
    Rectangle {
        anchors.fill: parent
        color: hoverArea.containsMouse ? Qt.rgba(1, 1, 1, 0.06) : "transparent"
        radius: 4
    }

    MouseArea {
        id: hoverArea
        anchors.fill: parent
        hoverEnabled: true
        onDoubleClicked: root.addClicked()
    }

    RowLayout {
        anchors {
            left: parent.left; right: parent.right
            verticalCenter: parent.verticalCenter
            leftMargin: 8; rightMargin: 8
        }
        spacing: 10

        // Album art thumbnail
        Rectangle {
            width: 40
            height: 40
            radius: 4
            color: "#3D4248"

            Image {
                anchors.fill: parent
                anchors.margins: 0
                source: trackData.artUrlRemote || ""
                fillMode: Image.PreserveAspectCrop
                layer.enabled: true
                layer.effect: null
                visible: source.toString().length > 0

                Rectangle {
                    anchors.fill: parent
                    color: "transparent"
                    radius: 4
                    border.color: Qt.rgba(1, 1, 1, 0.07)
                    border.width: 1
                }
            }

            Kirigami.Icon {
                anchors.centerIn: parent
                source: "audio-x-generic"
                width: 20; height: 20
                opacity: 0.4
                visible: !(trackData.artUrlRemote)
            }
        }

        // Track info
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 2

            PlasmaComponents.Label {
                Layout.fillWidth: true
                text: trackData.title || ""
                font.pixelSize: 13
                font.weight: Font.Medium
                elide: Text.ElideRight
            }

            PlasmaComponents.Label {
                Layout.fillWidth: true
                text: {
                    var parts = []
                    if (trackData.artist) parts.push(trackData.artist)
                    if (trackData.album)  parts.push(trackData.album)
                    return parts.join(" · ")
                }
                font.pixelSize: 11
                opacity: 0.6
                elide: Text.ElideRight
            }
        }

        // Duration
        PlasmaComponents.Label {
            text: {
                var d = trackData.duration || 0
                if (!d) return ""
                var m = Math.floor(d / 60)
                var s = String(d % 60).padStart(2, "0")
                return m + ":" + s
            }
            font.pixelSize: 11
            opacity: 0.5
        }

        // Add to queue button
        PlasmaComponents.ToolButton {
            id: addBtn
            visible: (trackData.videoId || "").length > 0
            icon.name: "media-playlist-append"
            onClicked: root.addClicked()

            PlasmaComponents.ToolTip {
                text: "Add to queue"
                visible: addBtn.hovered
            }
        }
    }
}
