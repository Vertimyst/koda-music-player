import QtQuick 2.15
import QtQuick.Layouts 1.15
import org.kde.plasma.components 3.0 as PlasmaComponents
import org.kde.plasma.plasma5support 2.0 as P5Support

ColumnLayout {
    id: root
    spacing: 0
    clip: true

    property string activeTab: "liked"   // "liked" | "playlists"
    property bool isLoading: false
    property var items: []

    // ------------------------------------------------------------------
    // DBus
    // ------------------------------------------------------------------

    P5Support.DataSource {
        id: libRunner
        engine: "executable"
        connectedSources: []
        onNewData: function(src, data) {
            var out = (data["stdout"] || "").trim()
            root.isLoading = false
            try { root.items = JSON.parse(out) } catch(e) { root.items = [] }
            disconnectSource(src)
        }
    }

    P5Support.DataSource {
        id: cmd
        engine: "executable"
        connectedSources: []
        onNewData: function(src, data) { disconnectSource(src) }
    }

    // Separate runner for playlist loading so we can track its completion
    P5Support.DataSource {
        id: plRunner
        engine: "executable"
        connectedSources: []
        onNewData: function(src, data) {
            root.loadingPlaylistId = ""
            disconnectSource(src)
        }
    }

    // Tracks which playlist is currently being loaded (empty = none)
    property string loadingPlaylistId: ""

    function load() {
        root.isLoading = true
        root.items = []
        libRunner.connectSource(
            "python3 -c \"import dbus,json; bus=dbus.SessionBus(); "
            + "obj=bus.get_object('net.koda.Player','/net/koda/Player'); "
            + "iface=dbus.Interface(obj,'net.koda.Player'); "
            + "print(iface.GetLibrary('" + root.activeTab + "'))"
            + "\" 2>/dev/null || echo '[]'"
            + " #lib" + Date.now())
    }

    function addToQueue(videoId) {
        cmd.connectSource(
            "python3 -c \"import dbus; bus=dbus.SessionBus(); "
            + "obj=bus.get_object('net.koda.Player','/net/koda/Player'); "
            + "iface=dbus.Interface(obj,'net.koda.Player'); "
            + "iface.AddToQueue('" + videoId + "')"
            + "\" 2>/dev/null #atq" + Date.now())
    }

    function addPlaylistToQueue(playlistId) {
        if (root.loadingPlaylistId !== "") return   // already loading one
        root.loadingPlaylistId = playlistId
        plRunner.connectSource(
            "python3 -c \"import dbus; bus=dbus.SessionBus(); "
            + "obj=bus.get_object('net.koda.Player','/net/koda/Player'); "
            + "iface=dbus.Interface(obj,'net.koda.Player'); "
            + "iface.AddPlaylistToQueue('" + playlistId + "')"
            + "\" 2>/dev/null #pl" + Date.now())
    }

    onActiveTabChanged: root.load()
    Component.onCompleted: root.load()

    // ------------------------------------------------------------------
    // Tab bar
    // ------------------------------------------------------------------

    RowLayout {
        Layout.fillWidth: true
        Layout.leftMargin: 8; Layout.rightMargin: 8
        Layout.topMargin: 8; Layout.bottomMargin: 4
        spacing: 4

        Repeater {
            model: [
                { label: "Liked Songs", value: "liked" },
                { label: "Playlists",   value: "playlists" },
            ]

            PlasmaComponents.Button {
                text:    modelData.label
                flat:    root.activeTab !== modelData.value
                checked: root.activeTab === modelData.value
                onClicked: root.activeTab = modelData.value
            }
        }

        Item { Layout.fillWidth: true }

        PlasmaComponents.ToolButton {
            icon.name: "view-refresh"
            icon.width: 14; icon.height: 14
            flat: true
            onClicked: root.load()
        }
    }

    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.divider }

    // ------------------------------------------------------------------
    // Loading / empty states
    // ------------------------------------------------------------------

    PlasmaComponents.BusyIndicator {
        Layout.alignment: Qt.AlignHCenter
        Layout.topMargin: 32
        visible: root.isLoading
        running: visible
    }

    PlasmaComponents.Label {
        Layout.alignment: Qt.AlignHCenter
        Layout.topMargin: 32
        visible: !root.isLoading && root.items.length === 0
        text: root.activeTab === "liked" ? "No liked songs yet"
                                         : "No playlists found"
        opacity: 0.45; font.pixelSize: 13
    }

    // ------------------------------------------------------------------
    // Results
    // ------------------------------------------------------------------

    PlasmaComponents.ScrollView {
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: !root.isLoading && root.items.length > 0

        ListView {
            id: listView
            model: root.items
            spacing: 0
            clip: true

            delegate: root.activeTab === "liked" ? songDelegate : playlistDelegate

            Component {
                id: songDelegate
                TrackCard {
                    width: listView.width
                    trackData: modelData
                    onAddClicked: root.addToQueue(modelData.videoId || "")
                }
            }

            Component {
                id: playlistDelegate
                Rectangle {
                    id: plRow
                    width: listView.width
                    height: 52

                    readonly property bool isLoading: root.loadingPlaylistId === (modelData.playlistId || "")
                    color: plHover.containsMouse ? Qt.rgba(1, 1, 1, 0.04) : "transparent"

                    RowLayout {
                        anchors { fill: parent; leftMargin: 12; rightMargin: 8 }
                        spacing: 10

                        Rectangle {
                            width: 36; height: 36; radius: 3
                            color: Theme.textHairline

                            Image {
                                anchors.fill: parent
                                source: modelData.artUrlRemote || ""
                                fillMode: Image.PreserveAspectCrop
                                visible: status === Image.Ready
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            PlasmaComponents.Label {
                                Layout.fillWidth: true
                                text: modelData.title || ""
                                font.pixelSize: 13; font.weight: Font.Medium
                                color: Theme.textPrimary; elide: Text.ElideRight
                            }

                            PlasmaComponents.Label {
                                Layout.fillWidth: true
                                text: {
                                    var c = modelData.count || 0
                                    return c > 0 ? c + " tracks" : "Playlist"
                                }
                                font.pixelSize: 10; color: Theme.textMuted
                                elide: Text.ElideRight
                            }
                        }

                        // Add to queue button (shows spinner while loading)
                        PlasmaComponents.BusyIndicator {
                            visible: plRow.isLoading
                            running: visible
                            Layout.preferredWidth: 28; Layout.preferredHeight: 28
                        }

                        PlasmaComponents.ToolButton {
                            visible: !plRow.isLoading
                            icon.name: "list-add"
                            icon.width: 16; icon.height: 16
                            flat: true
                            PlasmaComponents.ToolTip { text: "Add all to queue" }
                            onClicked: root.addPlaylistToQueue(modelData.playlistId || "")
                        }
                    }

                    MouseArea {
                        id: plHover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        // Click anywhere on the row (not on the button) to queue
                        onClicked: {
                            if (mouseX < parent.width - 44)
                                root.addPlaylistToQueue(modelData.playlistId || "")
                        }
                    }
                }
            }
        }
    }
}
