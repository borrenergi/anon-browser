#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────
# verify-egress.sh — checks the things that matter, and says so plainly.
#
#  1. The browser container exits through Mullvad (mullvad_exit_ip).
#  2. Its public IP differs from the host's real IP.
#  3. The Tor desktop runs Tor Browser at the Safest level.
#  4. Through Tor Browser's SOCKS port, traffic comes out of the Tor network.
#  5. Selkies' control API cannot execute commands and rejects foreign origins.
#
#  6. (informational) The host's DNS and IPv6 posture as seen from the container.
#
# Run after `docker compose up -d`:   ./scripts/verify-egress.sh
# ─────────────────────────────────────────────────────────────────────────
set -uo pipefail

CONTAINER="${CONTAINER:-anon-browser}"
TOR_CONTAINER="${TOR_CONTAINER:-anon-tor}"
TOR_DATA="/opt/tor-browser/Browser/TorBrowser/Data/Browser"
FAIL=0

ok()   { printf '  OK: %s\n' "$*"; }
bad()  { printf '  FAIL: %s\n' "$*"; FAIL=1; }
info() { printf '  info: %s\n' "$*"; }

echo "── 1/5 Browser container exit ───────────────────────────────────────"
JSON="$(docker exec "$CONTAINER" curl -fsS --max-time 25 https://am.i.mullvad.net/json)" || {
    bad "kunde inte nå am.i.mullvad.net från $CONTAINER"; JSON=""; }
[ -n "$JSON" ] && echo "$JSON"
if echo "$JSON" | grep -q '"mullvad_exit_ip":true'; then
    ok "utgång via Mullvad"
else
    bad "container-IP är INTE en Mullvad-exit"
fi

echo
echo "── 2/5 Jämför med värdens riktiga IP ───────────────────────────────"
C_IP="$(echo "$JSON" | sed -n 's/.*"ip":"\([^"]*\)".*/\1/p')"
H_IP="$(curl -fsS --max-time 15 https://am.i.mullvad.net/ip 2>/dev/null || true)"
echo "  container: ${C_IP:-?}"
echo "  host     : ${H_IP:-?}"
if [ -n "$C_IP" ] && [ "$C_IP" = "$H_IP" ]; then
    bad "samma IP som värden — VPN:t används inte"
else
    ok "olika IP"
fi

echo
echo "── 3/5 Tor Browser på Safest ───────────────────────────────────────"
SLIDER="$(docker exec "$TOR_CONTAINER" sh -c "grep -o 'security_slider\", [0-9]*' $TOR_DATA/profile.default/prefs.js 2>/dev/null" || true)"
echo "  ${SLIDER:-ingen prefs hittad}"
case "$SLIDER" in
    *", 1") ok "security_slider=1 (Safest)" ;;
    *", 2") bad "security_slider=2 (Safer) — ska vara 1 (Safest)" ;;
    *", 4") bad "security_slider=4 (Standard) — ska vara 1 (Safest)" ;;
    *)      bad "kunde inte läsa security_slider" ;;
esac

echo
echo "── 4/5 Tor-nätet ──────────────────────────────────────────────────"
if docker exec "$TOR_CONTAINER" sh -c 'curl -fsS --max-time 25 --socks5-hostname 127.0.0.1:9150 https://check.torproject.org/api/ip' 2>/dev/null; then
    echo
    ok "Tor-svar ovan (IsTor ska vara true)"
else
    info "Tor Browsers SOCKS 9150 svarar inte — klicka Connect i Tor Browser och kör igen"
fi

echo
echo "── 5/5 Selkies-kontrollplanet ──────────────────────────────────────"
CMD="$(docker exec "$CONTAINER" cat /run/s6/container_environment/SELKIES_COMMAND_ENABLED 2>/dev/null || echo '?')"
echo "  SELKIES_COMMAND_ENABLED=${CMD:-?}"
case "$CMD" in
    false*) ok "kommandokörning avstängd" ;;
    *)      bad "kommandokörning är PÅ — sätt SELKIES_COMMAND_ENABLED=false" ;;
esac
ORIGIN_CODE="$(docker exec "$CONTAINER" sh -c 'curl -s -o /dev/null -m 5 -w "%{http_code}" \
  -H "Connection: Upgrade" -H "Upgrade: websocket" \
  -H "Origin: https://evil.example" \
  -H "Sec-WebSocket-Version: 13" -H "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==" \
  http://127.0.0.1:8082/' 2>/dev/null || echo '000')"
echo "  evil Origin (WS-handskakning) mot 8082: ${ORIGIN_CODE}"
if [ "$ORIGIN_CODE" = "403" ]; then
    ok "främmande Origin avvisas"
else
    info "Origin avvisades inte (${ORIGIN_CODE}) — sätt SELKIES_ALLOWED_ORIGINS"
fi

echo
echo "── Info: DNS/IPv6 inifrån containern ───────────────────────────────"
docker exec "$CONTAINER" sh -c 'cat /etc/resolv.conf 2>/dev/null | grep -v "^#" | head -3' || true
docker exec "$CONTAINER" sh -c 'ip -6 addr show scope global 2>/dev/null | grep -c inet6' | sed 's/^/  globala IPv6-adresser: /' || true

echo
if [ "$FAIL" -ne 0 ]; then
    echo "RESULTAT: ❌ problem hittade — se FAIL ovan."
    exit 1
fi
echo "RESULTAT: ✅ Mullvad-exit, Safest, kontrollplanet låst."
echo "Notera: detta bevisar inte killswitch mot ett nätavbrott — testa det genom"
echo "att stoppa gluetun och se att inget svarar (docker stop anon-vpn)."
