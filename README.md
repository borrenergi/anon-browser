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
$EDITOR .env            # paste MULLVAD_ACCOUNT=... and set BROWSER_PASSWORD
                        # (the UI refuses to start without a password)
                        # and BIND_ADDR (the interface to publish on)

# One-time: generate a WireGuard key and register it with Mullvad
docker run --rm -v "$PWD:/work" alpine:latest \
  sh /work/scripts/register-mullvad.sh

docker compose up -d --build
```

Open **https://localhost:7900** (or `https://<host>:7900`) and accept the
self-signed certificate. HTTPS is mandatory — the Selkies web client uses
WebCodecs, which only works in a secure context.

Two desktops are exposed:

| URL | Desktop |
| --- | --- |
| `https://<host>:7900` | Firefox — a normal browser on the VPN |
| `https://<host>:7901` | Tor Browser — starts at the **Safest** security level |

Both share the same Mullvad tunnel. To keep Firefox and Tor apart, use 7900
for ordinary anonymous browsing and 7901 for `.onion` sites.

## Using it

* **Tor Browser** lives in its own desktop on port 7901 and starts at the
  **Safest** security level (JavaScript disabled). Press **Connect** once per
  session; tick *Always connect automatically* to skip the prompt.
  The level is forced by a `user.js` in the profile, written by
  `/usr/local/bin/tor-browser` — remove that line if you want stock behaviour.
  Tor Browser's own mapping is `1 = Safest, 2 = Safer, 4 = Standard`.
* On the Firefox desktop (7900), Tor Browser is also available from the
  desktop menu — but it shares the Tor ports (9150/9151) with the 7901
  desktop, so run it in one place at a time.
* Tor runs **inside** the VPN tunnel (*Tor over VPN*): your ISP only sees
  Mullvad, and the Tor entry guard only sees Mullvad's exit — not you.
  This also bypasses ISP-level Tor blocking.
* Change exit country with `SERVER_CITIES` in `.env`
  (`Malmö`, `Stockholm`, `Amsterdam`, `Zurich`, `"New York NY"`, …) and
  `docker compose up -d`.


## Hardening

The image is locked down by default:

* `HARDEN_DESKTOP=true` — no terminal, no sudo, no file transfers in the desktop.
* `SELKIES_COMMAND_ENABLED=false`, `SELKIES_FILE_TRANSFERS=''` — the control
  API cannot start processes or move files.
* Clipboard, webcam, microphone and printing are disabled.
* `SELKIES_ALLOWED_ORIGINS` should be set to the exact UI origins; a foreign
  Origin is rejected with 403 by the Selkies backend.
* The desktop user is **not** in `sudo` or `docker`.
* `no-new-privileges`, `pids_limit` and `mem_limit` are set on both desktops.
* Tor Browser's profile and downloads live in tmpfs; the launcher pins
  `profiles.ini` to a fixed profile and seeds `security_slider = 1` (Safest),
  then restarts it once at boot so the security-level dialog never appears.

### One-time host setup (needs root, per host)

The two remaining gaps are properties of the **host**, not of this compose
file, so `docker compose up` cannot close them — and they differ on every
machine (bridge name, host addresses, swap layout). Run these once per host,
after the first `docker compose up -d`:

```bash
sudo ./scripts/harden-host.sh --install   # block container -> host ports, survives reboot
sudo ./scripts/host-swap-zram.sh          # replace unencrypted disk swap with zram
```

**Why it cannot be automatic:** Docker's INPUT chain is per-host, the compose
bridge is named after the network id, and swap is configured in `/etc/fstab`.
`harden-host.sh` discovers the bridge itself, so the same command works on any
Linux host (`PROJECT=<name>` if your directory is not `anon-browser`), and
`--install` adds a systemd unit so the rules come back after a reboot.

What stays open if you skip them:

* The browser can reach every port the host publishes on `0.0.0.0` — other web
  apps on `:8080`, admin panels, anything — even while the VPN is down. That is
  a lateral path out of the container.
* tmpfs data (/config, the Tor profile) can be written to an unencrypted swap
  file on disk and survive teardown.

On **Docker Desktop (Windows/macOS)** the containers run inside a Linux VM and
`host.docker.internal` is always reachable; `harden-host.sh` only applies inside
WSL2. There, either run the stack on a Linux host or accept the host as a
trusted boundary.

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

## Threat model: the machine you watch from

The container leaves no traces on the host — but the desktop is *streamed* to
whatever browser you watch it in, so the pixels also exist on the client. That
is outside this project's control, and worth knowing if the client is Windows:

* **Windows Recall** (Windows 11 Copilot+ PCs) snapshots the screen every few
  seconds and stores it locally with OCR. If Recall is enabled, the anonymous
  session is being screenshotted on your own machine.
* **RDP bitmap cache** (`%LOCALAPPDATA%\\Microsoft\\Terminal Server Client\\Cache`)
  keeps fragments of the remote screen between sessions.
* **Cloud clipboard sync** can send anything you copy — a screenshot included —
  to your Microsoft account.
* **Pagefile / hiberfil** may hold screen memory; full-disk encryption
  (BitLocker) is what protects that at rest.
* A corporate EDR/MDM agent on the client can see whatever is on screen.

Turning Recall and clipboard sync off, clearing the RDP cache, and enabling
BitLocker closes most of it. If a session must not touch a Windows client at
all, watch it from a machine you control end to end (e.g. a Linux desktop) or
from the host's own console instead of RDP.

### Check and disable it on a Windows client

```powershell
# Is Recall even present? "DisabledWithPayloadRemoved" means it is gone.
Get-WindowsOptionalFeature -Online -FeatureName Recall

# Is snapshot saving blocked by policy? (no output = no policy set)
reg query "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI"
```

If Recall is present and saving snapshots, disable it for good
(elevated PowerShell):

```powershell
$p = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'
New-Item -Path $p -Force | Out-Null
New-ItemProperty -Path $p -Name AllowRecallEnablement -PropertyType DWord -Value 0 -Force | Out-Null
New-ItemProperty -Path $p -Name DisableAIDataAnalysis -PropertyType DWord -Value 1 -Force | Out-Null
gpupdate /force
Get-ItemProperty -Path $p | Select AllowRecallEnablement, DisableAIDataAnalysis  # expect 0 / 1
```

The smaller leaks, same machine:

```powershell
# Remote desktop screen cache
Remove-Item "$env:LOCALAPPDATA\Microsoft\Terminal Server Client\Cache\*" -Force -ErrorAction SilentlyContinue

# Disk encryption — protects pagefile/hiberfil at rest
manage-bde -status C:
```

In the GUI: **Settings → System → Clipboard → sync across devices = off**, and
**Settings → Privacy & security → Recall & snapshots → Save snapshots = off**.

Microsoft filters supported remote-desktop clients (`mstsc.exe`, VMConnect,
Azure Virtual Desktop, RAIL windows) out of Recall snapshots, so watching the
desktop over RDP is safer than watching it in a local browser window — but
don't rely on that: turn Recall off.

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
