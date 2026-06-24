import QtQuick 2.15
import QtQuick.Layouts 1.15
import org.kde.plasma.components 3.0 as PlasmaComponents
import org.kde.plasma.plasma5support 2.0 as P5Support

ColumnLayout {
    id: root
    spacing: 0
    clip: true

    property int currentIndex: -1
    property var queue: []
    property bool _pending: false

    P5Support.DataSource {
        id: qRunner
        engine: "executable"
        connectedSources: []
        onNewData: function(src, data) {
            root._pending = false
            var out = (data["stdout"] || "").trim()
            try { root.queue = JSON.parse(out) } catch(e) { root.queue = [] }
            disconnectSource(src)
        }
    }

    P5Support.DataSource {
        id: cmd
        engine: "executable"
        connectedSources: []
        onNewData: function(src, data) {
            disconnectSource(src)
            root.refresh()
        }
    }

    function refresh() {
        if (root._pending) return
        root._pending = true
        qRunner.connectSource(
            "python3 -c \"import dbus,json; bus=dbus.SessionBus(); "
            + "obj=bus.get_object('net.koda.Player','/net/koda/Player'); "
            + "iface=dbus.Interface(obj,'net.koda.Player'); "
            + "print(iface.GetQueue())\" 2>/dev/null || echo '[]'"
            + " #q" + Date.now())
    }

    function removeTrack(pos) {
        cmd.connectSource(
            "python3 -c \"import dbus; bus=dbus.SessionBus(); "
            + "obj=bus.get_object('net.koda.Player','/net/koda/Player'); "
            + "iface=dbus.Interface(obj,'net.koda.Player'); "
            + "iface.RemoveFromQueue(" + pos + ")\" 2>/dev/null #rm" + Date.now())
    }

    function clearQueue() {
        cmd.connectSource(
            "python3 -c \"import dbus; bus=dbus.SessionBus(); "
            + "obj=bus.get_object('net.koda.Player','/net/koda/Player'); "
            + "iface=dbus.Interface(obj,'net.koda.Player'); "
            + "iface.ClearQueue()\" 2>/dev/null #cl" + Date.now())
    }

    function jumpTo(pos) {
        cmd.connectSource(
            "python3 -c \"import dbus; bus=dbus.SessionBus(); "
            + "obj=bus.get_object('net.koda.Player','/net/koda/Player'); "
            + "iface=dbus.Interface(obj,'net.koda.Player'); "
            + "iface.JumpTo(" + pos + ")\" 2>/dev/null #jt" + Date.now())
    }

    Timer {
        interval: 8000
        repeat: true
        // Only poll while the queue panel is actually on screen.
        // StackLayout sets visible=false for non-current tabs; Plasma also
        // hides the fullRepresentation when the popup is closed.
        running: root.visible
        triggeredOnStart: true
        onTriggered: root.refresh()
    }

    // Header
    RowLayout {
        Layout.fillWidth: true
        Layout.topMargin: 6
        Layout.leftMargin: 10
        Layout.rightMargin: 6
        Layout.bottomMargin: 6

        PlasmaComponents.Label {
            text: root.queue.length > 0 ? root.queue.length + " tracks" : "Queue empty"
            font.pixelSize: 11
            font.weight: Font.DemiBold
            color: Theme.textMuted
        }

        Item { Layout.fillWidth: true }

        PlasmaComponents.ToolButton {
            text: "Clear all"
            font.pixelSize: 11
            visible: root.queue.length > 0
            onClicked: root.clearQueue()
        }
    }

    Rectangle {
        Layout.fillWidth: true
        height: 1
        color: Theme.divider
    }

    // Empty state
    Item {
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: root.queue.length === 0

        PlasmaComponents.Label {
            anchors.centerIn: parent
            text: "Add tracks from Search"
            opacity: 0.35
            font.pixelSize: 13
        }
    }

    // Queue list
    PlasmaComponents.ScrollView {
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: root.queue.length > 0

        ListView {
            id: listView
            model: root.queue
            spacing: 0
            clip: true

            delegate: Rectangle {
                id: del
                width: listView.width
                height: 52

                readonly property bool isCurrent: index === root.currentIndex

                color: del.isCurrent  ? Theme.accentTint
                     : delHover.containsMouse ? Qt.rgba(1, 1, 1, 0.04)
                     : "transparent"

                // Current track left accent bar
                Rectangle {
                    visible: del.isCurrent
                    width: 2; height: parent.height
                    color: Theme.accent
                }

                RowLayout {
                    anchors { fill: parent; leftMargin: 10; rightMargin: 6 }
                    spacing: 8

                    // Index number
                    PlasmaComponents.Label {
                        text: index + 1
                        font.pixelSize: 10
                        color: Theme.textDisabled
                        width: 18
                        horizontalAlignment: Text.AlignRight
                    }

                    // Thumbnail
                    Rectangle {
                        width: 36; height: 36
                        radius: 3
                        color: Theme.textHairline

                        Image {
                            anchors.fill: parent
                            source: modelData.artUrlRemote || ""
                            fillMode: Image.PreserveAspectCrop
                            visible: status === Image.Ready
                        }
                    }

                    // Title + artist
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        PlasmaComponents.Label {
                            Layout.fillWidth: true
                            text: modelData.title || ""
                            font.pixelSize: 12
                            font.weight: Font.Medium
                            color: Theme.textPrimary
                            elide: Text.ElideRight
                        }

                        PlasmaComponents.Label {
                            Layout.fillWidth: true
                            text: modelData.artist || ""
                            font.pixelSize: 10
                            color: Theme.textMuted
                            elide: Text.ElideRight
                        }
                    }

                    // Duration
                    PlasmaComponents.Label {
                        text: {
                            var d = modelData.duration || 0
                            if (!d) return ""
                            return Math.floor(d / 60) + ":" + String(Math.floor(d % 60)).padStart(2, "0")
                        }
                        font.pixelSize: 10
                        color: Theme.textDisabled
                    }

                    // Remove button (appears on hover)
                    PlasmaComponents.ToolButton {
                        icon.name: "list-remove"
                        icon.width: 14; icon.height: 14
                        opacity: delHover.containsMouse ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 80 } }
                        onClicked: root.removeTrack(index)
                    }
                }

                MouseArea {
                    id: delHover
                    anchors.fill: parent
                    hoverEnabled: true
                    // Leave space for the remove button on the right
                    onClicked: {
                        if (mouseX < parent.width - 40)
                            root.jumpTo(index)
                    }
                }
            }
        }
    }
}
