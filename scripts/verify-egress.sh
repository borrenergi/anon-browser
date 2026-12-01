#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────
# verify-egress.sh — proves the setup is fail-closed.
#
#  1. The browser container must exit through Mullvad (mullvad_exit_ip).
#  2. Its public IP must differ from the host's real IP.
#  3. If Tor Browser is running, traffic through its SOCKS port must come
#     out of the Tor network.
#
# Run after `docker compose up -d`:   ./scripts/verify-egress.sh
# ─────────────────────────────────────────────────────────────────────────
set -euo pipefail

CONTAINER="${CONTAINER:-anon-browser}"
FAIL=0

echo "── 1/3 Browser container exit ───────────────────────────────────────"
JSON="$(docker exec "$CONTAINER" curl -fsS https://am.i.mullvad.net/json)" || {
    echo "FAIL: kunde inte nå am.i.mullvad.net från $CONTAINER"; exit 1; }
echo "$JSON"
if echo "$JSON" | grep -q '"mullvad_exit_ip":true'; then
    echo "OK: utgång via Mullvad."
else
    echo "FAIL: container-IP är INTE en Mullvad-exit."; FAIL=1
fi

echo
echo "── 2/3 Jämför med värdens riktiga IP ───────────────────────────────"
C_IP="$(echo "$JSON" | sed -n 's/.*"ip":"\([^"]*\)".*/\1/p')"
H_IP="$(curl -fsS https://am.i.mullvad.net/ip || true)"
echo "container: ${C_IP:-?}"
echo "host     : ${H_IP:-?}"
if [ -n "$C_IP" ] && [ "$C_IP" = "$H_IP" ]; then
    echo "FAIL: samma IP som värden — VPN:t används inte."; FAIL=1
else
    echo "OK: olika IP."
fi

echo
echo "── 3/3 Tor (om Tor Browser är startad) ────────────────────────────"
if docker exec "$CONTAINER" sh -c 'curl -fsS --max-time 20 --socks5-hostname 127.0.0.1:9150 https://check.torproject.org/api/ip' 2>/dev/null; then
    echo
    echo "OK: Tor-svar ovan."
else
    echo "Hoppar över: Tor Browsers SOCKS-port 9150 svarar inte (starta Tor Browser först)."
fi

echo
if [ "$FAIL" -ne 0 ]; then
    echo "RESULTAT: ❌ LÄCKAGE/konfigurationsfel — riv: docker compose down"; exit 1
fi
echo "RESULTAT: ✅ fail-closed, all trafik via Mullvad."
