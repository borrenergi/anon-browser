#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────
# host-swap-zram.sh — ta bort den okrypterade disk-swappen.
#
# tmpfs (som /config och Tor Browsers profiler ligger i) kan swappas ut till
# disk. Har värden en okrypterad swapfil ligger sessionsdata alltså kvar på
# disk efter teardown — exakt det som tmpfs skulle förhindra.
#
# zram löser det utan LUKS: ett komprimerat block-device i RAM, inget skrivs
# till disk, och servern får mer effektiv swap än en fil på SSD.
#
#   sudo ./scripts/host-swap-zram.sh
#
# Skriptet frågar efter bekräftelse innan swapoff. Kontrollera `free -h` att
# ledigt RAM räcker för det som ligger i swap innan du svarar JA.
# ─────────────────────────────────────────────────────────────────────────
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "kör som root: sudo $0" >&2; exit 1; }

echo "── Nuvarande minne/swap ──────────────────────────────────────────────"
free -h
echo
swapon --show || echo "(ingen swap aktiv)"
echo

SWAPFILES="$(swapon --show=NAME,TYPE --noheadings | awk '$2=="file"{print $1}')"
if [ -z "$SWAPFILES" ]; then
    echo "Ingen swapfil hittad — inget att göra (zram kan ändå vara värt det)."
fi

echo "Plan:"
echo "  1. installera zram-tools, zstd, 50% av RAM, prio 100"
echo "  2. aktivera zram-swap"
echo "  3. stäng av och kommentera bort: ${SWAPFILES:-<ingen>}"
echo
read -r -p "Fortsätt? [j/N]: " ans
case "${ans,,}" in
    j|ja|y|yes) ;;
    *) echo "avbrutet"; exit 1 ;;
esac

# zramctl finns redan i util-linux, så det går inte att testa på den —
# avgörande är om själva tjänsten finns.
if systemctl list-unit-files 2>/dev/null | grep -q '^zramswap\.service'; then
    printf 'ALGO=zstd\nPERCENT=50\nPRIORITY=100\n' > /etc/default/zramswap
    systemctl enable --now zramswap
elif systemctl list-unit-files 2>/dev/null | grep -q '^systemd-zram-setup@'; then
    cat > /etc/systemd/zram-generator.conf <<'CONF'
[zram0]
zram-size = ram / 2
compression-algorithm = zstd
swap-priority = 100
CONF
    systemctl daemon-reload
    systemctl start systemd-zram-setup@zram0.service || true
else
    echo "zramswap saknas — installerar zram-tools..."
    apt-get update -qq
    # --force-confold: vi har redan skrivit /etc/default/zramswap ovan, så
    # dpkg ska behålla vår fil i stället för att stanna på en conffile-prompt.
    DEBIAN_FRONTEND=noninteractive apt-get install -y \
        -o Dpkg::Options::="--force-confold" zram-tools || \
        DEBIAN_FRONTEND=noninteractive apt-get install -y \
        -o Dpkg::Options::="--force-confold" systemd-zram-generator
    if systemctl list-unit-files 2>/dev/null | grep -q '^zramswap\.service'; then
        printf 'ALGO=zstd\nPERCENT=50\nPRIORITY=100\n' > /etc/default/zramswap
        systemctl enable --now zramswap
    else
        cat > /etc/systemd/zram-generator.conf <<'CONF'
[zram0]
zram-size = ram / 2
compression-algorithm = zstd
swap-priority = 100
CONF
        systemctl daemon-reload
        systemctl start systemd-zram-setup@zram0.service || true
    fi
fi
sleep 3
echo "── zram aktivt ───────────────────────────────────────────────────────"
zramctl --output NAME,ALGORITHM,DISKSIZE,DATA,ZEROS --bytes 2>/dev/null || true
swapon --show || true

if ! swapon --show=NAME --noheadings 2>/dev/null | grep -q zram; then
    echo
    echo "FEL: ingen zram-swap är aktiv — rör inte /swap.img (du skulle stå utan swap)." >&2
    echo "Kontrollera: systemctl status zramswap  /  zramctl" >&2
    exit 1
fi
echo "zram är aktiv — stänger av disk-swappen."

for f in $SWAPFILES; do
    echo "stänger av $f (tar en stund om det är mycket data)..."
    swapoff "$f"
    if grep -qE "^\s*${f}\s" /etc/fstab 2>/dev/null; then
        sed -i "s|^${f}[[:space:]]|#${f}  # ersatt av zram: se scripts/host-swap-zram.sh\n#|" /etc/fstab
        echo "  kommenterade bort $f i /etc/fstab"
    fi
done

echo
echo "── Efter ─────────────────────────────────────────────────────────────"
free -h
echo
echo "Klart. Enda swapen är nu zram i RAM — tmpfs kan inte längre hamna på disk."
echo "Verifiera efter reboot: swapon --show  → /dev/zram0, ingen /swap.img."
