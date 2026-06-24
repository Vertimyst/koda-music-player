import QtQuick 2.15
import org.kde.plasma.plasmoid 2.0
import org.kde.plasma.plasma5support 2.0 as P5Support

PlasmoidItem {
    id: root

    // Single source of truth for now-playing data, shared with all child views.
    // Having one poller here instead of one per view eliminates redundant subprocess spawns.
    property var npData: ({})
    property bool _npPending: false

    P5Support.DataSource {
        id: npRunner
        engine: "executable"
        connectedSources: []
        onNewData: function(src, data) {
            root._npPending = false
            var out = (data["stdout"] || "").trim()
            try { root.npData = JSON.parse(out) } catch(e) {}
            disconnectSource(src)
        }
    }

    // Immediately re-poll when the user opens the popup or expanded window.
    onExpandedChanged: {
        if (root.expanded) { root._npPending = false; npPollTimer.restart() }
    }

    Timer {
        id: npPollTimer
        // Poll at 2s whenever any UI is open or music is playing; back off to 8s when truly idle.
        interval: (root.npData.isPlaying || root.expanded) ? 2000 : 8000
        repeat: true; running: true; triggeredOnStart: true
        onTriggered: {
            if (root._npPending) return
            root._npPending = true
            npRunner.connectSource(
                "python3 -c \"import dbus,json; bus=dbus.SessionBus(); "
                + "obj=bus.get_object('net.koda.Player','/net/koda/Player'); "
                + "iface=dbus.Interface(obj,'net.koda.Player'); "
                + "print(iface.GetNowPlaying())"
                + "\" 2>/dev/null || echo '{}'"
                + " #np" + Date.now())
        }
    }

    // Safety valve: if a subprocess hangs and never fires onNewData,
    // _npPending would stay true forever and polling would silently stop.
    Timer {
        interval: 15000
        repeat: false
        running: root._npPending
        onTriggered: root._npPending = false
    }

    // Toggle the popup when the compact strip signals a non-button click.
    compactRepresentation: CompactView {
        npData: root.npData
        onExpandToggled: root.expanded = !root.expanded
    }

    fullRepresentation: FullView {
        npData: root.npData
    }
}
