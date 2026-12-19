# 🦫 BeaverHabits – Proxmox-Installer

Ein-Klick-Installer für [BeaverHabits](https://github.com/daya0576/beaverhabits) auf Proxmox VE –
im Stil der [Proxmox VE Community Scripts](https://community-scripts.org/).

**BeaverHabits** ist ein selbstgehosteter Gewohnheits-Tracker **ohne Ziele** („self-hosted habit
tracking app without Goals", inspiriert von Loop Habit Tracker): Tages-Grid zum Abhaken, Streaks,
Heatmaps, Tags/Filter, Statistiken, tägliche Notizen, Export/Import (JSON), API-Tokens, Demo-Modus
und optionale iOS-/iPadOS-App mit Sync. Die Web-UI ist eine FastAPI-/NiceGUI-App (Port 8080),
die Daten liegen lokal im Container – keine Cloud, keine externen Dienste nötig.

**Inklusive ModernUI:** einer modernen React/Vite-Oberfläche unter `/modern/`, die die klassische
UI ergänzt (gleicher Account, gleiche Daten, gleiche API). Die klassische Oberfläche bleibt unter
`/` jederzeit erreichbar.

> Upstream-Lizenz: MIT (siehe [daya0576/beaverhabits](https://github.com/daya0576/beaverhabits)).
> Dieses Repo enthält nur den Installer (MIT).

## Voraussetzungen

1. **Proxmox VE** (getestet auf PVE 9.1; Debian-13-Template wird bevorzugt, Debian 12 als Fallback,
   Template wird bei Bedarf automatisch geladen; arch-bewusst amd64/arm64).
2. **Internetverbindung** des Proxmox-Hosts und des Containers (Template, GitHub-Release,
   uv-Binary, Python 3.14 und Pakete von PyPI/GitHub).
3. **Port 8080** im LAN erreichbar. Keine Portfreigabe ins Internet – für Fernzugriff einen
   Reverse Proxy mit HTTPS davorsetzen.

## Installation (Einzeiler, auf dem Proxmox-Host als root)

```bash
bash -c "$(wget --no-cache --no-cookies --header="Cache-Control: no-cache" -qLO - https://raw.githubusercontent.com/HatchetMan111/BeaverHabitServer/main/install/beaverhabits.sh)"
```

Das Script:

- erstellt einen **unprivilegierten LXC** (Default: 2 vCPU, 1024 MB RAM, 4 GB Disk, 512 MB Swap,
  Debian 13 bevorzugt, Debian 12 als Fallback, arch-bewusst amd64/arm64,
  `nesting=1,keyctl=1`, `onboot=1`, Hostname `beaverhabits`, nächste freie CT-ID ab 200).
  Der Container-Start wird aktiv verifiziert (`pct create --start` meldet Spawn-Fehler
  nicht über den Exit-Code).
- **Storage-Auto-Wahl:** Thin-Pools (`lvmthin`, `zfspool`, `btrfs`) zuerst – aber nur,
  wenn `pvesm status` genug freien Platz für die Disk **plus 2 GB Puffer** meldet. Ist ein
  Thin-Pool fast voll (z. B. `local-lvm` mit < 6 GB frei bei 4-GB-Disk), weicht der
  Installer mit deutlicher Warnung auf einen Storage mit genug Platz aus (z. B. `local`).
  Mit `--storage NAME` überschreibbar. So wird verhindert, dass ein fast voller Thin-Pool
  beim Schreiben die VMs des Hosts mitreißt.
- installiert **uv** aus dem offiziellen GitHub-Release (SHA-256-geprüft, Fallback
  `releases.astral.sh`), lässt uv **Python 3.14** (passend zu `.python-version` des Repos)
  herunterladen und synchronisiert die Abhängigkeiten aus `uv.lock` mit
  `uv sync --frozen --no-install-project --no-dev` (deterministisch, ohne Build-Abhängigkeiten).
  Der uv-Cache wird danach geleert (spart Disk auf der kompakten 4-GB-Disk).
- klont **BeaverHabits** aus dem offiziellen Repo (Standard: neuestes GitHub-Release,
  Fallback gepinnt `v0.11.1`; `--version REF` pinnt) nach `/opt/beaverhabits`.
- lädt die **ModernUI** (React/Vite-Bundle + `modern_app.py`-Wrapper) aus diesem Repo
  (`main`-Tarball) nach `/opt/beaverhabits-modern` – **außerhalb** des Upstream-Checkouts,
  damit Updates sie nicht überschreiben. Gunicorn startet dann `modern_app:app`
  (`PYTHONPATH=/opt/beaverhabits-modern`); der Wrapper importiert die unveränderte
  Upstream-App und mountet das Frontend unter `/modern/`. Schlägt der Download fehl oder
  fehlt das Frontend, läuft die klassische UI (`beaverhabits.main:app`) unter `/` weiter.
- legt einen **Systemuser `beaverhabits`** (nologin) an; Dienst und Daten gehören nicht root.
- erzeugt eine **Env-Datei** `/etc/beaverhabits/beaverhabits.env` (Modus `0600`) mit
  `ENV=production`, `HABITS_STORAGE=USER_DISK`, `NICEGUI_STORAGE_PATH` sowie **zufällig
  generierten Secrets** (`JWT_SECRET`, `NICEGUI_STORAGE_SECRET`,
  `RESET_PASSWORD_TOKEN_SECRET`). Die Datei bleibt bei `--update` unangetastet.
- richtet **systemd** ein (`beaverhabits.service`, `User=beaverhabits`,
  `WorkingDirectory=/opt/beaverhabits`, `Restart=always`, `NoNewPrivileges=true`,
  `ProtectSystem=full`): `gunicorn modern_app:app --bind 0.0.0.0:8080
  -w 1 -k uvicorn_worker.UvicornWorker` (bzw. `beaverhabits.main:app` ohne ModernUI) –
  **kein Docker**, kein Dev-Server.
  Secrets kommen aus der Env-Datei, `HOME=/var/lib/beaverhabits`, `TZ` = Host-Zeitzone
  (Fallback `Europe/Berlin`).
- verifiziert: Service aktiv + enabled, `/health` antwortet im CT **und** vom Proxmox-Host
  mit HTTP 200, `/register` liefert HTTP 200, `/modern/` liefert HTTP 200 (ModernUI),
  `habits.db` vorhanden, Env-Datei `0600`, `onboot=1`.

Am Ende bekommst du die URLs:

- **ModernUI (empfohlen):** `http://<LXC-IP>:8080/modern/` → Account erstellen / anmelden
- **Klassische UI:** `http://<LXC-IP>:8080/` (gleicher Account, gleiche Daten)
- **App-Verzeichnis:** `/opt/beaverhabits` (Git-Checkout)
- **ModernUI:** `/opt/beaverhabits-modern` (`modern_app.py` + `static/`, root-owned, read-only)
- **Daten:** `/opt/beaverhabits/.user`
  - `habits.db` (SQLite: Benutzer/Auth, Bilder, …)
  - `<email>.json` (Habit-Listen bei `HABITS_STORAGE=USER_DISK`)
  - `.nicegui/` (Session-/NiceGUI-Storage)
- **Env/Secrets:** `/etc/beaverhabits/beaverhabits.env` (`0600`, root)
- **Zustand/uv-Python:** `/var/lib/beaverhabits` (HOME des Dienstusers)

### Optionen (hinter dem schließenden Anführungszeichen anhängen)

```bash
... " --id 211 --storage local --cores 2 --memory 1024 --rootfs 4
... " --ip 192.168.1.50/24 --gateway 192.168.1.1                    # statische IP
... " --password MeinRootPW --sshkey /root/.ssh/id_ed25519.pub
... " --port 8090 --tz Europe/Berlin --version v0.11.1
... " --yes                                                         # keine Rückfragen (Defaults)
```

| Option | Beschreibung | Default |
|---|---|---|
| `--id ID` | Container-ID | nächste freie ab 200 |
| `--hostname NAME` | Container-Hostname | `beaverhabits` |
| `--storage NAME` | Storage für rootfs | automatisch (Thin-Pool zuerst, mit Platzprüfung) |
| `--rootfs GB` | Disk-Größe | `4` (min. 4) |
| `--cores N` | vCPUs | `2` |
| `--memory MB` | RAM | `1024` |
| `--swap MB` | Swap | `512` |
| `--bridge BR` | Netzwerk-Bridge | `vmbr0` |
| `--ip CIDR` | statische IP statt DHCP (+ `--gateway`) | `dhcp` |
| `--gateway GW` | Gateway für statische IP | – |
| `--password PW` | Root-Passwort des CT | automatisch generiert |
| `--sshkey PFAD\|URL` | SSH-Public-Key für root im CT | – |
| `--tz ZONE` | Zeitzone im CT | Host-Zeitzone, sonst `Europe/Berlin` |
| `--port PORT` | Web-Port (Nicht-root: 1024–65535) | `8080` |
| `--version REF` | Upstream-Tag/Branch/Commit | neuestes GitHub-Release (Fallback `v0.11.1`) |
| `--privileged` | privilegierter Container (nicht empfohlen) | unprivileged |
| `--force` | vorhandenen Container mit gleichem Hostnamen löschen und neu anlegen | – |
| `--yes` / `-y` / `--non-interactive` | keine Rückfragen, Defaults verwenden | interaktiv bei TTY |
| `--update` | BeaverHabits aktualisieren (Daten + Secrets bleiben) | – |
| `--uninstall` | Container stoppen und löschen (alle Daten weg!) | – |
| `--status` | Status, Service, Version, Daten, URL | – |
| `--debug` | vollständiges `bash -x`-Trace | – |

## Nach der Installation

1. `http://<CT-IP>:8080/modern/` öffnen und den **ersten Account anlegen** („Konto erstellen“)
   oder dich mit einem bestehenden BeaverHabits-Konto anmelden. Das Konto gilt für beide UIs.
   (Die Registrierung ist standardmäßig offen – deshalb gleich nach der Installation
   registrieren. Wer die Seite nur für sich nutzt, kann die Registrierung später in der
   Env-Datei einschränken, z. B. `MAX_USER_COUNT=1` oder
   `REQUIRE_ADMIN_FOR_REGISTRATION=true` mit `ADMIN_EMAIL=…`, danach
   `systemctl restart beaverhabits`.)
2. Gewohnheiten anlegen und täglich abhaken – Grid, Streaks, Heatmap, Statistiken, Tags,
   tägliche Notizen, Export/Import und API-Tokens (`/gui/tokens` in der klassischen UI).
3. Optional iOS-/iPadOS-App-Sync: siehe Upstream-Wiki
   ([iOS Native App](https://github.com/daya0576/beaverhabits/wiki/iOS-Native-App)).

## ✨ ModernUI – die moderne Oberfläche

Die ModernUI ist eine React/Vite-Single-Page-App, die vom selben FastAPI-Prozess unter
`/modern/` ausgeliefert wird (Hash-Routen: `#/today`, `#/matrix`, `#/habits`, `#/stats`).
Sie nutzt die bestehende Anmeldung (`/auth/login`, `/auth/register`) und die offizielle
REST-API (`/api/v1` – gleiche Datenbank, gleiche JSON-/SQLite-Daten). Es gibt keine separate
Anmeldung, keine zweite Datenbank und keine Änderung am Upstream-Checkout.

**Was die UI kann:**

- **Login & Registrierung:** eigenständige Anmeldeseite mit Passwort-Anzeige, Konto erstellen,
  Fehlermeldungen und Link zur klassischen Oberfläche.
- **Heute:** Tagesfortschritt als Ring, 7-Tage-Verlauf, Gewohnheitsliste mit großem
  Abhak-Kreis, Serien-/Zeitfenster-Pills, Tags, Mini-Wochenanzeige und Notiz-Markierung.
- **Verlauf:** Tages-Grid (7 / 14 / 30 Tage) mit antippbaren Tageszellen, Heute-Spalte,
  Notiz-Punkt und Legende.
- **Gewohnheiten:** anlegen, bearbeiten, sortieren (↑/↓), Favorit (★), Tags, tägliches Ziel
  oder flexible Häufigkeit (z. B. 3× pro Woche, 2× alle 2 Wochen), archivieren,
  reaktivieren, endgültig löschen (mit Bestätigung).
- **Detail-Modal:** Serie, beste Serie, Gesamt, 30-Tage-Quote, 26-Wochen-Heatmap, Notiz für
  heute und letzte Notizen.
- **Statistik:** Kennzahlen (aktiv, gesamt, längste Serie, 30-Tage-Quote), 30-Tage-Balkenchart,
  aggregierte Heatmap über 26 Wochen und Detailkarten je Gewohnheit.
- **Design & Bedienung:** Heller/dunkler Modus (System + Umschalter), Inter Variable (lokal
  gebündelt, offline-fähig), responsives Layout mit Sidebar (Desktop) und Bottom-Nav (Mobil),
  Toasts, Tastatur-freundliche Modals. **Mobil gehärtet:** Eingabefelder 16 px auf Touch-Geräten
  (verhindert iOS-Safari-Auto-Zoom), `html/body` mit `overflow-x: clip` + `overscroll-behavior-x: none`,
  innere Scroller (Matrix/Heatmap/Tabs) mit `overscroll-behavior-x: contain` – die Seite lässt
  sich mobil nicht seitlich verschieben.

**Architektur:**

```
ui/                              # React/Vite-Quellcode (Node nur zum Bauen nötig)
└── src/ …                       # App, Views, API-Client, Styles
modern/
├── modern_app.py                # Wrapper: importiert beaverhabits.main:app, mountet /modern
└── static/                      # vorkompiliertes Bundle (index.html, assets/*.js|css|woff2)
```

Der Installer lädt `modern/` aus diesem Repo (`main`-Tarball) nach `/opt/beaverhabits-modern`
und schreibt `PYTHONPATH=/opt/beaverhabits-modern` + `ExecStart=… gunicorn modern_app:app`.
Ist die ModernUI nicht verfügbar, schreibt er die Unit wieder auf `beaverhabits.main:app`
(klassische UI) – der Dienst bleibt in jedem Fall erreichbar.

ModernUI bauen (nur nach Änderungen an `ui/`):

```bash
cd ui && npm ci && npm run build   # schreibt nach ../modern/static
```

### Update (neuestes Release, Daten + Secrets bleiben erhalten)

```bash
bash -c "$(wget --no-cache --no-cookies --header="Cache-Control: no-cache" -qLO - https://raw.githubusercontent.com/HatchetMan111/BeaverHabitServer/main/install/beaverhabits.sh)" --update
```

Ablauf: Dienst stoppen → Upstream-Tag holen/auschecken → `uv sync --frozen --no-install-project
--no-dev` → ModernUI aktualisieren (`/opt/beaverhabits-modern`) → systemd-Unit aktualisieren
→ starten → `/health` (+ `/modern/`) verifizieren.
`/opt/beaverhabits/.user` und `/etc/beaverhabits/beaverhabits.env` bleiben unangetastet.
Mit `--version REF` lässt sich ein Release/Branch/Commit pinnen.

### Status

```bash
bash -c "$(wget --no-cache --no-cookies --header="Cache-Control: no-cache" -qLO - https://raw.githubusercontent.com/HatchetMan111/BeaverHabitServer/main/install/beaverhabits.sh)" --status
```

### Deinstallieren

```bash
bash -c "$(wget --no-cache --no-cookies --header="Cache-Control: no-cache" -qLO - https://raw.githubusercontent.com/HatchetMan111/BeaverHabitServer/main/install/beaverhabits.sh)" --uninstall
```

Der Container wird gestoppt und mit `--purge` gelöscht – **alle Daten und Secrets gehen verloren**.
Vorher ggf. Backup ziehen (`vzdump <CTID>`).

## Ressourcen

| Lastprofil | vCPU | RAM | Disk |
|---|---|---|---|
| leicht (1–2 Nutzer) | 1 | 512–1024 MB | 4–6 GB |
| Default des Installers | 2 | 1024 MB | 4 GB |
| mehr Nutzer / Komfort | 2 | 2048 MB | 8 GB |

Der Dienst läuft mit einem einzigen Uvicorn-Worker (NiceGUI-Sessions brauchen das);
der Speicherbedarf ist moderat, der Platzbedarf liegt nach der Installation grob bei
~1–2 GB (Debian-Basis, Python 3.14, venv).

## Hinweise & Stolpersteine

- **Kein Docker, kein root-Dienst:** App und venv laufen unter dem Systemuser
  `beaverhabits`; der Port muss deshalb ≥ 1024 sein.
- **Secrets:** `JWT_SECRET`, `NICEGUI_STORAGE_SECRET` und
  `RESET_PASSWORD_TOKEN_SECRET` werden beim ersten Lauf zufällig erzeugt und stehen in
  `/etc/beaverhabits/beaverhabits.env` (0600). Nicht im laufenden Betrieb ändern – ein
  neues `JWT_SECRET` meldet alle Nutzer ab. Backup der Datei nicht vergessen.
- **Datenhaltung:** Default ist `HABITS_STORAGE=USER_DISK` (Habit-Listen als JSON unter
  `/opt/beaverhabits/.user/<email>.json`); Benutzer/Auth und Bilder liegen in
  `/opt/beaverhabits/.user/habits.db`. Backup des CT (`vzdump`) deckt beides ab.
- **Backup im Dienst:** Upstream kann tägliche Backups über `ENABLE_DAILY_BACKUP=true`
  aktivieren (optional in der Env-Datei ergänzen).
- **Speicherplatz:** Der Installer prüft vor `pct create` den freien Platz des Ziel-Storages
  und weicht von fast vollen Thin-Pools auf Storage mit genug Platz aus. Trotzdem gilt:
  `pvesm status` im Blick behalten – die Disk ist nur 4 GB groß.
- **Netzwerk/DHCP:** Der CT bekommt per Default DHCP. Für stabile URLs eine
  DHCP-Reservierung im Router setzen oder `--ip`/`--gateway` verwenden. DNS im Container
  wird beim Setup geprüft und bei Bedarf mit Fallback-Nameservern + dhclient-Hook
  abgesichert.
- **HTTPS/Reverse Proxy:** Port 8080 nicht ins Internet freigeben. Hinter einem
  HTTPS-Reverse-Proxy kann in der Env-Datei `NICEGUI_SESSION_HTTPS_ONLY=true` gesetzt
  werden.
- **Python/uv:** uv und Python 3.14 kommen aus GitHub-Releases; Install/Update brauchen
  Internetzugang des Containers. Der `uv.lock`-Stand des jeweiligen Upstream-Releases wird
  verwendet (`--frozen`).
- **Erster Start:** Die Web-UI braucht nach dem Start einige Sekunden, bis `/health`
  antwortet (NiceGUI/FastAPI-Import). Der Installer wartet bis zu 3 Minuten.
- **ModernUI nicht erreichbar (404):** prüfen, ob `/opt/beaverhabits-modern/modern_app.py`
  und `static/index.html` existieren und die Unit `PYTHONPATH=/opt/beaverhabits-modern` sowie
  `gunicorn modern_app:app` nutzt (`pct exec <ID> -- systemctl cat beaverhabits`). Ein erneutes
  `--update` installiert die ModernUI nach; die klassische UI unter `/` bleibt unabhängig davon
  erreichbar. Der ModernUI-Download läuft über
  `https://github.com/HatchetMan111/BeaverHabitServer/archive/refs/heads/main.tar.gz`.

## Tests (Mock-Harness)

```bash
bash harness/run.sh       # 228 Assertions, mockt pct/qm/pvesm/pveam/curl/wget/openssl
bash harness/run.sh -v    # bei Fehlern mit Logauszug
```

Der Harness prüft den Host-Teil des Installers end-to-end gegen gemockte Proxmox-Werkzeuge
(Storage-Auto-Wahl inkl. fast-vollem Thin-Pool, Template/Arch, ID-Konflikte, statische IP,
Update, Status, Uninstall, Fehlerkette) und statisch das In-Container-Setup (`bash -n`,
uv/Python-Sync, ModernUI-Deploy inkl. Fallback, systemd-Unit, Secrets, Health-Check,
Nicht-root-Service).

## Projektstruktur

```
BeaverHabitServer/
├── install/beaverhabits.sh   # Host-Installer = Ziel des One-Liners
├── harness/run.sh            # Mock-Harness (228 Assertions)
├── ui/                       # ModernUI: React/Vite-Quellcode
├── modern/                   # ModernUI: Wrapper + vorkompiliertes Bundle
│   ├── modern_app.py
│   └── static/
├── README.md
└── LICENSE
```
