#!/bin/bash
# Optional: make Tor Browser the desktop's main app instead of Firefox.
# Runs before init-selkies-config copies /defaults/autostart* into $HOME.
set -e

if [ "${AUTOSTART_TOR,,}" = "true" ]; then
    for f in /defaults/autostart_wayland /defaults/autostart; do
        cat > "$f" <<'EOF'
#!/bin/bash
/usr/local/bin/tor-browser
EOF
        chmod +x "$f"
    done
fi
