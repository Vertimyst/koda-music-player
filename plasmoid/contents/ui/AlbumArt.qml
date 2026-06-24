import QtQuick 2.15
import org.kde.kirigami 2.20 as Kirigami

Item {
    id: root
    property string artSource: ""
    property real cornerRadius: 7

    property bool _useB: false

    onArtSourceChanged: {
        if (_useB) {
            imgA.source = artSource
            imgA.opacity = 1; imgB.opacity = 0
            _useB = false
        } else {
            imgB.source = artSource
            imgB.opacity = 1; imgA.opacity = 0
            _useB = true
        }
    }

    // Background placeholder
    Rectangle {
        anchors.fill: parent
        color: Theme.textHairline
        radius: root.cornerRadius
        antialiasing: true

        Kirigami.Icon {
            anchors.centerIn: parent
            source: "audio-x-generic"
            width: Math.floor(parent.width * 0.4)
            height: width
            opacity: 0.3
            visible: imgA.status !== Image.Ready && imgB.status !== Image.Ready
        }
    }

    Image {
        id: imgA
        anchors.fill: parent
        fillMode: Image.PreserveAspectCrop
        opacity: 1
        Behavior on opacity { NumberAnimation { duration: 300; easing.type: Easing.InOutQuad } }
    }

    Image {
        id: imgB
        anchors.fill: parent
        fillMode: Image.PreserveAspectCrop
        opacity: 0
        Behavior on opacity { NumberAnimation { duration: 300; easing.type: Easing.InOutQuad } }
    }

    // Rounded border overlay (visual corner masking + frame)
    Rectangle {
        anchors.fill: parent
        color: "transparent"
        radius: root.cornerRadius
        border.color: Theme.cardBorder
        border.width: 1
        antialiasing: true
    }
}
