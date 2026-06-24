pragma Singleton
import QtQuick 2.15

QtObject {
    readonly property color accent:       "#3DAEE9"
    readonly property color accentGlow:   Qt.rgba(0.239, 0.682, 0.914, 0.42)
    readonly property color accentTint:   Qt.rgba(0.239, 0.682, 0.914, 0.1)
    readonly property color accentBorder: Qt.rgba(0.239, 0.682, 0.914, 0.28)

    readonly property color surfaceCard: "#2D3136"
    readonly property color surfaceDeep: "#1A1D20"
    readonly property color surfaceApp:  "#232629"
    readonly property color surfaceAlt:  "#1E2225"

    readonly property color textPrimary:  "#EFF0F1"
    readonly property color textSecond:   "#A0A5AB"
    readonly property color textMuted:    "#7F8C8D"
    readonly property color textDisabled: "#5D6268"
    readonly property color textFaint:    "#4A5058"
    readonly property color textHairline: "#3D4248"

    readonly property color divider:    Qt.rgba(1, 1, 1, 0.04)
    readonly property color dividerAlt: Qt.rgba(1, 1, 1, 0.06)
    readonly property color cardBorder: Qt.rgba(1, 1, 1, 0.07)

    readonly property string fontFamily: "Noto Sans"
}
