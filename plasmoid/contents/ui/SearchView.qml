import QtQuick 2.15
import QtQuick.Layouts 1.15
import org.kde.plasma.components 3.0 as PlasmaComponents
import org.kde.plasma.plasma5support 2.0 as P5Support

ColumnLayout {
    id: root
    anchors.fill: parent
    spacing: 0
    clip: true

    property string filterType: "songs"
    property bool isLoading: false
    property var results: []

    // ------------------------------------------------------------------
    // DBus bridge
    // ------------------------------------------------------------------

    P5Support.DataSource {
        id: runner
        engine: "executable"
        connectedSources: []

        onNewData: function(source, data) {
            var stdout = (data["stdout"] || "").trim()
            if (source.indexOf("Search") !== -1) {
                root.isLoading = false
                try {
                    root.results = JSON.parse(stdout)
                } catch(e) {
                    root.results = []
                }
            }
            disconnectSource(source)
        }
    }

    P5Support.DataSource {
        id: cmdSource
        engine: "executable"
        connectedSources: []
        onNewData: function(src, data) { disconnectSource(src) }
    }

    function doSearch() {
        var q = searchField.text.trim()
        if (q.length === 0) { root.results = []; return }
        root.isLoading = true
        var escaped = q.replace(/\\/g, "\\\\").replace(/"/g, '\\"')
        runner.connectSource("python3 -c \""
            + "import dbus,json; bus=dbus.SessionBus(); "
            + "obj=bus.get_object('net.koda.Player','/net/koda/Player'); "
            + "iface=dbus.Interface(obj,'net.koda.Player'); "
            + "print(iface.Search('" + escaped + "','" + root.filterType + "'))"
            + "\" 2>/dev/null || echo '[]'"
            + " #Search" + Date.now())
    }

    function addToQueue(videoId) {
        cmdSource.connectSource("python3 -c \""
            + "import dbus; bus=dbus.SessionBus(); "
            + "obj=bus.get_object('net.koda.Player','/net/koda/Player'); "
            + "iface=dbus.Interface(obj,'net.koda.Player'); "
            + "iface.AddToQueue('" + videoId + "')"
            + "\" 2>/dev/null"
            + " #atq" + Date.now())
    }

    // ------------------------------------------------------------------
    // Search bar
    // ------------------------------------------------------------------

    RowLayout {
        Layout.fillWidth: true
        Layout.margins: 8
        spacing: 6

        PlasmaComponents.TextField {
            id: searchField
            Layout.fillWidth: true
            placeholderText: "Search YouTube Music…"
            clearButtonShown: true

            onTextChanged: debounceTimer.restart()
            Keys.onReturnPressed: { debounceTimer.stop(); root.doSearch() }
        }
    }

    Timer {
        id: debounceTimer
        interval: 300
        onTriggered: root.doSearch()
    }

    // Filter tabs
    RowLayout {
        Layout.fillWidth: true
        Layout.leftMargin: 8
        Layout.rightMargin: 8
        Layout.bottomMargin: 4
        spacing: 4

        Repeater {
            model: [
                { label: "Songs",  value: "songs" },
                { label: "Albums", value: "albums" },
                { label: "All",    value: "all" },
            ]

            PlasmaComponents.Button {
                text: modelData.label
                flat: root.filterType !== modelData.value
                checked: root.filterType === modelData.value
                onClicked: {
                    root.filterType = modelData.value
                    if (searchField.text.trim().length > 0) root.doSearch()
                }
            }
        }

        Item { Layout.fillWidth: true }
    }

    // ------------------------------------------------------------------
    // Results
    // ------------------------------------------------------------------

    PlasmaComponents.BusyIndicator {
        Layout.alignment: Qt.AlignHCenter
        Layout.topMargin: 24
        visible: root.isLoading
        running: visible
    }

    PlasmaComponents.Label {
        Layout.alignment: Qt.AlignHCenter
        Layout.topMargin: 24
        visible: !root.isLoading && root.results.length === 0 && searchField.text.trim().length > 0
        text: "No results"
        opacity: 0.5
        font.pixelSize: 13
    }

    PlasmaComponents.Label {
        Layout.alignment: Qt.AlignHCenter
        Layout.topMargin: 24
        visible: !root.isLoading && root.results.length === 0 && searchField.text.trim().length === 0
        text: "Search for songs, albums, or artists"
        opacity: 0.4
        font.pixelSize: 13
    }

    PlasmaComponents.ScrollView {
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: !root.isLoading && root.results.length > 0

        ListView {
            id: resultsList
            model: root.results
            clip: true
            spacing: 0

            delegate: TrackCard {
                width: resultsList.width
                trackData: modelData
                onAddClicked: root.addToQueue(modelData.videoId || "")
            }
        }
    }
}
