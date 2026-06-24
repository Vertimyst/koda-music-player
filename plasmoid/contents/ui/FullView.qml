import QtQuick 2.15
import QtQuick.Layouts 1.15
import org.kde.plasma.components 3.0 as PlasmaComponents
import org.kde.plasma.plasma5support 2.0 as P5Support

ColumnLayout {
    id: root
    anchors.fill: parent
    spacing: 0
    clip: true

    // Tell Plasma how big to make the popup
    Layout.minimumWidth:   320
    Layout.preferredWidth: 380
    Layout.minimumHeight:  440
    Layout.preferredHeight: 560

    // States: "checking" | "daemon-down" | "unauthenticated" | "auth-detecting" | "auth-failed" | "authenticated"
    property string authState: "checking"
    property string authError: ""
    property int authPollCount: 0
    readonly property int authPollMax: 15

    // Now-playing data shared across authenticated sub-views
    property var npData: ({})

    // Expanded window — runs as a separate process (koda-window) for correct app icon
    property bool _windowRunning: false

    P5Support.DataSource {
        id: windowLauncher; engine: "executable"; connectedSources: []
        onNewData: function(src, data) {
            root._windowRunning = false
            disconnectSource(src)
        }
    }

    function openFullWindow() {
        if (root._windowRunning) return
        root._windowRunning = true
        var script = Qt.resolvedUrl("../koda-window").toString().replace("file://", "")
        var cmd = "python3 " + script + " #" + Date.now()
        windowLauncher.connectSource(cmd)
    }

    // ------------------------------------------------------------------
    // DBus bridge (auth + now-playing polling)
    // ------------------------------------------------------------------

    P5Support.DataSource {
        id: runner
        engine: "executable"
        connectedSources: []

        onNewData: function(source, data) {
            var stdout = (data["stdout"] || "").trim()

            if (source.indexOf("GetAuthStatus") !== -1) {
                if (stdout === "DAEMON_DOWN") {
                    root.authState = "daemon-down"
                } else if (stdout === "true") {
                    authPollTimer.stop()
                    root.authState = "authenticated"
                } else if (root.authState !== "auth-detecting") {
                    root.authState = "unauthenticated"
                }
            } else if (source.indexOf("BeginAuth") !== -1) {
                if (stdout === "DAEMON_DOWN") {
                    root.authState = "daemon-down"
                } else {
                    root.authState = "auth-detecting"
                    root.authPollCount = 0
                    authPollTimer.restart()
                }
            }

            disconnectSource(source)
        }
    }

    function dbusRun(cmd) { runner.connectSource(cmd + " #" + Date.now()) }

    function dbusGetAuthStatus() {
        dbusRun("python3 -c \""
            + "import dbus; bus=dbus.SessionBus(); "
            + "obj=bus.get_object('net.koda.Player','/net/koda/Player'); "
            + "iface=dbus.Interface(obj,'net.koda.Player'); "
            + "print('true' if iface.GetAuthStatus() else 'false')"
            + "\" 2>/dev/null || echo DAEMON_DOWN")
    }

    function dbusBeginAuth() {
        root.authError = ""
        dbusRun("python3 -c \""
            + "import dbus; bus=dbus.SessionBus(); "
            + "obj=bus.get_object('net.koda.Player','/net/koda/Player'); "
            + "iface=dbus.Interface(obj,'net.koda.Player'); "
            + "print(iface.BeginAuth())"
            + "\" 2>/dev/null || echo DAEMON_DOWN")
    }

    Timer {
        id: authPollTimer
        interval: 2000
        repeat: true
        onTriggered: {
            if (root.authState === "authenticated") { stop(); return }
            root.authPollCount++
            if (root.authPollCount >= root.authPollMax) {
                stop()
                root.authState = "auth-failed"
                root.authError = "Could not detect a YouTube Music session.\n\nMake sure you are logged in to music.youtube.com in Firefox or Chrome, then try again."
                return
            }
            root.dbusGetAuthStatus()
        }
    }

    Component.onCompleted: root.dbusGetAuthStatus()

    // ------------------------------------------------------------------
    // Auth screens
    // ------------------------------------------------------------------

    Item {
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: root.authState !== "authenticated"

        ColumnLayout {
            anchors.centerIn: parent
            spacing: 16
            width: Math.min(parent.width - 48, 300)

            PlasmaComponents.BusyIndicator {
                Layout.alignment: Qt.AlignHCenter
                visible: root.authState === "checking" || root.authState === "auth-detecting"
                running: visible
            }

            PlasmaComponents.Label {
                Layout.alignment: Qt.AlignHCenter
                visible: root.authState !== "checking"
                text: {
                    switch (root.authState) {
                    case "daemon-down":     return "Daemon not running"
                    case "unauthenticated": return "Connect to YouTube Music"
                    case "auth-detecting":  return "Detecting session…"
                    case "auth-failed":     return "Sign-in required"
                    default: return ""
                    }
                }
                font.pixelSize: 15
                font.weight: Font.DemiBold
                horizontalAlignment: Text.AlignHCenter
            }

            PlasmaComponents.Label {
                Layout.alignment: Qt.AlignHCenter
                Layout.fillWidth: true
                visible: text.length > 0
                text: {
                    switch (root.authState) {
                    case "daemon-down":
                        return "Start the daemon:\nsystemctl --user start koda-daemon"
                    case "unauthenticated":
                        return "Log in to music.youtube.com in Firefox or Chrome, then click Connect."
                    case "auth-detecting":
                        return "Reading session from your browser…"
                    case "auth-failed":
                        return root.authError
                    default: return ""
                    }
                }
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
                opacity: 0.7
                font.pixelSize: 12
            }

            PlasmaComponents.Button {
                Layout.alignment: Qt.AlignHCenter
                visible: root.authState === "daemon-down"
                text: "Retry"
                onClicked: { root.authState = "checking"; root.dbusGetAuthStatus() }
            }

            PlasmaComponents.Button {
                Layout.alignment: Qt.AlignHCenter
                visible: root.authState === "unauthenticated" || root.authState === "auth-failed"
                text: "Connect YouTube Music"
                onClicked: root.dbusBeginAuth()
            }

            PlasmaComponents.Button {
                Layout.alignment: Qt.AlignHCenter
                visible: root.authState === "auth-detecting"
                text: "Cancel"
                onClicked: { authPollTimer.stop(); root.authState = "unauthenticated" }
            }
        }
    }

    // ------------------------------------------------------------------
    // Authenticated layout
    // ------------------------------------------------------------------

    ColumnLayout {
        id: authenticatedLayout
        visible: root.authState === "authenticated"
        Layout.fillWidth: true
        Layout.fillHeight: true
        spacing: 0

        // 2px accent bar
        Rectangle {
            Layout.fillWidth: true
            height: 2
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop { position: 0.5; color: Theme.accent }
                GradientStop { position: 1.0; color: "transparent" }
            }
        }

        // Now Playing section
        NowPlaying {
            id: nowPlayingPanel
            Layout.fillWidth: true
            npData: root.npData
        }

        // Divider
        Rectangle {
            Layout.fillWidth: true
            height: 1
            color: Theme.dividerAlt
        }

        // Tab bar: Queue | Search | Library | expand button
        RowLayout {
            Layout.fillWidth: true
            Layout.margins: 8
            spacing: 4

            Repeater {
                model: [
                    { label: "Queue",   idx: 0 },
                    { label: "Search",  idx: 1 },
                    { label: "Library", idx: 2 },
                ]

                PlasmaComponents.Button {
                    text: modelData.label
                    flat: contentStack.currentIndex !== modelData.idx
                    checked: contentStack.currentIndex === modelData.idx
                    onClicked: contentStack.currentIndex = modelData.idx
                }
            }

            Item { Layout.fillWidth: true }

            PlasmaComponents.ToolButton {
                icon.name: "view-fullscreen"
                icon.width: 16; icon.height: 16
                flat: true
                PlasmaComponents.ToolTip { text: "Open full window" }
                onClicked: root.openFullWindow()
            }
        }

        // Divider under tabs
        Rectangle {
            Layout.fillWidth: true
            height: 1
            color: Theme.divider
        }

        // Content stack — each child must be an Item so anchors work inside StackLayout
        StackLayout {
            id: contentStack
            Layout.fillWidth: true
            Layout.fillHeight: true
            currentIndex: 0

            // Tab 0: Queue
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                QueueView {
                    anchors.fill: parent
                    currentIndex: root.npData.currentPosition !== undefined ? root.npData.currentPosition : -1
                }
            }

            // Tab 1: Search
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                Loader {
                    id: searchLoader
                    anchors.fill: parent
                    source: root.authState === "authenticated" ? "SearchView.qml" : ""
                }
            }

            // Tab 2: Library
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                Loader {
                    id: libraryLoader
                    anchors.fill: parent
                    // Load lazily on first visit; stays mounted once loaded
                    source: contentStack.currentIndex === 2 && root.authState === "authenticated"
                            ? "LibraryView.qml" : ""
                }
            }
        }
    }
}
