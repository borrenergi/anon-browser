# ─────────────────────────────────────────────────────────────────────────
#  Anon Browser image — linuxserver/firefox (Selkies desktop) + Tor Browser.
#
#  Tor Browser is downloaded from dist.torproject.org and GPG-verified
#  against the Tor Browser Developers signing key (fetched over WKD from
#  Tor Project's own openpgpkey service) before anything is unpacked.
# ─────────────────────────────────────────────────────────────────────────
FROM lscr.io/linuxserver/firefox:latest

ARG TOR_VERSION=16.0.3
ARG TOR_SIGNING_KEY=EF6E286DDA85EA2A4BA7DE684E2C6E8793298290

RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends gnupg curl xz-utils; \
    rm -rf /var/lib/apt/lists/*; \
    case "${TARGETARCH:-amd64}" in \
        amd64) TB_ARCH="x86_64" ;; \
        arm64) TB_ARCH="aarch64" ;; \
        *) echo "Unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    TB_FILE="tor-browser-linux-${TB_ARCH}-${TOR_VERSION}.tar.xz"; \
    TB_URL="https://dist.torproject.org/torbrowser/${TOR_VERSION}"; \
    cd /tmp; \
    curl -fsSLO "${TB_URL}/${TB_FILE}"; \
    curl -fsSLO "${TB_URL}/${TB_FILE}.asc"; \
    export GNUPGHOME="$(mktemp -d)"; \
    curl -fsSL "https://openpgpkey.torproject.org/.well-known/openpgpkey/torproject.org/hu/kounek7zrdx745qydx6p59t9mqjpuhdf" | gpg --batch --quiet --import; \
    gpg --batch --with-colons --fingerprint | grep -q "^fpr:::::::::${TOR_SIGNING_KEY}:"; \
    gpg --batch --verify "${TB_FILE}.asc" "${TB_FILE}"; \
    mkdir -p /opt; \
    tar -xJf "${TB_FILE}" -C /opt; \
    rm -rf "${GNUPGHOME}" /tmp/"${TB_FILE}"*; \
    test -x /opt/tor-browser/Browser/start-tor-browser

# The desktop user must not have passwordless root inside the container.
# (The docker group is inert here - no socket is mounted - but drop it too.)
RUN gpasswd -d abc sudo 2>/dev/null || true; \
    gpasswd -d abc docker 2>/dev/null || true

# Launcher, desktop entry and optional Tor autostart (see root/)
COPY root/ /

# Tor Browser ships 0700/root-owned: hand it to abc so the desktop user (PUID)
# can actually start it.
RUN chown -R abc:abc /opt/tor-browser && \
    chmod -R u+rwX,go+rX /opt/tor-browser && \
    chmod +x /usr/local/bin/tor-browser /custom-cont-init.d/*.sh

# Let a second container share the VPN namespace: make Selkies' backend listen
# on CUSTOM_WS_PORT instead of the hardcoded 8082, so two desktops can coexist.
RUN f=/etc/s6-overlay/s6-rc.d/svc-selkies/run; \
    sed -i 's|--addr="localhost"|--addr="localhost" --port="${CUSTOM_WS_PORT:-8082}"|' "$f"; \
    grep -q 'CUSTOM_WS_PORT' "$f"

# Start Tor Browser at the Safest security level is handled by the launcher
# (/usr/local/bin/tor-browser), which writes a user.js into the profile —
# the slider value is 1 = Safest, 2 = Safer, 4 = Standard.
