import QtQuick 2.15
import QtQuick.Layouts 1.15
import org.kde.plasma.components 3.0 as PlasmaComponents
import org.kde.plasma.plasma5support 2.0 as P5Support

ColumnLayout {
    id: root
    spacing: 0

    // Set by parent (FullView polls every 1s)
    property var npData: ({})

    // Smooth seek bar: interpolate position between polls
    property real localPos: 0
    property bool isPlaying: false
    readonly property real duration: npData.duration || 0

    onNpDataChanged: {
        isPlaying = npData.isPlaying || false
        var p = npData.position || 0
        if (Math.abs(p - localPos) > 2)
            localPos = p
    }

    Timer {
        interval: 250
        repeat: true
        running: root.isPlaying
        onTriggered: root.localPos = Math.min(root.localPos + 0.25, root.duration)
    }

    // ------------------------------------------------------------------
    // DBus fire-and-forget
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

    function seek(pos) {
        root.localPos = pos
        cmd.connectSource(
            "python3 -c \"import dbus; bus=dbus.SessionBus(); "
            + "obj=bus.get_object('net.koda.Player','/net/koda/Player'); "
            + "iface=dbus.Interface(obj,'net.koda.Player'); "
            + "iface.Seek(" + pos.toFixed(3) + ")\" 2>/dev/null #seek" + Date.now())
    }

    // ------------------------------------------------------------------
    // Art + track info
    // ------------------------------------------------------------------

    RowLayout {
        Layout.fillWidth: true
        Layout.margins: 14
        spacing: 14

        AlbumArt {
            width: 74; height: 74
            cornerRadius: 7
            artSource: npData.artUrlRemote || npData.artUrl || ""
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 3

            PlasmaComponents.Label {
                Layout.fillWidth: true
                text: npData.title || "Not playing"
                font.pixelSize: 15
                font.weight: Font.DemiBold
                color: Theme.textPrimary
                elide: Text.ElideRight
            }

            PlasmaComponents.Label {
                Layout.fillWidth: true
                text: npData.artist || ""
                font.pixelSize: 11
                color: Theme.textMuted
                elide: Text.ElideRight
            }

            PlasmaComponents.Label {
                Layout.fillWidth: true
                text: npData.album || ""
                font.pixelSize: 11
                color: Theme.textFaint
                elide: Text.ElideRight
            }
        }
    }

    // ------------------------------------------------------------------
    // Seek bar
    // ------------------------------------------------------------------

    SeekBar {
        Layout.fillWidth: true
        Layout.leftMargin: 14
        Layout.rightMargin: 14
        Layout.bottomMargin: 8
        position: root.localPos
        duration: root.duration
        onSeekRequested: function(pos) { root.seek(pos) }
    }

    // ------------------------------------------------------------------
    // Transport controls
    // ------------------------------------------------------------------

    RowLayout {
        Layout.fillWidth: true
        Layout.leftMargin: 8
        Layout.rightMargin: 8
        Layout.bottomMargin: 8
        spacing: 2

        Item { Layout.fillWidth: true }

        PlasmaComponents.ToolButton {
            icon.name: "media-playlist-shuffle"
            icon.width: 15; icon.height: 15
            opacity: npData.shuffle ? 1.0 : 0.4
            onClicked: root._dbus("ToggleShuffle")
        }

        PlasmaComponents.ToolButton {
            icon.name: "media-skip-backward"
            icon.width: 21; icon.height: 21
            onClicked: root._dbus("Previous")
        }

        Rectangle {
            width: 44; height: 44
            radius: 22
            color: Theme.accent
            antialiasing: true

            PlasmaComponents.ToolButton {
                anchors.centerIn: parent
                width: 44; height: 44
                icon.name: root.isPlaying ? "media-playback-pause" : "media-playback-start"
                icon.width: 22; icon.height: 22
                onClicked: { root.isPlaying = !root.isPlaying; root._dbus("PlayPause") }

                background: Rectangle {
                    color: parent.pressed  ? Qt.rgba(0, 0, 0, 0.15)
                         : parent.hovered ? Qt.rgba(0, 0, 0, 0.08)
                         : "transparent"
                    radius: 22
                }
            }
        }

        PlasmaComponents.ToolButton {
            icon.name: "media-skip-forward"
            icon.width: 21; icon.height: 21
            onClicked: root._dbus("Next")
        }

        PlasmaComponents.ToolButton {
            icon.name: npData.loopStatus === "Track" ? "media-playlist-repeat-song"
                                                     : "media-playlist-repeat"
            icon.width: 15; icon.height: 15
            opacity: npData.loopStatus !== "None" ? 1.0 : 0.4
            onClicked: root._dbus("CycleRepeat")
        }

        Item { Layout.fillWidth: true }
    }

    // ------------------------------------------------------------------
    // Volume
    // ------------------------------------------------------------------

    RowLayout {
        Layout.fillWidth: true
        Layout.leftMargin: 14
        Layout.rightMargin: 14
        Layout.bottomMargin: 12
        spacing: 8

        PlasmaComponents.ToolButton {
            icon.name: "audio-volume-high"
            icon.width: 16; icon.height: 16
            opacity: 0.6
        }

        PlasmaComponents.Slider {
            Layout.fillWidth: true
            from: 0; to: 1
            value: npData.volume !== undefined ? npData.volume : 1.0
            onMoved: {
                cmd.connectSource(
                    "python3 -c \"import dbus; bus=dbus.SessionBus(); "
                    + "obj=bus.get_object('net.koda.Player','/net/koda/Player'); "
                    + "iface=dbus.Interface(obj,'net.koda.Player'); "
                    + "iface.SetVolume(" + value.toFixed(3) + ")\" 2>/dev/null #vol" + Date.now())
            }
        }
    }
}
