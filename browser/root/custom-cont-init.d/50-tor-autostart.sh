#!/bin/bash
# Optional: make Tor Browser the desktop's main app instead of Firefox.
#
# Two places must be written: /defaults/autostart* (what init-selkies-config
# copies on a pristine /config) and the live /config/.config/labwc/autostart
# (in case that copy already ran earlier in the boot sequence).
set -e

if [ "${AUTOSTART_TOR,,}" = "true" ]; then
    for f in /defaults/autostart_wayland \
             /defaults/autostart \
             /config/.config/labwc/autostart \
             /config/.config/openbox/autostart; do
        mkdir -p "$(dirname "$f")"
        printf '#!/bin/bash\n/usr/local/bin/tor-browser\n' > "$f"
        chmod +x "$f"
    done
    if id abc >/dev/null 2>&1; then
        chown -R abc:abc /config/.config 2>/dev/null || true
    fi
fi
