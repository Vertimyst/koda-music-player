import QtQuick 2.15
import QtQuick.Layouts 1.15
import org.kde.plasma.components 3.0 as PlasmaComponents
import org.kde.plasma.plasma5support 2.0 as P5Support

Item {
    id: root

    signal expandToggled()

    implicitWidth:         280
    implicitHeight:         38
    clip:                  true

    Layout.fillWidth:      false
    Layout.minimumWidth:   160
    Layout.preferredWidth: 280
    Layout.maximumWidth:   360

    // Art and buttons: leave 8 px breathing room (4 px each side).
    readonly property real itemSize:  Math.max(18, Math.min(26, height - 8))
    readonly property real navBtnH:   Math.min(22, height - 8)
    readonly property real playBtnH:  Math.min(24, height - 8)

    // Two-line view when the widget is tall enough for title + artist + progress.
    // The info Item gets (height − 2*vMargin) px; two text lines need ≈ 27 px.
    readonly property real vMargin:      Math.min(4, Math.max(2, Math.round((height - 28) / 2)))
    readonly property bool showTwoLines: (height - 2 * vMargin) >= 28

    property bool   isPlaying: false
    readonly property string title:    npData.title    || ""
    readonly property string artist:   npData.artist   || ""
    readonly property real   position: npData.position || 0
    readonly property real   duration: npData.duration || 0
    property var npData: ({})

    onNpDataChanged: isPlaying = npData.isPlaying || false

    readonly property string trackLabel: {
        if (title.length > 0 && artist.length > 0) return title + "  —  " + artist
        return title.length > 0 ? title : "Kōda"
    }

    // ------------------------------------------------------------------
    // DBus — actions only (npData comes from main.qml via property binding)
    // ------------------------------------------------------------------

    P5Support.DataSource {
        id: cmd
        engine: "executable"
        connectedSources: []
        onNewData: function(src, data) { disconnectSource(src) }
    }

    function _dbus(method) {
        cmd.connectSource(
            "python3 -c \"import dbus; bus=dbus.SessionBus(); "
            + "obj=bus.get_object('net.koda.Player','/net/koda/Player'); "
            + "iface=dbus.Interface(obj,'net.koda.Player'); "
            + "iface." + method + "()\" 2>/dev/null #" + Date.now())
    }

    // ------------------------------------------------------------------
    // Strip
    // ------------------------------------------------------------------

    Rectangle {
        id: bg
        anchors.fill: parent
        radius: 6
        color: Theme.surfaceCard
        border.color: root.isPlaying ? Theme.accentBorder : "transparent"
        border.width: 1

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton
            onClicked: root.expandToggled()
        }

        // Album art — pinned to left, vertically centred on the widget.
        Rectangle {
            id: artRect
            anchors { left: bg.left; leftMargin: 8; verticalCenter: bg.verticalCenter }
            width: root.itemSize; height: root.itemSize
            radius: 3; color: Theme.textHairline

            Image {
                anchors.fill: parent
                source: root.npData.artUrlRemote || ""
                fillMode: Image.PreserveAspectCrop
                visible: status === Image.Ready
            }
        }

        // Transport controls — pinned to right, vertically centred on the widget.
        // Using a plain Row + direct width/height so Qt Quick's verticalCenter
        // anchor is the single source of truth; no Layout.alignment quirks.
        Row {
            id: btnRow
            anchors { right: bg.right; rightMargin: 8; verticalCenter: bg.verticalCenter }
            spacing: 0

            PlasmaComponents.ToolButton {
                width: root.navBtnH; height: root.navBtnH; padding: 0
                icon.name: "media-skip-backward"
                icon.width: Math.round(root.navBtnH * 0.6)
                icon.height: Math.round(root.navBtnH * 0.6)
                onClicked: root._dbus("Previous")
            }
            PlasmaComponents.ToolButton {
                width: root.playBtnH; height: root.playBtnH; padding: 0
                icon.name: root.isPlaying ? "media-playback-pause" : "media-playback-start"
                icon.width: Math.round(root.playBtnH * 0.65)
                icon.height: Math.round(root.playBtnH * 0.65)
                onClicked: { root.isPlaying = !root.isPlaying; root._dbus("PlayPause") }
            }
            PlasmaComponents.ToolButton {
                width: root.navBtnH; height: root.navBtnH; padding: 0
                icon.name: "media-skip-forward"
                icon.width: Math.round(root.navBtnH * 0.6)
                icon.height: Math.round(root.navBtnH * 0.6)
                onClicked: root._dbus("Next")
            }
        }

        // Info area — fills the space between art and buttons.
        Item {
            id: infoItem
            anchors {
                left: artRect.right;  leftMargin:   8
                right: btnRow.left;   rightMargin:  8
                top: bg.top;          topMargin:    root.vMargin
                bottom: bg.bottom;    bottomMargin: root.vMargin
            }
            clip: true

            // ── Two-line view (large panels) ─────────────────────────
            Column {
                visible: root.showTwoLines
                anchors { top: parent.top; left: parent.left; right: parent.right }
                spacing: 1

                Text {
                    width: parent.width
                    text: root.title.length > 0 ? root.title : "Kōda"
                    font.pixelSize: 11; font.weight: Font.DemiBold
                    color: Theme.textPrimary; elide: Text.ElideRight
                }
                Text {
                    width: parent.width
                    text: root.artist
                    font.pixelSize: 10; color: Theme.textMuted
                    elide: Text.ElideRight
                    visible: root.artist.length > 0
                }
            }

            // ── Single-line marquee (small panels) ───────────────────
            Item {
                id: marqueeClip
                visible: !root.showTwoLines
                anchors {
                    top: parent.top; left: parent.left; right: parent.right
                    bottom: progressBar.visible ? progressBar.top : parent.bottom
                    bottomMargin: progressBar.visible ? 3 : 0
                }
                clip: true

                Text {
                    id: marqueeText
                    anchors.verticalCenter: parent.verticalCenter
                    x: 0
                    text: root.trackLabel
                    font.pixelSize: 11; font.weight: Font.DemiBold
                    color: Theme.textPrimary

                    SequentialAnimation on x {
                        running: marqueeText.implicitWidth > marqueeClip.width && root.isPlaying
                        loops: Animation.Infinite
                        PauseAnimation  { duration: 1200 }
                        NumberAnimation {
                            from: 0
                            to:   -(marqueeText.implicitWidth - marqueeClip.width + 16)
                            duration: Math.max(2000, (marqueeText.implicitWidth - marqueeClip.width) * 30)
                            easing.type: Easing.Linear
                        }
                        PauseAnimation  { duration: 800 }
                        NumberAnimation { to: 0; duration: 0 }
                    }
                    onImplicitWidthChanged: if (implicitWidth <= marqueeClip.width) x = 0
                }
            }

            // Progress bar — always at the bottom of the info area
            Rectangle {
                id: progressBar
                anchors { bottom: parent.bottom; left: parent.left; right: parent.right }
                height: 3; radius: 2; color: Theme.textHairline
                visible: root.duration > 0

                Rectangle {
                    width: root.duration > 0
                           ? parent.width * Math.min(root.position / root.duration, 1) : 0
                    height: parent.height; radius: parent.radius
                    color: Theme.accent
                }
            }
        }
    }
}
