#!/bin/sh
# ─────────────────────────────────────────────────────────────────────────
# register-mullvad.sh
#
# Generates a WireGuard key pair, registers the public key with Mullvad's
# API and writes the private key + assigned address back into .env.
#
# Run it once, from the project directory, without installing anything
# on the host:
#
#   docker run --rm -v "$PWD:/work" alpine:latest sh /work/scripts/register-mullvad.sh
# ─────────────────────────────────────────────────────────────────────────
set -eu

WORK_DIR="${WORK_DIR:-/work}"
ENV_FILE="$WORK_DIR/.env"
EXAMPLE_FILE="$WORK_DIR/.env.example"

# First run: create .env from the example so there is something to edit.
if [ ! -f "$ENV_FILE" ]; then
    cp "$EXAMPLE_FILE" "$ENV_FILE"
    echo "==> Skapade $ENV_FILE från .env.example."
fi

# Normalise CRLF (editing .env on Windows leaves \r in every value, which
# silently breaks the WireGuard key). Keep a single LF-terminated copy.
if grep -q "$(printf '\r')" "$ENV_FILE" 2>/dev/null; then
    echo "==> Normaliserar radbrytningar (CRLF -> LF)..."
    tr -d '\r' < "$ENV_FILE" > "$ENV_FILE.tmp"
    mv "$ENV_FILE.tmp" "$ENV_FILE"
fi

ACCOUNT="$(grep -E '^MULLVAD_ACCOUNT=' "$ENV_FILE" | cut -d= -f2 | tr -d ' \r\n')"
if [ -z "$ACCOUNT" ]; then
    echo "!! FEL: MULLVAD_ACCOUNT är tomt i .env. Fyll i ditt 16-siffriga kontonummer först." >&2
    exit 1
fi
case "$ACCOUNT" in
    *[!0-9]*|'') echo "!! FEL: MULLVAD_ACCOUNT ska vara enbart siffror (16 st)." >&2; exit 1 ;;
esac
if [ "${#ACCOUNT}" -ne 16 ]; then
    echo "!! VARNING: kontonumret har ${#ACCOUNT} tecken, förväntat 16. Fortsätter ändå." >&2
fi

echo "==> Installerar wireguard-tools + curl i engångscontainern..."
apk add --no-cache wireguard-tools curl >/dev/null 2>&1

echo "==> Genererar WireGuard-nyckelpar..."
PRIVKEY="$(wg genkey)"
PUBKEY="$(printf '%s' "$PRIVKEY" | wg pubkey)"

echo "==> Registrerar publik nyckel hos Mullvad..."
ADDRESSES="$(curl -fsS https://api.mullvad.net/wg/ \
    -d account="$ACCOUNT" \
    --data-urlencode pubkey="$PUBKEY" || true)"

if [ -z "$ADDRESSES" ]; then
    echo "!! FEL: Mullvad gav inget svar. Fel kontonummer eller nyckelgräns nådd?" >&2
    exit 1
fi

# Docker hosts without IPv6 refuse gluetun's IPv6 address, so keep IPv4 only.
ADDRESSES="$(printf '%s' "$ADDRESSES" | cut -d, -f1)"
case "$ADDRESSES" in
    */*) : ;;
    *) ADDRESSES="$ADDRESSES/32" ;;
esac
echo "==> Använder IPv4-adress: $ADDRESSES"

# Write with awk so it works the same in alpine and on any host.
awk -v key="$PRIVKEY" -v addr="$ADDRESSES" '
    /^WIREGUARD_PRIVATE_KEY=/ { print "WIREGUARD_PRIVATE_KEY=" key; next }
    /^WIREGUARD_ADDRESSES=/   { print "WIREGUARD_ADDRESSES=" addr;  next }
    { print }
' "$ENV_FILE" > "$ENV_FILE.tmp"
mv "$ENV_FILE.tmp" "$ENV_FILE"

echo "==> KLART. .env är ifylld med nyckel + adress."
echo "    Starta med: docker compose up -d --build"
