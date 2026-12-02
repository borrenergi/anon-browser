#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────
# harden-host.sh — stänger hålet som compose ALDRIG kan stänga själv.
#
# Standardbeteendet i Docker är att en container kan nå varje port som värden
# publicerar på 0.0.0.0 (t.ex. en annan webbapp på :8080), eftersom de
# anslutningarna landar i hostens INPUT-kedja — inte i DOCKER-USER/FORWARD.
# Det gäller oavsett om VPN-tunneln är uppe: det är en lateral väg ut ur
# containern. Detta skript släpper bara igenom trafik som SKA ut (internet via
# gluetuns tunnel) och droppar container → hostens egna adresser.
#
#   sudo ./scripts/harden-host.sh            # applicera nu
#   sudo ./scripts/harden-host.sh --status   # visa reglerna
#   sudo ./scripts/harden-host.sh --remove   # ta bort reglerna
#   sudo ./scripts/harden-host.sh --install  # applicera + systemd-unit (överlever reboot)
#   ./scripts/harden-host.sh --dry-run       # visa vad som skulle göras (ingen root)
#
#   PROJECT=<compose-projekt> ...            # om du inte kör i anon-browser
# ─────────────────────────────────────────────────────────────────────────
set -euo pipefail

PROJECT="${PROJECT:-anon-browser}"
UNIT_NAME="anon-browser-hardening"
SELF="$(readlink -f "$0")"
DRY=0
MODE="apply"

for arg in "$@"; do
    case "$arg" in
        --apply)   MODE="apply" ;;      # what the systemd unit calls
        --dry-run) DRY=1 ;;
        --status)  MODE="status" ;;
        --remove)  MODE="remove" ;;
        --install) MODE="install" ;;
        -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
        *) echo "okänt argument: $arg" >&2; exit 2 ;;
    esac
done

say()  { printf '%s\n' "$*"; }
run()  { if [ "$DRY" -eq 1 ]; then say "  [dry-run] $*"; else "$@"; fi; }

need_root() {
    if [ "$(id -u)" -ne 0 ] && [ "$DRY" -eq 0 ]; then
        echo "kräver root: sudo $0 $*" >&2
        exit 1
    fi
}

# ── hitta compose-nätverkets brygga ────────────────────────────────────
find_net() {
    docker network ls \
        --filter "label=com.docker.compose.project=${PROJECT}" \
        --format '{{.Name}}' 2>/dev/null | grep -E '_default$' | head -n1 || true
}

host_ips() {
    ip -4 -o addr show scope global | awk '{print $4}' | cut -d/ -f1 | sort -u
}

NET_NAME="$(find_net)"
if [ -z "$NET_NAME" ]; then
    say "hittar inget compose-nätverk för projektet '${PROJECT}'." >&2
    say "Kör 'docker compose up -d' först, eller sätt PROJECT=<namn>." >&2
    exit 1
fi
NET_ID="$(docker network inspect "$NET_NAME" --format '{{.Id}}')"
BR="br-${NET_ID:0:12}"
SUBNET="$(docker network inspect "$NET_NAME" --format '{{range .IPAM.Config}}{{.Subnet}}{{end}}' 2>/dev/null | cut -d, -f1 || true)"

case "$MODE" in
    status)
        need_root "$*"
        say "brygga: $BR  subnät: ${SUBNET:-?}"
        if iptables -S INPUT 2>/dev/null | grep -q -- "-i $BR "; then
            iptables -S INPUT | grep -- "-i $BR "
            iptables -t mangle -S PREROUTING 2>/dev/null | grep -- "-i $BR " || true
            iptables -t nat -S DOCKER 2>/dev/null | grep -- "-i $BR " || true
            say "→ container-trafik till värden är blockerad."
        else
            say "→ INGA regler för $BR i INPUT: containern når hostens publicerade portar."
            exit 1
        fi
        ;;

    apply|install)
        need_root "$*"
        say "brygga: $BR"
        if ! ip link show "$BR" >/dev/null 2>&1; then
            say "varning: $BR finns inte (Docker kanske inte har startat containrarna än)." >&2
        fi
        # Dockers DNAT för publicerade portar ligger i nat/PREROUTING och slår
        # till FÖRE filter/INPUT: 192.168.0.1:8080 skrivs om till en annan
        # containers IP och når då aldrig INPUT-regeln. mangle/PREROUTING körs
        # före nat och matchar original-adressen. (DROP i nat-tabellen nekas av
        # iptables-nft: "not intended for filtering".) Fallback för äldre
        # iptables: hoppa över DNAT genom att RETURN:a i Dockers nat-kedja.
        if [ -n "${SUBNET:-}" ]; then
            if iptables -t mangle -C PREROUTING -i "$BR" -d "$SUBNET" -j DROP 2>/dev/null; then
                say "  finns redan: mangle DROP -i $BR -d $SUBNET"
            elif [ "$DRY" -eq 1 ]; then
                say "  [dry-run] mangle DROP -i $BR -d $SUBNET (före Dockers DNAT)"
            elif iptables -t mangle -I PREROUTING 1 -i "$BR" -d "$SUBNET" -j DROP 2>/dev/null; then
                say "  lade till: mangle DROP -i $BR -d $SUBNET (före Dockers DNAT)"
            elif iptables -t nat -I DOCKER 1 -i "$BR" -j RETURN 2>/dev/null; then
                say "  lade till: nat RETURN -i $BR i DOCKER-kedjan (fallback)"
            else
                say "  VARNING: kunde inte stoppa DNAT — 192.168.0.1:8080 kan vara nåbar" >&2
            fi
        fi
        for ip in $(host_ips); do
            # Undantag: svar på anslutningar som VÄRDEN själv initierat
            # (curl från ubuntu12 till dess egen LAN-IP -> DNAT -> container)
            # kommer tillbaka på bryggan som --ctdir REPLY. Utan undantaget
            # dör svaret i DROP:en och lokal testning visar 000 trots att
            # UI:t fungerar utifrån. Containern kan inte utnyttja det: dess
            # egen SYN är NEW och stoppas av DROP-raden nedan.
            if iptables -C INPUT -i "$BR" -d "$ip/32" -m conntrack --ctdir REPLY -j ACCEPT 2>/dev/null; then
                :
            else
                run iptables -I INPUT 1 -i "$BR" -d "$ip/32" -m conntrack --ctdir REPLY -j ACCEPT
                [ "$DRY" -eq 0 ] && say "  lade till: ACCEPT svar (--ctdir REPLY) -d $ip"
            fi
            if iptables -C INPUT -i "$BR" -d "$ip/32" -j DROP 2>/dev/null; then
                say "  finns redan: DROP -i $BR -d $ip"
            else
                run iptables -I INPUT 2 -i "$BR" -d "$ip/32" -j DROP
                say "  lade till: DROP -i $BR -d $ip"
            fi
        done
        say "klart. Verifiera inifrån en container:"
        say "  docker exec <container> curl -s -m 5 -o /dev/null -w '%{http_code}\\n' http://<host-ip>:8080/"
        say "  → ska ge 000/timeout, inte 302/200."

        if [ "$MODE" = "install" ]; then
            run install -m 755 "$SELF" "/usr/local/sbin/${UNIT_NAME}.sh"
            if [ "$DRY" -eq 0 ]; then
                cat > "/etc/systemd/system/${UNIT_NAME}.service" <<UNIT
[Unit]
Description=${PROJECT}: block container -> host traffic (INPUT DROP per bridge)
After=docker.service network-online.target
Requires=docker.service
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/${UNIT_NAME}.sh --apply
RemainAfterExit=yes
Restart=on-failure
RestartSec=20

[Install]
WantedBy=multi-user.target
UNIT
                systemctl daemon-reload
                systemctl enable "${UNIT_NAME}.service"
                # 'enable --now' rör inte en redan aktiv oneshot: uniten skulle
                # behålla förra versionens regler till nästa reboot.
                systemctl restart "${UNIT_NAME}.service"
                say "systemd-unit installerad och omkörd: ${UNIT_NAME}.service"
                systemctl --no-pager --lines=0 status "${UNIT_NAME}.service" || true
            else
                say "  [dry-run] skulle installera /etc/systemd/system/${UNIT_NAME}.service"
            fi
        fi
        ;;

    remove)
        need_root "$*"
        say "brygga: $BR"
        if [ -f "/etc/systemd/system/${UNIT_NAME}.service" ] && [ "$DRY" -eq 0 ]; then
            systemctl disable --now "${UNIT_NAME}.service" 2>/dev/null || true
            rm -f "/etc/systemd/system/${UNIT_NAME}.service"
            systemctl daemon-reload
            say "systemd-unit borttagen"
        fi
        if [ -n "${SUBNET:-}" ] && iptables -t mangle -C PREROUTING -i "$BR" -d "$SUBNET" -j DROP 2>/dev/null; then
            run iptables -t mangle -D PREROUTING -i "$BR" -d "$SUBNET" -j DROP
            say "  tog bort: mangle DROP -i $BR -d $SUBNET"
        fi
        if iptables -t nat -C DOCKER -i "$BR" -j RETURN 2>/dev/null; then
            run iptables -t nat -D DOCKER -i "$BR" -j RETURN
            say "  tog bort: nat RETURN -i $BR"
        fi
        for ip in $(host_ips); do
            if iptables -C INPUT -i "$BR" -d "$ip/32" -m conntrack --ctdir REPLY -j ACCEPT 2>/dev/null; then
                run iptables -D INPUT -i "$BR" -d "$ip/32" -m conntrack --ctdir REPLY -j ACCEPT
            fi
            if iptables -C INPUT -i "$BR" -d "$ip/32" -j DROP 2>/dev/null; then
                run iptables -D INPUT -i "$BR" -d "$ip/32" -j DROP
                say "  tog bort: DROP -i $BR -d $ip"
            fi
        done
        say "klart (containern når åter hostens publicerade portar)."
        ;;
esac
