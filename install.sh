#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENV_DIR="${HOME}/.local/share/koda/venv"
DAEMON_INSTALL_PATH="/usr/local/bin/koda-daemon"
DBUS_SERVICES_USER_DIR="${HOME}/.local/share/dbus-1/services"
SYSTEMD_USER_DIR="${HOME}/.config/systemd/user"

echo "Installing Koda..."

# System package dependencies (gi/dbus are not pip-installable on Arch)
echo "-> Checking system dependencies..."
MISSING_PKGS=()
for pkg in python-gobject python-dbus python-pyqt6 mpv yt-dlp; do
    if ! pacman -Q "$pkg" &>/dev/null; then
        MISSING_PKGS+=("$pkg")
    fi
done
if [ ${#MISSING_PKGS[@]} -gt 0 ]; then
    echo "-> Installing system packages: ${MISSING_PKGS[*]}"
    sudo pacman -S --noconfirm "${MISSING_PKGS[@]}"
fi

# Python virtual environment + dependencies
# --system-site-packages lets the venv access gi, dbus, and other system libs
echo "-> Setting up Python virtual environment..."
mkdir -p "${HOME}/.local/share/koda"
python -m venv --system-site-packages "${VENV_DIR}"
echo "-> Installing Python dependencies..."
"${VENV_DIR}/bin/pip" install --upgrade pip -q
"${VENV_DIR}/bin/pip" install -r "${SCRIPT_DIR}/requirements.txt"

# Application icon
echo "-> Installing application icon..."
xdg-icon-resource install --context apps --size 256 \
    "${SCRIPT_DIR}/plasmoid/contents/icons/koda-icon.png" koda-icon
gtk-update-icon-cache -f -t "${HOME}/.local/share/icons/hicolor" 2>/dev/null || true
kbuildsycoca6 --noincremental 2>/dev/null || true

# Plasmoid package
echo "-> Installing Plasmoid package..."
if command -v kpackagetool6 &>/dev/null; then
    KPKG="kpackagetool6"
elif command -v kpackagetool5 &>/dev/null; then
    KPKG="kpackagetool5"
else
    echo "ERROR: Neither kpackagetool6 nor kpackagetool5 found." >&2
    echo "       Install with: sudo pacman -S plasma-framework" >&2
    exit 1
fi

rm -rf "${HOME}/.local/share/plasma/plasmoids/net.koda.plasmoid"
"${KPKG}" --type Plasma/Applet --install "${SCRIPT_DIR}/plasmoid/"

# Standalone expanded window launcher
echo "-> Installing koda-window..."
sudo install -Dm755 "${SCRIPT_DIR}/koda-window" /usr/local/bin/koda-window

# Desktop entry for koda-window (KWin uses this for the taskbar icon)
echo "-> Installing desktop entry..."
install -Dm644 "${SCRIPT_DIR}/net.koda.expanded.desktop" \
    "${HOME}/.local/share/applications/net.koda.expanded.desktop"
update-desktop-database "${HOME}/.local/share/applications" 2>/dev/null || true

# Daemon wrapper script (uses venv Python)
echo "-> Installing daemon to ${DAEMON_INSTALL_PATH}..."
sudo tee "${DAEMON_INSTALL_PATH}" > /dev/null << EOF
#!/usr/bin/env bash
exec "${VENV_DIR}/bin/python" "${SCRIPT_DIR}/daemon/koda_daemon.py" "\$@"
EOF
sudo chmod 755 "${DAEMON_INSTALL_PATH}"

# DBus activation service (session scope)
echo "-> Installing DBus activation service..."
mkdir -p "${DBUS_SERVICES_USER_DIR}"
install -Dm644 "${SCRIPT_DIR}/net.koda.Player.service" \
    "${DBUS_SERVICES_USER_DIR}/net.koda.Player.service"

# Systemd user service
echo "-> Installing systemd user service..."
mkdir -p "${SYSTEMD_USER_DIR}"
install -Dm644 "${SCRIPT_DIR}/koda-daemon.service" \
    "${SYSTEMD_USER_DIR}/koda-daemon.service"
systemctl --user daemon-reload
systemctl --user enable --now koda-daemon.service

echo ""
echo "Koda installed successfully!"
echo ""
echo "Next steps:"
echo "  1. Log out and back in, or run: kstart plasmashell --replace"
echo "  2. Right-click the desktop -> Add Widgets -> search for 'Koda'"
echo "  3. Add the widget to your panel or desktop"
echo "  4. Click 'Connect YouTube Music' inside the widget to authenticate"
echo ""
echo "To check daemon status: systemctl --user status koda-daemon"
echo "To view daemon logs:    journalctl --user -u koda-daemon -f"