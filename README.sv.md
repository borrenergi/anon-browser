# anon-browser

En **fail-closed** anonym webbläsare i Docker. Firefox och Tor Browser kör
bakom en Mullvad WireGuard-tunnel med killswitch, och hela skrivbordet
streamas till din vanliga webbläsare — ingen klient att installera, inga
spår på din dator.

## Så funkar det

* **vpn** — gluetun med Mullvad WireGuard. Brandväggen släpper bara igenom
  tunneln: är VPN:et nere når webbläsaren ingenting.
* **browser** — linuxserver/firefox (Selkies-webskrivbord) + Tor Browser,
  som delar VPN-containerns nätverk. Den har ingen egen väg ut.
* **Inga volymer monteras.** Cookies, historik och cache lever bara inne i
  containern och försvinner när den rivs.

## Krav

* Docker med Compose v2 och `/dev/net/tun` på värden.
* Ett Mullvad-konto (16-siffrigt kontonummer).

## Snabbstart

```bash
git clone https://github.com/borrenergi/anon-browser.git
cd anon-browser
cp .env.example .env
nano .env              # klistra in MULLVAD_ACCOUNT=... (16 siffror)

# Engångs: generera WireGuard-nyckel och registrera den hos Mullvad
docker run --rm -v "$PWD:/work" alpine:latest \
  sh /work/scripts/register-mullvad.sh

docker compose up -d --build
```

Öppna **https://localhost:7900** (eller `https://<host>:7900`) och acceptera
det självsignerade certifikatet. HTTPS krävs — Selkies-webbklienten använder
WebCodecs som bara fungerar i en säker kontext.

## Använda

* Skrivbordet startar med **Firefox**. **Tor Browser** finns i startmenyn och
  under *All applications*.
* Sätt `AUTOSTART_TOR=true` i `.env` för att starta Tor Browser direkt i
  stället för Firefox.
* Tor kör **inuti** VPN-tunneln (*Tor over VPN*): din ISP ser bara Mullvad,
  och Tor:s ingångsnod ser bara Mullvads utgång — inte dig. Det kringgår
  också operatörer som blockerar Tor.
* Byt utgångsland med `SERVER_CITIES` i `.env` (`Malmö`, `Stockholm`,
  `Amsterdam`, `Zurich`, `"New York NY"`, …) och kör `docker compose up -d`.

## Verifiera anonymiteten

```bash
./scripts/verify-egress.sh
```

Skriptet kontrollerar att containern går ut via Mullvad
(`mullvad_exit_ip: true`), att dess publika IP skiljer sig från värdens
riktiga IP, och — om Tor Browser är startad — att trafiken via dess
SOCKS-port kommer ut ur Tor-nätet. Lita aldrig på att en container är
"healthy" som bevis på anonymitet.

## Skydda webbgränssnittet

Som standard har UI:t inget lösenord. På ett delat eller exponerat nätverk,
sätt båda:

```ini
BROWSER_PASSWORD=nagot-langt
SELKIES_ENABLE_BASIC_AUTH=true
```

och starta om. Publicera aldrig porten mot internet utan TLS och auth framför
(en reverse proxy som Caddy, Traefik eller nginx).

## Riv och få en ren session

```bash
docker compose down          # allt försvinner
docker compose up -d         # fräsch, tom session
```

Det finns medvetet ingen volym. Vill du ha en persistent profil kan du montera
en volym på `/config` — men det byter bort anonymitet-som-standard.

## Klienten du tittar från (Windows)

Containern lämnar inga spår på värden — men skrivbordet **streamas** till
webbläsaren du tittar i, så bilden finns även på klienten. Det ligger utanför
projektets kontroll. Kör klienten Windows, tänk på:

- **Windows Recall** (Copilot+-PC) tar en skärmbild var ~5:e sekund och sparar
  den lokalt med OCR. Opt-in, men är den på spelas sessionen in på din disk.
- **RDP-cachen** (`%LOCALAPPDATA%\Microsoft\Terminal Server Client\Cache`)
  behåller fragment av fjärrskärmen mellan sessioner.
- **Urklippssynk** kan skicka det du kopierar till ditt Microsoft-konto.
- **Pagefile/hiberfil** kan innehålla skärmminne — BitLocker skyddar i vila.

Kolla och stäng av:

```powershell
# Finns Recall? "DisabledWithPayloadRemoved" = borta, inget att göra.
Get-WindowsOptionalFeature -Online -FeatureName Recall
reg query "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI"

# Om den finns och sparar (administratör):
$p = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'
New-Item -Path $p -Force | Out-Null
New-ItemProperty -Path $p -Name AllowRecallEnablement -PropertyType DWord -Value 0 -Force | Out-Null
New-ItemProperty -Path $p -Name DisableAIDataAnalysis -PropertyType DWord -Value 1 -Force | Out-Null
gpupdate /force

# RDP-cachen + diskkryptering
Remove-Item "$env:LOCALAPPDATA\Microsoft\Terminal Server Client\Cache\*" -Force -ErrorAction SilentlyContinue
manage-bde -status C:
```

I GUI: **Inställningar → System → Urklipp → synkronisera mellan enheter = av**
och **Inställningar → Sekretess och säkerhet → Recall och ögonblicksbilder →
Spara ögonblicksbilder = av**.

Microsoft filtrerar bort RDP-klienter (`mstsc.exe`, VMConnect, AVD, RAIL) från
Recall — att titta över RDP är alltså säkrare än i ett lokalt webbläsarfönster.
Lita inte på det; stäng av Recall.

## Vad skyddet gör och inte gör

**Skyddar mot**

* Att din ISP / ditt lokala nät ser vilka sidor du besöker (de ser WireGuard).
* Att sidor ser din riktiga IP.
* Lokala spår: inget skrivs på värdens disk.
* Tor-blockering hos operatören (Tor går inuti VPN:et).

**Skyddar inte mot**

* Mullvad själva, som känner till ditt konto och din riktiga IP.
* Inloggningar och allt du skriver på sidor — det identifierar dig oavsett.
* Fingeravtryck. Tor Browser hanterar det bra; vanliga Firefox i containern
  gör det inte.
* En komprometterad värd eller Docker-daemon.

## Engångsuppsättning av värden (kräver root, per maskin)

Två hål går inte att stänga från compose — de är egenskaper hos **värden** och
ser olika ut på varje maskin (bryggans namn, värdens adresser, swap-upplägg).
Kör en gång per värd, efter första `docker compose up -d`:

```bash
sudo ./scripts/harden-host.sh --install   # blockerar container -> värdens portar, överlever reboot
sudo ./scripts/host-swap-zram.sh          # ersätter okrypterad disk-swap med zram
```

**Varför det inte kan ske automatiskt:** Dockers INPUT-kedja är per värd,
compose-bryggan heter efter nätverkets id, och swap styrs i `/etc/fstab`.
`harden-host.sh` hittar bryggan själv, så samma kommando funkar på vilken
Linux-värd som helst (`PROJECT=<namn>` om katalogen inte heter `anon-browser`),
och `--install` lägger en systemd-unit så reglerna kommer tillbaka efter reboot.

Utan dessa står följande öppet:

* Webbläsaren når varje port värden publicerar på `0.0.0.0` — andra webbappar
  på `:8080`, adminpaneler, allt — även med VPN:t nere. Det är en lateral väg
  ut ur containern.
* tmpfs-data (/config, Tor-profilen) kan hamna i en okrypterad swapfil på disk
  och överleva teardown.

På **Docker Desktop (Windows/macOS)** kör containrarna i en Linux-VM och
`host.docker.internal` är alltid nåbar; `harden-host.sh` gäller bara inne i
WSL2. Kör stacken på en Linux-värd i stället, eller acceptera värden som en
betrodd gräns.

## Felsökning

| Symtom | Åtgärd |
| --- | --- |
| `interface address is IPv6 but IPv6 is not supported` | Värden saknar IPv6; registreringsskriptet behåller bara IPv4. Kolla att `WIREGUARD_ADDRESSES` i `.env` inte innehåller en IPv6-adress. |
| Sidan laddar aldrig | Webbläsaren väntar på `depends_on: vpn: service_healthy`. Ge tunneln 20–30 s och kolla `docker logs anon-vpn`. |
| `This application requires a secure connection` | Använd `https://…:7900`, inte `http://…:3000`. |
| WireGuard-logg visar bara timeouts | Fel nyckel eller kontots enhetsgräns nådd. Kör om `register-mullvad.sh`. |
| `.env` skriven på Windows | CRLF förstör WireGuard-nyckeln. Skriptet normaliserar; annars `tr -d '\r' < .env > .env.tmp && mv .env.tmp .env`. |

## Licens

MIT — se [LICENSE](LICENSE). English docs: [README.md](README.md).
