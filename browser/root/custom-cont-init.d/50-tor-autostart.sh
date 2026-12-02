#!/bin/bash
# Optional: make Tor Browser the desktop's main app instead of Firefox.
#
# Two places must be written: /defaults/autostart* (what init-selkies-config
# copies on a pristine /config) and the live /config/.config/labwc/autostart
# (in case that copy already ran earlier in the boot sequence).
set -e

if [ "${AUTOSTART_TOR,,}" = "true" ]; then
    BODY='#!/bin/bash
# Tor Browser has to apply the NoScript settings for the Safest level on the
# first launch of a fresh profile, and asks for a restart when it does. Do
# that launch and restart here, so the browser the user sees is already at
# Safest with no dialog.
/usr/local/bin/tor-browser
sleep 20
pkill -u abc firefox.real 2>/dev/null || true
sleep 4
/usr/local/bin/tor-browser
'
    for f in /defaults/autostart_wayland \
             /defaults/autostart \
             /config/.config/labwc/autostart \
             /config/.config/openbox/autostart; do
        mkdir -p "$(dirname "$f")"
        printf '%s' "$BODY" > "$f"
        chmod +x "$f"
    done
    if id abc >/dev/null 2>&1; then
        chown -R abc:abc /config/.config 2>/dev/null || true
    fi
fi
