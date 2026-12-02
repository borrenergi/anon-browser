# anon-browser

A **fail-closed** anonymous browser in Docker. Firefox and Tor Browser run
behind a Mullvad WireGuard tunnel with a killswitch, and the whole desktop is
streamed to your normal browser — no client software, no local traces.

```
      your browser  ──https──►  ┌──────────── docker ────────────┐
                                │  gluetun (Mullvad, killswitch) │
                                │      │ shared netns            │
                                │  browser: Firefox + Tor Browser│
                                └────────────────────────────────┘
```

* **vpn** — [gluetun](https://github.com/qdm12/docker-gluetun) with a Mullvad
  WireGuard tunnel. Its firewall drops everything that is not the tunnel:
  if the VPN is down, nothing gets out.
* **browser** — [linuxserver/firefox](https://docs.linuxserver.io/images/docker-firefox/)
  (Selkies web desktop) plus **Tor Browser**, sharing the VPN container's
  network namespace. It has no route of its own.
* **No volumes are mounted.** Cookies, history and caches live only inside
  the container and disappear when it is removed.

![Tor Browser running in the Selkies desktop, behind the Mullvad tunnel](docs/screenshot.png)

## Requirements

* Docker Engine with Compose v2, and `/dev/net/tun` on the host
  (Linux natively; Docker Desktop on Windows/macOS provides it).
* A [Mullvad](https://mullvad.net/) account (16-digit account number).

## Quick start

```bash
git clone https://github.com/borrenergi/anon-browser.git
cd anon-browser
cp .env.example .env
$EDITOR .env            # paste MULLVAD_ACCOUNT=... (16 digits)

# One-time: generate a WireGuard key and register it with Mullvad
docker run --rm -v "$PWD:/work" alpine:latest \
  sh /work/scripts/register-mullvad.sh

docker compose up -d --build
```

Open **https://localhost:7900** (or `https://<host>:7900`) and accept the
self-signed certificate. HTTPS is mandatory — the Selkies web client uses
WebCodecs, which only works in a secure context.

## Using it

* The desktop starts with **Firefox**. **Tor Browser** is in the start menu
  and under *All applications*.
* Set `AUTOSTART_TOR=true` in `.env` to start Tor Browser as the main app
  instead of Firefox (this is what `~/dockers/anon-browser` on ubuntu12 runs).
  Tor Browser then asks you to press **Connect** once per session — tick
  *Always connect automatically* if you want it to skip the prompt.
* Tor runs **inside** the VPN tunnel (*Tor over VPN*): your ISP only sees
  Mullvad, and the Tor entry guard only sees Mullvad's exit — not you.
  This also bypasses ISP-level Tor blocking.
* Change exit country with `SERVER_CITIES` in `.env`
  (`Malmö`, `Stockholm`, `Amsterdam`, `Zurich`, `"New York NY"`, …) and
  `docker compose up -d`.

## Verify it is actually anonymous

```bash
./scripts/verify-egress.sh
```

It checks that the browser container exits via Mullvad
(`mullvad_exit_ip: true`), that its public IP differs from the host's real
IP, and — if Tor Browser is running — that traffic through its SOCKS port
comes out of the Tor network. Never trust a container being "healthy" as
proof of anonymity.

## Protect the web UI

By default the UI has no password. On a shared or exposed network set both:

```ini
BROWSER_PASSWORD=something-long
SELKIES_ENABLE_BASIC_AUTH=true
```

and restart. Never publish the port to the internet without TLS and auth in
front of it (a reverse proxy such as Caddy, Traefik or nginx).

## Teardown / pristine sessions

```bash
docker compose down          # everything is gone
docker compose up -d         # fresh, empty session
```

There is deliberately no volume. If you want a persistent profile, mount a
volume at `/config` — that trades anonymity-by-default for convenience.

## What this does and does not protect against

**Protects against**

* Your ISP / local network seeing which sites you visit (they see WireGuard).
* Sites seeing your real IP.
* Local traces: nothing is written to the host disk.
* Tor blocking by your ISP (Tor is inside the VPN).

**Does not protect against**

* Mullvad itself, which knows your account and your real IP.
* Logins and anything you type into sites — that identifies you regardless.
* Browser fingerprinting. Tor Browser mitigates this well; plain Firefox in
  the container does not.
* A compromised host or Docker daemon.

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| `interface address is IPv6 but IPv6 is not supported` | Your host lacks IPv6; the registration script already keeps IPv4 only. Check `.env` for a hand-edited IPv6 address in `WIREGUARD_ADDRESSES`. |
| Container starts but the page never loads | The browser waits for `depends_on: vpn: service_healthy`. Give the tunnel 20–30 s and check `docker logs anon-vpn`. |
| `This application requires a secure connection` | Use `https://…:7900`, not `http://…:3000`. |
| WireGuard logs show only timeouts | Wrong key, or the account's device limit is reached. Re-run `register-mullvad.sh`. |
| `.env` written on Windows | CRLF breaks the WireGuard key. `register-mullvad.sh` normalises it; otherwise run `tr -d '\r' < .env > .env.tmp && mv .env.tmp .env`. |

## Layout

```
docker-compose.yml          two services: vpn + browser
.env.example                configuration template (no secrets)
scripts/register-mullvad.sh one-time WireGuard key registration
scripts/verify-egress.sh    leak test: Mullvad exit + Tor check
browser/Dockerfile          linuxserver/firefox + GPG-verified Tor Browser
browser/root/               launcher, .desktop entry, menu, autostart hook
```

Tor Browser is downloaded from `dist.torproject.org` at build time and its
OpenPGP signature is verified against the Tor Browser Developers signing key
(`EF6E286DDA85EA2A4BA7DE684E2C6E8793298290`) before unpacking.

## License

MIT — see [LICENSE](LICENSE). Svenska instruktioner: [README.sv.md](README.sv.md).
