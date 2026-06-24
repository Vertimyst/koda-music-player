import QtQuick 2.15
import QtQuick.Layouts 1.15
import QtQuick.Window
import QtQuick.Effects
import org.kde.plasma.components 3.0 as PlasmaComponents
import org.kde.plasma.plasma5support 2.0 as P5Support
import org.kde.kirigami 2.20 as Kirigami

Window {
    id: win
    title: npData.album ? "Kōda — " + npData.album : "Kōda"
    width: 900; height: 620
    minimumWidth: 700; minimumHeight: 480
    visible: true
    color: "#0D0B12"
    flags: Qt.Window

    // ── State ──────────────────────────────────────────────────────────────
    property var  npData:    ({})
    property real localPos:  0
    property int  currentNav: 0     // 0 = Queue/Home, 1 = Search, 2 = Library
    property int  rightTab:   0     // 0 = Queue, 1 = Related, 2 = Lyrics

    property bool isPlaying: false
    readonly property real duration: npData.duration || 0

    onNpDataChanged: {
        isPlaying = npData.isPlaying || false
        var p = npData.position || 0
        if (Math.abs(p - localPos) > 2) localPos = p
    }

    Timer {
        interval: 250; repeat: true; running: win.isPlaying && win.visible
        onTriggered: win.localPos = Math.min(win.localPos + 0.25, win.duration)
    }

    // ── Now-playing poller ─────────────────────────────────────────────────
    property bool _npPending: false

    P5Support.DataSource {
        id: npRunner; engine: "executable"; connectedSources: []
        onNewData: function(src, data) {
            win._npPending = false
            var out = (data["stdout"] || "").trim()
            try { win.npData = JSON.parse(out) } catch(e) {}
            disconnectSource(src)
        }
    }
    Timer {
        interval: win.isPlaying ? 2000 : 8000
        repeat: true; running: win.visible; triggeredOnStart: true
        onTriggered: {
            if (win._npPending) return
            win._npPending = true
            npRunner.connectSource(
                "python3 -c \"import dbus,json; bus=dbus.SessionBus(); "
                + "obj=bus.get_object('net.koda.Player','/net/koda/Player'); "
                + "iface=dbus.Interface(obj,'net.koda.Player'); "
                + "print(iface.GetNowPlaying())\" 2>/dev/null || echo '{}'"
                + " #np" + Date.now())
        }
    }
    Timer { interval: 15000; repeat: false; running: win._npPending
            onTriggered: win._npPending = false }

    // ── DBus actions ───────────────────────────────────────────────────────
    P5Support.DataSource {
        id: cmd; engine: "executable"; connectedSources: []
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
        win.localPos = pos
        cmd.connectSource(
            "python3 -c \"import dbus; bus=dbus.SessionBus(); "
            + "obj=bus.get_object('net.koda.Player','/net/koda/Player'); "
            + "iface=dbus.Interface(obj,'net.koda.Player'); "
            + "iface.Seek(" + pos.toFixed(3) + ")\" 2>/dev/null #sk" + Date.now())
    }
    function jumpTo(queueIdx) {
        cmd.connectSource(
            "python3 -c \"import dbus; bus=dbus.SessionBus(); "
            + "obj=bus.get_object('net.koda.Player','/net/koda/Player'); "
            + "iface=dbus.Interface(obj,'net.koda.Player'); "
            + "iface.JumpTo(" + queueIdx + ")\" 2>/dev/null #jt" + Date.now())
        refreshQueue()
    }
    function removeTrack(queueIdx) {
        cmd.connectSource(
            "python3 -c \"import dbus; bus=dbus.SessionBus(); "
            + "obj=bus.get_object('net.koda.Player','/net/koda/Player'); "
            + "iface=dbus.Interface(obj,'net.koda.Player'); "
            + "iface.RemoveFromQueue(" + queueIdx + ")\" 2>/dev/null #rm" + Date.now())
        refreshQueue()
    }

    // ── Queue data ─────────────────────────────────────────────────────────
    property var  queue: []
    property bool _qPending: false

    P5Support.DataSource {
        id: qRunner; engine: "executable"; connectedSources: []
        onNewData: function(src, data) {
            win._qPending = false
            try { win.queue = JSON.parse((data["stdout"] || "").trim()) } catch(e) { win.queue = [] }
            disconnectSource(src)
        }
    }
    function refreshQueue() {
        if (win._qPending) return
        win._qPending = true
        qRunner.connectSource(
            "python3 -c \"import dbus,json; bus=dbus.SessionBus(); "
            + "obj=bus.get_object('net.koda.Player','/net/koda/Player'); "
            + "iface=dbus.Interface(obj,'net.koda.Player'); "
            + "print(iface.GetQueue())\" 2>/dev/null || echo '[]' #q" + Date.now())
    }
    Timer {
        interval: 8000; repeat: true; triggeredOnStart: true
        running: win.visible && win.currentNav === 0 && win.rightTab === 0
        onTriggered: win.refreshQueue()
    }

    // ── Background: blurred album art ambient ──────────────────────────────
    Image {
        id: bgSource; anchors.fill: parent
        source: win.npData.artUrlRemote || win.npData.artUrl || ""
        fillMode: Image.PreserveAspectCrop
        visible: false; layer.enabled: true
    }
    MultiEffect {
        source: bgSource; anchors.fill: parent
        blurEnabled: true; blur: 1.0; blurMax: 96
        brightness: -0.1; saturation: 0.6; opacity: 0.35
    }
    // Gradient overlay — heavier on the right so queue text stays readable
    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0;  color: Qt.rgba(0.05, 0.04, 0.08, 0.50) }
            GradientStop { position: 0.28; color: Qt.rgba(0.05, 0.04, 0.08, 0.68) }
            GradientStop { position: 1.0;  color: Qt.rgba(0.04, 0.03, 0.06, 0.86) }
        }
    }

    // ── Main layout ────────────────────────────────────────────────────────
    RowLayout {
        anchors.fill: parent; spacing: 0

        // ── Left panel (220 px) ────────────────────────────────────────────
        Item {
            Layout.preferredWidth: 220; Layout.fillHeight: true

            ColumnLayout {
                anchors {
                    fill: parent
                    topMargin: 16; bottomMargin: 14; leftMargin: 16; rightMargin: 16
                }
                spacing: 0

                // Header row: YouTube Music brand
                RowLayout {
                    Layout.fillWidth: true; Layout.bottomMargin: 16; spacing: 8
                    Rectangle {
                        width: 26; height: 26; radius: 6; color: "#FF0000"
                        Text {
                            anchors.centerIn: parent; text: "▶"
                            color: "white"; font.pixelSize: 10; font.weight: Font.Bold
                        }
                    }
                    Text {
                        text: "YT Music"
                        font.pixelSize: 13; font.weight: Font.DemiBold; color: "white"
                    }
                    Item { Layout.fillWidth: true }
                }

                // Album art — square, fills panel width
                Rectangle {
                    Layout.fillWidth: true; Layout.preferredHeight: width
                    radius: 8; color: Qt.rgba(1, 1, 1, 0.06)

                    AlbumArt {
                        anchors.fill: parent
                        artSource: win.npData.artUrlRemote || win.npData.artUrl || ""
                        cornerRadius: 8
                    }

                    // Album title gradient overlay at bottom of art
                    Rectangle {
                        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                        height: 44; radius: 8
                        gradient: Gradient {
                            GradientStop { position: 0.0; color: "transparent" }
                            GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.68) }
                        }
                        Text {
                            anchors { left: parent.left; bottom: parent.bottom; margins: 9 }
                            text: (win.npData.album || "").toUpperCase()
                            font.pixelSize: 9; font.weight: Font.Bold; font.letterSpacing: 1.4
                            color: "white"; opacity: 0.8
                        }
                    }
                }

                // Track title + heart
                RowLayout {
                    Layout.fillWidth: true; Layout.topMargin: 12; Layout.bottomMargin: 3
                    spacing: 6
                    Text {
                        Layout.fillWidth: true
                        text: win.npData.title || "Not playing"
                        font.pixelSize: 15; font.weight: Font.Bold
                        color: "white"; elide: Text.ElideRight
                    }
                    PlasmaComponents.ToolButton {
                        icon.name: "emblem-favorite"; icon.width: 16; icon.height: 16
                        flat: true; opacity: 0.5
                    }
                }

                // Artist · Album
                Text {
                    Layout.fillWidth: true; Layout.bottomMargin: 10
                    text: {
                        var parts = []
                        if (win.npData.artist) parts.push(win.npData.artist)
                        if (win.npData.album)  parts.push(win.npData.album)
                        return parts.join(" · ")
                    }
                    font.pixelSize: 11; color: Qt.rgba(1, 1, 1, 0.52); elide: Text.ElideRight
                }

                // Seek bar
                SeekBar {
                    Layout.fillWidth: true; Layout.bottomMargin: 6
                    position: win.localPos; duration: win.duration
                    onSeekRequested: function(pos) { win.seek(pos) }
                }

                // Transport controls
                RowLayout {
                    Layout.fillWidth: true; Layout.bottomMargin: 8; spacing: 0

                    PlasmaComponents.ToolButton {
                        icon.name: "media-playlist-shuffle"; icon.width: 15; icon.height: 15
                        flat: true
                        opacity: win.npData.shuffle ? 1.0 : 0.35
                        onClicked: win._dbus("ToggleShuffle")
                    }
                    Item { Layout.fillWidth: true }
                    PlasmaComponents.ToolButton {
                        icon.name: "media-skip-backward"; icon.width: 20; icon.height: 20
                        flat: true; onClicked: win._dbus("Previous")
                    }

                    // Play/Pause — white circle with dark icon
                    Item {
                        width: 44; height: 44
                        Rectangle {
                            anchors.centerIn: parent; width: 40; height: 40
                            radius: 20; color: "white"; antialiasing: true
                        }
                        Kirigami.Icon {
                            anchors.centerIn: parent
                            source: win.isPlaying ? "media-playback-pause" : "media-playback-start"
                            width: 20; height: 20; isMask: true; color: "#18161E"
                        }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: { win.isPlaying = !win.isPlaying; win._dbus("PlayPause") }
                        }
                    }

                    PlasmaComponents.ToolButton {
                        icon.name: "media-skip-forward"; icon.width: 20; icon.height: 20
                        flat: true; onClicked: win._dbus("Next")
                    }
                    Item { Layout.fillWidth: true }
                    PlasmaComponents.ToolButton {
                        icon.name: win.npData.loopStatus === "Track" ? "media-playlist-repeat-song"
                                                                     : "media-playlist-repeat"
                        icon.width: 15; icon.height: 15
                        flat: true
                        opacity: win.npData.loopStatus !== "None" ? 1.0 : 0.35
                        onClicked: win._dbus("CycleRepeat")
                    }
                }

                // Volume
                RowLayout {
                    Layout.fillWidth: true; Layout.bottomMargin: 10; spacing: 6
                    Kirigami.Icon {
                        source: "audio-volume-low"; width: 13; height: 13
                        isMask: true; color: "white"; opacity: 0.4
                    }
                    PlasmaComponents.Slider {
                        Layout.fillWidth: true; from: 0; to: 1
                        value: win.npData.volume !== undefined ? win.npData.volume : 1.0
                        onMoved: cmd.connectSource(
                            "python3 -c \"import dbus; bus=dbus.SessionBus(); "
                            + "obj=bus.get_object('net.koda.Player','/net/koda/Player'); "
                            + "iface=dbus.Interface(obj,'net.koda.Player'); "
                            + "iface.SetVolume(" + value.toFixed(3) + ")\" 2>/dev/null #vol" + Date.now())
                    }
                    Kirigami.Icon {
                        source: "audio-volume-high"; width: 13; height: 13
                        isMask: true; color: "white"; opacity: 0.4
                    }
                }

                Item { Layout.fillHeight: true }

                // Left nav — Home / Search / Library
                Repeater {
                    model: [
                        { label: "Home",    icon: Qt.resolvedUrl("../icons/nav-home.svg"),    idx: 0 },
                        { label: "Search",  icon: Qt.resolvedUrl("../icons/nav-search.svg"),  idx: 1 },
                        { label: "Library", icon: Qt.resolvedUrl("../icons/nav-library.svg"), idx: 2 },
                    ]
                    Rectangle {
                        readonly property bool active: win.currentNav === modelData.idx
                        Layout.fillWidth: true; height: 36; radius: 6
                        color: active ? Qt.rgba(1, 1, 1, 0.10)
                             : navHover.containsMouse ? Qt.rgba(1, 1, 1, 0.05)
                             : "transparent"
                        Behavior on color { ColorAnimation { duration: 80 } }

                        Rectangle {
                            visible: parent.active; width: 3; height: 18; radius: 2
                            anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                            color: Theme.accent
                        }
                        RowLayout {
                            anchors { fill: parent; leftMargin: 14; rightMargin: 8 }
                            spacing: 10
                            Kirigami.Icon {
                                source: modelData.icon; width: 15; height: 15
                                isMask: true
                                color: parent.parent.active ? "white" : Qt.rgba(1, 1, 1, 0.45)
                            }
                            Text {
                                Layout.fillWidth: true; text: modelData.label; font.pixelSize: 13
                                font.weight: parent.parent.active ? Font.DemiBold : Font.Normal
                                color: parent.parent.active ? "white" : Qt.rgba(1, 1, 1, 0.48)
                                elide: Text.ElideRight
                            }
                        }
                        MouseArea {
                            id: navHover; anchors.fill: parent; hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.currentNav = modelData.idx
                        }
                    }
                }
            }
        }

        // ── Panel divider ─────────────────────────────────────────────────
        Rectangle { width: 1; Layout.fillHeight: true; color: Qt.rgba(1, 1, 1, 0.07) }

        // ── Right panel ───────────────────────────────────────────────────
        ColumnLayout {
            Layout.fillWidth: true; Layout.fillHeight: true; spacing: 0

            // Tab bar — Queue / Related / Lyrics (only in Home / Queue mode)
            RowLayout {
                Layout.fillWidth: true; Layout.leftMargin: 20; Layout.rightMargin: 16
                height: 48; spacing: 0; visible: win.currentNav === 0

                Repeater {
                    model: ["Queue", "Related", "Lyrics"]
                    Item {
                        height: 48; width: tabLabel.implicitWidth + 22
                        Text {
                            id: tabLabel; anchors.centerIn: parent; text: modelData
                            font.pixelSize: 13; font.weight: Font.Medium
                            color: win.rightTab === index ? "white" : Qt.rgba(1, 1, 1, 0.42)
                        }
                        Rectangle {
                            anchors.bottom: parent.bottom; width: parent.width; height: 2
                            color: Theme.accent; visible: win.rightTab === index
                        }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: win.rightTab = index
                        }
                    }
                }
                Item { Layout.fillWidth: true }
                PlasmaComponents.ToolButton {
                    icon.name: "window-close"; icon.width: 16; icon.height: 16
                    flat: true; opacity: 0.5; onClicked: win.hide()
                }
            }

            // Header for Search / Library nav modes
            RowLayout {
                Layout.fillWidth: true; Layout.leftMargin: 20; Layout.rightMargin: 16
                height: 48; visible: win.currentNav !== 0
                Text {
                    text: win.currentNav === 1 ? "Search" : "Library"
                    font.pixelSize: 16; font.weight: Font.Bold; color: "white"
                }
                Item { Layout.fillWidth: true }
                PlasmaComponents.ToolButton {
                    icon.name: "window-close"; icon.width: 16; icon.height: 16
                    flat: true; opacity: 0.5; onClicked: win.hide()
                }
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: Qt.rgba(1, 1, 1, 0.07) }

            // Content area
            // Index map: currentNav=0 → rightTab (0/1/2); currentNav=1 → 3; currentNav=2 → 4
            StackLayout {
                Layout.fillWidth: true; Layout.fillHeight: true
                currentIndex: win.currentNav === 0 ? win.rightTab : (win.currentNav + 2)

                // ── Tab 0: Queue ─────────────────────────────────────────
                PlasmaComponents.ScrollView {
                    Layout.fillWidth: true; Layout.fillHeight: true
                    clip: true; contentWidth: availableWidth

                    ColumnLayout {
                        width: parent.width; spacing: 0

                        // NOW PLAYING section
                        Text {
                            Layout.leftMargin: 20; Layout.topMargin: 20; Layout.bottomMargin: 6
                            text: "NOW PLAYING"
                            font.pixelSize: 10; font.weight: Font.Bold; font.letterSpacing: 1.2
                            color: Qt.rgba(1, 1, 1, 0.32)
                        }

                        // Current track
                        Item {
                            Layout.fillWidth: true; height: 60
                            RowLayout {
                                anchors { fill: parent; leftMargin: 20; rightMargin: 16 }
                                spacing: 12

                                Rectangle {
                                    width: 38; height: 38; radius: 4; color: Qt.rgba(1, 1, 1, 0.06)
                                    Image {
                                        anchors.fill: parent
                                        source: win.npData.artUrlRemote || ""
                                        fillMode: Image.PreserveAspectCrop; visible: status === Image.Ready
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true; spacing: 2
                                    Text {
                                        Layout.fillWidth: true
                                        text: win.npData.title || ""; font.pixelSize: 13; font.weight: Font.Medium
                                        color: "white"; elide: Text.ElideRight
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: win.npData.artist || ""; font.pixelSize: 11
                                        color: Qt.rgba(1, 1, 1, 0.5); elide: Text.ElideRight
                                    }
                                }

                                Text {
                                    text: win.duration > 0
                                          ? Math.floor(win.duration / 60) + ":"
                                            + String(Math.floor(win.duration % 60)).padStart(2, "0")
                                          : ""
                                    font.pixelSize: 11; color: Qt.rgba(1, 1, 1, 0.38)
                                }

                                // Animated waveform — 3 bars at staggered timing
                                Row {
                                    spacing: 2; visible: !!win.npData.title

                                    Repeater {
                                        model: 3
                                        Rectangle {
                                            width: 3; radius: 1; color: Theme.accent; height: 6
                                            SequentialAnimation on height {
                                                running: win.isPlaying; loops: Animation.Infinite
                                                NumberAnimation { to: 14; duration: 300 + index * 110; easing.type: Easing.InOutSine }
                                                NumberAnimation { to: 5;  duration: 300 + index * 110; easing.type: Easing.InOutSine }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // UP NEXT section
                        Text {
                            Layout.leftMargin: 20; Layout.topMargin: 18; Layout.bottomMargin: 6
                            text: "UP NEXT"
                            font.pixelSize: 10; font.weight: Font.Bold; font.letterSpacing: 1.2
                            color: Qt.rgba(1, 1, 1, 0.32)
                            visible: {
                                var pos = win.npData.currentPosition
                                return win.queue.length > 0 && (pos === undefined || pos < win.queue.length - 1)
                            }
                        }

                        Repeater {
                            model: {
                                var pos = win.npData.currentPosition
                                if (pos === undefined || pos < 0) return win.queue
                                return win.queue.slice(pos + 1)
                            }

                            Rectangle {
                                id: qRow
                                readonly property int trackIndex: index
                                Layout.fillWidth: true; height: 60
                                color: rowHover.containsMouse ? Qt.rgba(1, 1, 1, 0.05) : "transparent"
                                Behavior on color { ColorAnimation { duration: 80 } }

                                RowLayout {
                                    anchors { fill: parent; leftMargin: 20; rightMargin: 16 }
                                spacing: 12

                                    Rectangle {
                                        width: 38; height: 38; radius: 4; color: Qt.rgba(1, 1, 1, 0.06)
                                        Image {
                                            anchors.fill: parent; source: modelData.artUrlRemote || ""
                                            fillMode: Image.PreserveAspectCrop; visible: status === Image.Ready
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true; spacing: 2
                                        Text {
                                            Layout.fillWidth: true; text: modelData.title || ""
                                            font.pixelSize: 13; font.weight: Font.Medium
                                            color: "white"; elide: Text.ElideRight
                                        }
                                        Text {
                                            Layout.fillWidth: true; text: modelData.artist || ""
                                            font.pixelSize: 11; color: Qt.rgba(1, 1, 1, 0.5)
                                            elide: Text.ElideRight
                                        }
                                    }

                                    Text {
                                        text: {
                                            var d = modelData.duration || 0
                                            if (!d) return ""
                                            return Math.floor(d / 60) + ":" + String(Math.floor(d % 60)).padStart(2, "0")
                                        }
                                        font.pixelSize: 11; color: Qt.rgba(1, 1, 1, 0.38)
                                    }

                                    PlasmaComponents.ToolButton {
                                        icon.name: "list-remove"; icon.width: 14; icon.height: 14
                                        flat: true
                                        opacity: rowHover.containsMouse ? 0.55 : 0
                                        Behavior on opacity { NumberAnimation { duration: 80 } }
                                        onClicked: win.removeTrack((win.npData.currentPosition || 0) + 1 + qRow.trackIndex)
                                    }
                                }

                                MouseArea {
                                    id: rowHover; anchors.fill: parent; hoverEnabled: true
                                    onClicked: {
                                        if (mouseX < parent.width - 44)
                                            win.jumpTo((win.npData.currentPosition || 0) + 1 + qRow.trackIndex)
                                    }
                                }
                            }
                        }

                        Item { Layout.preferredHeight: 24 }
                    }
                }

                // ── Tab 1: Related (placeholder) ─────────────────────────
                Item {
                    Layout.fillWidth: true; Layout.fillHeight: true
                    Text {
                        anchors.centerIn: parent; text: "Related tracks coming soon"
                        color: Qt.rgba(1, 1, 1, 0.28); font.pixelSize: 13
                    }
                }

                // ── Tab 2: Lyrics (placeholder) ──────────────────────────
                Item {
                    Layout.fillWidth: true; Layout.fillHeight: true
                    Text {
                        anchors.centerIn: parent; text: "Lyrics coming soon"
                        color: Qt.rgba(1, 1, 1, 0.28); font.pixelSize: 13
                    }
                }

                // ── Nav 1: Search ─────────────────────────────────────────
                Item {
                    Layout.fillWidth: true; Layout.fillHeight: true
                    Loader {
                        anchors.fill: parent
                        source: win.currentNav === 1 ? "SearchView.qml" : ""
                    }
                }

                // ── Nav 2: Library ────────────────────────────────────────
                Item {
                    Layout.fillWidth: true; Layout.fillHeight: true
                    Loader {
                        anchors.fill: parent
                        source: win.currentNav === 2 ? "LibraryView.qml" : ""
                    }
                }
            }
        }
    }
}
