#!/usr/bin/env bash
# =============================================================================
#  🦫 BeaverHabits – One-Click-Installer (Proxmox VE)
#  https://github.com/HatchetMan111/BeaverHabitServer
#
#  Erstellt einen unprivilegierten LXC-Container und installiert darin
#  BeaverHabits (https://github.com/daya0576/beaverhabits): den selbst-
#  gehosteten Gewohnheits-Tracker ohne Ziele ("self-hosted habit tracking
#  app without Goals") – Tages-Grid zum Abhaken, Streaks, Heatmaps, Tags,
#  Statistiken, Export/Import, API-Tokens und optional iOS-Sync.
#
#  Architektur im Container: natives Python 3.14 (von uv verwaltet) +
#  FastAPI/NiceGUI-App aus dem Upstream-Repo, als systemd-Service
#  (gunicorn + uvicorn-Worker) unter eigenem Systemuser, KEIN Docker,
#  kein root-Dienst. Secrets (JWT, Session, Reset) werden automatisch
#  generiert und liegen in /etc/beaverhabits/beaverhabits.env (0600).
#  Daten liegen unter /opt/beaverhabits/.user. Dazu kommt die ModernUI
#  (React/Vite-SPA, /opt/beaverhabits-modern) unter /modern/ – gleicher
#  Account, gleiche Daten; die klassische UI bleibt unter / erreichbar.
#  Web-UI auf Port 8080; beim ersten Aufruf /modern/ → Konto erstellen.
#
#  Installation (auf dem Proxmox-Host als root):
#    bash -c "$(wget --no-cache --no-cookies --header="Cache-Control: no-cache" -qLO - https://raw.githubusercontent.com/HatchetMan111/BeaverHabitServer/main/install/beaverhabits.sh)"
#
#  Mit Optionen (direkt hinter dem schließenden Anführungszeichen):
#    ... " --id 211 --ip 192.168.1.50/24 --gateway 192.168.1.1 \
#          --storage local --cores 2 --memory 1024 --rootfs 4
#
#  Update / Deinstall / Status / Debug:
#    ... " --update | ... " --uninstall | ... " --status | ... " --debug
# =============================================================================

# shellcheck disable=SC1111  # deutsche Anführungszeichen („…“) sind Absicht
set -Eeuo pipefail

# ── Defaults ────────────────────────────────────────────────────────────────
INSTALLER_VERSION="1.1.0"   # wird in --status/-Logs ausgegeben – hilft bei Fehlersuche
APP_NAME="BeaverHabits"
APP_SLUG="beaverhabits"
APP_USER="beaverhabits"
APP_DIR="/opt/beaverhabits"          # Git-Checkout + Daten (.user/) im Container
STATE_DIR="/var/lib/beaverhabits"    # HOME des Dienstusers (uv-Python, Cache)
ENV_DIR="/etc/beaverhabits"          # Konfigurationsordner (Secrets, 0700)
ENV_FILE="/etc/beaverhabits/beaverhabits.env"
MODERN_DIR="/opt/beaverhabits-modern" # ModernUI (Wrapper + gebaute React-Assets), außerhalb des Upstream-Checkouts
MODERN_REPO_URL="https://github.com/HatchetMan111/BeaverHabitServer/archive/refs/heads/main.tar.gz"
APP_PORT=8080                        # Upstream-Default (auch im healthcheck.py)
UPSTREAM_OWNER="daya0576"
UPSTREAM_REPO="beaverhabits"
UPSTREAM_REPO_URL="https://github.com/daya0576/beaverhabits.git"
UPSTREAM_PIN="v0.11.1"               # Fallback, wenn die GitHub-Release-Abfrage scheitert
UPSTREAM_REF="$UPSTREAM_PIN"         # wird zur Laufzeit auf das neueste Release gesetzt
REF_SET=false                        # true, wenn --version explizit gesetzt wurde
UV_PIN="0.14.0"                      # Fallback, falls die uv-Release-Abfrage scheitert
PYTHON_VERSION="3.14"                # Upstream .python-version: 3.14.0 (pyproject: >=3.12,<4)
CT_ID=""                             # leer = automatisch nächste freie ID ab ID_SCAN_START
ID_SCAN_START=200
CT_HOSTNAME="beaverhabits"
CT_STORAGE=""                        # leer = automatisch (Thin-Pool zuerst, mit Platzprüfung)
CT_ROOTFS=4                          # GB – Debian 13 + Python 3.14 + venv (~0,3 GB) + Daten; sparsam
CT_CORES=2                           # vCPUs
CT_MEMORY=1024                       # MB – FastAPI/NiceGUI + ein Uvicorn-Worker
CT_SWAP=512                          # MB Puffer für Build-/Sync-Spitzen
CT_BRIDGE="vmbr0"
CT_IP="dhcp"
CT_GATEWAY=""                        # nur bei statischer IP nötig, z. B. 192.168.1.1
CT_PASSWORD=""                       # leer = automatisch generieren
CT_SSHKEY=""                         # Pfad ODER URL zu einer Public-Key-Datei (optional)
SSH_KEY_FILE=""                      # aufgelöste Key-Datei für pct create
UNPRIV=1                             # 0 nur mit --privileged (nicht empfohlen)
TZ_NAME=""                           # leer = Zeitzone des Proxmox-Hosts übernehmen
UNINSTALL=false
UPDATE=false
STATUS_CHECK=false
FORCE_RECREATE=false
ASSUME_YES=false
NON_INTERACTIVE=false
INTERACTIVE=false
TMP_DIR=""
LOG_FILE="/tmp/${APP_SLUG}-installer-$(date +%Y%m%d-%H%M%S).log"
# Der fertige Einzeiler für Hinweise/Fehlerausgaben – exakt kopierbar (Optionen
# hinter dem schließenden Anführungszeichen; der Installer erkennt sie via $0-Fallback)
# shellcheck disable=SC2016  # Absicht: Literal, das zum Ausgeben gedacht ist
ONE_LINER='bash -c "$(wget --no-cache --no-cookies --header="Cache-Control: no-cache" -qLO - https://raw.githubusercontent.com/HatchetMan111/BeaverHabitServer/main/install/beaverhabits.sh)"'

# ── Farben & Logging ───────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; CYAN='\033[0;36m'; NC='\033[0m'; BOLD='\033[1m'

info()  { echo -e "${BLUE}ℹ${NC}  $1"; }
ok()    { echo -e "${GREEN}✔${NC}  $1"; }
warn()  { echo -e "${YELLOW}⚠${NC}  $1"; }
err()   { echo -e "${RED}✘${NC}  $1" >&2; }
die()   { err "$1"; exit 1; }
header(){ echo -e "\n${CYAN}${BOLD}━━━ $1 ━━━${NC}"; }

# ── Vollständiges Log mitschneiden (Debugging-Anforderung) ─────────────────
mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null || true
exec > >(tee "$LOG_FILE") 2>&1

# ── Cleanup & Fehlerkette ──────────────────────────────────────────────────
cleanup() {
    if [[ -n "${TMP_DIR:-}" && -d "$TMP_DIR" ]]; then
        rm -rf "$TMP_DIR"
    fi
}
trap cleanup EXIT

on_error() {
    local ec=$1 line=$2 cmd=$3
    err "Installationsfehler – Exit-Code ${ec} in Zeile ${line}"
    err "Fehlgeschlagener Befehl: ${cmd}"
    if [[ -f "$LOG_FILE" ]]; then
        info "Letzte Logzeilen (${LOG_FILE}):"
        tail -n 20 "$LOG_FILE" | sed 's/^/    /' || true
    fi
    if [[ -n "${CT_ID:-}" ]] && command -v pct >/dev/null 2>&1 && pct status "$CT_ID" &>/dev/null; then
        info "Container-Logs (Setup + BeaverHabits-Service):"
        pct exec "$CT_ID" -- sh -c '
            tail -n 40 /var/log/beaverhabits-setup.log 2>/dev/null
            echo "--- systemctl status beaverhabits ---"
            systemctl status beaverhabits --no-pager 2>/dev/null | tail -n 20 || true
            echo "--- journalctl -u beaverhabits (letzte 40 Zeilen) ---"
            journalctl -u beaverhabits --no-pager 2>/dev/null | tail -n 40 || true
        ' 2>/dev/null | sed 's/^/    /' || true
        info "Container $CT_ID wurde NICHT gelöscht – Inspektion: pct enter $CT_ID"
        info "Aufräumen: pct stop $CT_ID && pct destroy $CT_ID --purge"
    fi
    info "Vollständiges Log: $LOG_FILE"
    info "Neu ausführen mit vollem bash -x-Trace (exakter Befehl):"
    echo "    ${ONE_LINER} --debug"
    exit "$ec"
}
trap 'on_error $? $LINENO "$BASH_COMMAND"' ERR

# ── Debug-Modus (voller bash -x-Trace) ─────────────────────────────────────
# (Vor parse_args, damit --debug selbst noch mitgetraced wird.)
if [[ "${1:-}" == "--debug" || "$0" == "--debug" ]]; then
    set -x
fi

# ── Hilfsfunktionen ────────────────────────────────────────────────────────
find_free_id() {
    local id="$ID_SCAN_START" used
    while true; do
        used=false
        if pct list 2>/dev/null | awk '{print $1}' | grep -qx "$id"; then
            used=true
        fi
        if command -v qm >/dev/null 2>&1 \
            && qm list 2>/dev/null | awk 'NR>1 {print $1}' | grep -qx "$id"; then
            used=true
        fi
        if [[ "$used" == "false" ]]; then
            echo "$id"
            return 0
        fi
        id=$((id + 1))
    done
}

find_ct_id_by_hostname() {
    pct list 2>/dev/null | awk -v h="$CT_HOSTNAME" '$NF==h {print $1; exit}'
}

get_ct_ip() {
    local ct_id="$1"
    if [[ "$CT_IP" != "dhcp" ]]; then
        echo "${CT_IP%%/*}"
        return 0
    fi
    pct exec "$ct_id" -- hostname -I 2>/dev/null | awk '{print $1}' || true
    return 0
}

wait_for_ct_network() {
    local id="$1" tries=0 ip=""
    info "Warte auf Netzwerk im Container (DHCP) ..."
    while true; do
        ip=$(pct exec "$id" -- hostname -I 2>/dev/null | awk '{print $1}' || true)
        if [[ -n "$ip" ]]; then
            ok "Container-IP: $ip"
            return 0
        fi
        tries=$((tries + 1))
        if [[ $tries -ge 60 ]]; then
            err "Container hat nach 60 s keine IP bekommen."
            info "Prüfe: pct exec $id -- ip a   und DHCP am Bridge-Interface ($CT_BRIDGE)"
            return 1
        fi
        sleep 1
    done
}

verify_ct_dns() {
    # IP allein reicht nicht – GitHub/PyPI brauchen Namensauflösung.
    # DHCP-DNS war live flaky: 3 Erfolge in Folge verlangen; eine Störung →
    # Fallback + dauerhafter dhclient-Hook.
    local id="$1" ok_count=0 tries=0
    info "Prüfe DNS im Container (3x hintereinander) ..."
    while true; do
        if pct exec "$id" -- getent hosts github.com >/dev/null 2>&1; then
            ok_count=$((ok_count + 1))
            if [[ $ok_count -ge 3 ]]; then
                ok "DNS im Container funktioniert (3x bestätigt)"
                return 0
            fi
        else
            ok_count=0
        fi
        tries=$((tries + 1))
        if [[ $tries -ge 10 ]]; then
            break
        fi
        sleep 2
    done
    local host_ns ns_list
    host_ns=$(grep -h '^nameserver' /etc/resolv.conf 2>/dev/null | awk '{print $2}' | grep -v '^127\.' | head -1 || true)
    ns_list="1.1.1.1 8.8.8.8 9.9.9.9"
    if [[ -n "$host_ns" ]]; then
        ns_list="$host_ns $ns_list"
    fi
    warn "DNS im Container defekt – schreibe Fallback-Nameserver ($ns_list) nach /etc/resolv.conf"
    # shellcheck disable=SC2086  # ns_list ist eine bewusst whitespace-getrennte Liste
    pct exec "$id" -- sh -c "printf 'nameserver %s\n' $ns_list > /etc/resolv.conf"
    pct exec "$id" -- bash -c 'mkdir -p /etc/dhcp/dhclient-enter-hooks.d && printf "make_resolv_conf() { :; }\n" > /etc/dhcp/dhclient-enter-hooks.d/no-dns'
    if pct exec "$id" -- getent hosts github.com >/dev/null 2>&1; then
        ok "DNS-Fallback aktiv und gegen DHCP-Überschreiben geschützt – Auflösung funktioniert"
        return 0
    fi
    die "DNS im Container weiterhin ohne Funktion (auch mit Fallback).\n  Prüfe: pct exec $id -- cat /etc/resolv.conf && pct exec $id -- ping -c2 1.1.1.1\n  Firewall/Router: ausgehende DNS-Anfragen (Port 53) am Bridge-Netz erlauben."
}

ensure_ct_running() {
    local ct_id="$1"
    local state
    state=$(pct status "$ct_id" 2>/dev/null || echo "unknown")
    state="${state#status: }"
    if [[ "$state" == *"running"* ]]; then
        return 0
    fi
    warn "Container $ct_id läuft nicht (Status: ${state}) – starte ihn ..."
    if ! pct start "$ct_id" 2>&1 | tail -2; then
        die "Container $ct_id konnte nicht gestartet werden.\n  Manuell prüfen: pct start $ct_id && pct status $ct_id"
    fi
    info "Warte auf Netzwerk des Containers ..."
    local i ip=""
    for i in $(seq 1 60); do
        ip=$(pct exec "$ct_id" -- hostname -I 2>/dev/null | tr -d ' \n' || true)
        if [[ -n "$ip" ]]; then
            ok "Container läuft (IP: ${ip%% *})"
            return 0
        fi
        sleep 1
    done
    die "Container $ct_id hat nach 60 s keine IP (Bridge/Netz prüfen: pct exec $ct_id -- ip a)"
}

host_arch() {
    # Host-Architektur auf die Template-Suffixe mappen (auf einem x86-Host darf
    # NIE ein arm64-Template gewählt werden, auch wenn es neuer wäre).
    case "$(uname -m 2>/dev/null || echo "unbekannt")" in
        x86_64)        echo "amd64" ;;
        aarch64|arm64) echo "arm64" ;;
        *)             echo "" ;;
    esac
}

verify_ct_started() {
    # `pct create --start 1` kann Exit 0 liefern, obwohl der Start intern
    # scheitert ("Failed to spawn container" – u. a. bei Architektur-Mismatch).
    local id="$1" state out=""
    state=$(pct status "$id" 2>/dev/null | awk '{print $2}' || true)
    if [[ "$state" == "running" ]]; then
        ok "Container $id läuft (Status: running)"
        return 0
    fi
    warn "Container $id läuft NICHT (Status: ${state:-unbekannt}) – 'pct create --start 1' hat es nicht gestartet."
    info "Start-Versuch mit vollständiger Fehlerausgabe:"
    out=$(pct start "$id" 2>&1 || true)
    while IFS= read -r line; do
        echo "    $line"
    done <<< "$out"
    if pct status "$id" 2>/dev/null | grep -q 'status: running'; then
        warn "Container $id läuft nach manuellem pct start – fahre fort."
        return 0
    fi
    die "Container $id startet nicht (pct create --start lief trotzdem Exit 0).\n  pct start sagte: ${out:-<keine Ausgabe>}\n  Häufigste Ursache: Template-Architektur passt nicht zum Host ($(uname -m) → $(host_arch || echo unbekannt)).\n  Aufräumen: pct destroy $id --purge\n  Neu aufsetzen: ${ONE_LINER} --force\n  Manuell prüfen: pct start $id && pct status $id && journalctl -u pveproxy -n 50"
}

select_storage() {
    # Storage-Wahl: Thin-Pools (lvmthin/zfspool/btrfs) zuerst, aber nur wenn
    # sie laut pvesm genug Platz für die deklarierte Disk melden. Ein zu 97 %
    # gefüllter Thin-Pool würde beim Schreiben die VMs des Hosts mitreißen.
    if [[ -n "$CT_STORAGE" ]]; then
        if command -v pvesm >/dev/null 2>&1; then
            if ! pvesm status --content rootdir 2>/dev/null | awk 'NR>1 {print $1}' | grep -qx "$CT_STORAGE"; then
                die "Storage '$CT_STORAGE' existiert nicht oder unterstützt kein rootdir.\n  Verfügbar: pvesm status --content rootdir"
            fi
        fi
        return 0
    fi

    local name type status avail
    local -a names=() types=() avails=()
    if command -v pvesm >/dev/null 2>&1; then
        while read -r name type status _ _ avail _; do
            [[ "$status" == "active" ]] || continue
            [[ "$avail" =~ ^[0-9]+$ ]] || avail=0
            names+=("$name"); types+=("$type"); avails+=("$avail")
        done < <(pvesm status --content rootdir 2>/dev/null | awk 'NR>1 {print $1, $2, $3, $4, $5, $6, $7}')
    fi
    if ((${#names[@]} == 0)); then
        CT_STORAGE="local-lvm"
        warn "Storage nicht ermittelbar (pvesm) – Fallback 'local-lvm'."
        return 0
    fi

    local need_kib=$(( CT_ROOTFS * 1024 * 1024 ))
    # Thin-Pools brauchen Puffer: ein zu 97 % gefüllter Pool reißt beim Schreiben
    # sonst Host-VMs mit. Deshalb Disk-Größe + 2 GiB Reserve verlangen.
    local thin_need_kib=$(( need_kib + 2 * 1024 * 1024 ))
    local i n t a gb
    local thin_fit="" thin_fit_info="" other_fit="" other_fit_info=""
    local thin_any="" thin_any_info=""
    for i in "${!names[@]}"; do
        n="${names[$i]}"; t="${types[$i]}"; a="${avails[$i]}"
        gb=$(( a / 1024 / 1024 ))
        case "$t" in
            lvmthin|zfspool|btrfs)
                if [[ -z "$thin_any" ]]; then
                    thin_any="$n"; thin_any_info="${n} (${gb} GB frei)"
                fi
                if (( a >= thin_need_kib )) && [[ -z "$thin_fit" ]]; then
                    thin_fit="$n"; thin_fit_info="${n} (${gb} GB frei)"
                fi
                ;;
            dir|lvm)
                if (( a >= need_kib )) && [[ -z "$other_fit" ]]; then
                    other_fit="$n"; other_fit_info="${n} (${gb} GB frei)"
                fi
                ;;
        esac
    done

    if [[ -n "$thin_fit" ]]; then
        CT_STORAGE="$thin_fit"
        info "Storage automatisch gewählt: ${thin_fit_info} – Thin-Pool"
    elif [[ -n "$other_fit" ]]; then
        CT_STORAGE="$other_fit"
        if [[ -n "$thin_any" ]]; then
            warn "Kein Thin-Pool mit ${CT_ROOTFS} GB + 2 GB Puffer frei (${thin_any_info}) – nutze stattdessen '${other_fit_info}'. Mit --storage NAME überschreibbar."
        else
            warn "Kein Thin-Pool verfügbar – nutze '${other_fit_info}'. Prüfe den freien Platz!"
        fi
    elif [[ -n "$thin_any" ]]; then
        CT_STORAGE="$thin_any"
        warn "Kein Storage meldet ${CT_ROOTFS} GB frei – nutze Thin-Pool '${thin_any_info}' trotzdem. Bitte freien Platz prüfen (pvesm status)!"
    else
        CT_STORAGE="${names[0]}"
        warn "Kein passender Storage erkannt – Fallback '${CT_STORAGE}'. Bitte freien Platz prüfen!"
    fi
}

fetch_latest_release() {
    # Neuestes Upstream-Release-Tag von GitHub; leer bei Fehler (Rate-Limit/Netz).
    local tag=""
    tag=$(curl -fsSL --max-time 15 -H 'Accept: application/vnd.github+json' \
        "https://api.github.com/repos/${UPSTREAM_OWNER}/${UPSTREAM_REPO}/releases/latest" 2>/dev/null \
        | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1 || true)
    if [[ -n "$tag" && "$tag" =~ ^[A-Za-z0-9._v-]+$ ]]; then
        printf '%s' "$tag"
        return 0
    fi
    return 1
}

resolve_upstream_ref() {
    if $REF_SET; then
        info "Upstream-Version (--version): ${UPSTREAM_REF}"
        return 0
    fi
    local latest=""
    if latest=$(fetch_latest_release); then
        UPSTREAM_REF="$latest"
        ok "Upstream-Release: ${UPSTREAM_REF} (GitHub latest)"
    else
        UPSTREAM_REF="$UPSTREAM_PIN"
        warn "GitHub-Release-Abfrage fehlgeschlagen – nutze gepinnte Version ${UPSTREAM_REF}"
    fi
}

# ── Argumente parsen ───────────────────────────────────────────────────────
parse_args() {
    # Grube (bash -c): `bash -c "$(wget -qLO - URL)" --id 5` belegt das ERSTE
    # Argument nach dem Script-String mit $0, nicht $1 – die Option würde
    # still geschluckt. Fallback: startet $0 mit "-", ist es eine Option.
    local args=("$@")
    if [[ "$0" == -* ]]; then
        args=("$0" "$@")
    fi
    local i=0 arg
    while [[ $i -lt ${#args[@]} ]]; do
        arg="${args[$i]}"
        case "$arg" in
            --id)             CT_ID="${args[$((i+1))]:-}"; i=$((i+2)) ;;
            --hostname)       CT_HOSTNAME="${args[$((i+1))]:-}"; i=$((i+2)) ;;
            --storage)        CT_STORAGE="${args[$((i+1))]:-}"; i=$((i+2)) ;;
            --rootfs)         CT_ROOTFS="${args[$((i+1))]:-}"; i=$((i+2)) ;;
            --cores)          CT_CORES="${args[$((i+1))]:-}"; i=$((i+2)) ;;
            --memory)         CT_MEMORY="${args[$((i+1))]:-}"; i=$((i+2)) ;;
            --swap)           CT_SWAP="${args[$((i+1))]:-}"; i=$((i+2)) ;;
            --bridge)         CT_BRIDGE="${args[$((i+1))]:-}"; i=$((i+2)) ;;
            --ip)             CT_IP="${args[$((i+1))]:-}"; i=$((i+2)) ;;
            --gateway)        CT_GATEWAY="${args[$((i+1))]:-}"; i=$((i+2)) ;;
            --password)       CT_PASSWORD="${args[$((i+1))]:-}"; i=$((i+2)) ;;
            --sshkey)         CT_SSHKEY="${args[$((i+1))]:-}"; i=$((i+2)) ;;
            --tz)             TZ_NAME="${args[$((i+1))]:-}"; i=$((i+2)) ;;
            --port)           APP_PORT="${args[$((i+1))]:-}"; i=$((i+2)) ;;
            --version)        UPSTREAM_REF="${args[$((i+1))]:-}"; REF_SET=true; i=$((i+2)) ;;
            --privileged)     UNPRIV=0; i=$((i+1)) ;;
            --force)          FORCE_RECREATE=true; i=$((i+1)) ;;
            --yes|-y)         ASSUME_YES=true; i=$((i+1)) ;;
            --non-interactive) NON_INTERACTIVE=true; ASSUME_YES=true; i=$((i+1)) ;;
            --update)         UPDATE=true; i=$((i+1)) ;;
            --uninstall)      UNINSTALL=true; i=$((i+1)) ;;
            --status)         STATUS_CHECK=true; i=$((i+1)) ;;
            --debug)          set -x; i=$((i+1)) ;;
            --help|-h)        print_help; exit 0 ;;
            *) die "Unbekannte Option: ${arg}  (--help zeigt alle Optionen)" ;;
        esac
    done

    # Validierung der Zahlen/Ports/Ref (landen direkt in pct/URLs)
    if ! [[ "$CT_ROOTFS" =~ ^[0-9]+$ ]] || [[ "$CT_ROOTFS" -lt 4 ]]; then
        die "Ungültige Disk-Größe: '$CT_ROOTFS' GB (>= 4 erwartet; empfohlen 4–8)"
    fi
    if ! [[ "$CT_CORES" =~ ^[0-9]+$ ]] || [[ "$CT_CORES" -lt 1 ]]; then
        die "Ungültige CPU-Anzahl: '$CT_CORES' (>= 1 erwartet)"
    fi
    if ! [[ "$CT_MEMORY" =~ ^[0-9]+$ ]] || [[ "$CT_MEMORY" -lt 512 ]]; then
        die "Ungültige RAM-Größe: '$CT_MEMORY' MB (>= 512 erwartet)"
    fi
    if ! [[ "$CT_SWAP" =~ ^[0-9]+$ ]]; then
        die "Ungültige Swap-Größe: '$CT_SWAP' MB"
    fi
    if ! [[ "$APP_PORT" =~ ^[0-9]+$ ]] || (( APP_PORT < 1024 || APP_PORT > 65535 )); then
        die "Ungültiger Port: '$APP_PORT' (1024–65535 erwartet – der Dienst läuft als Nicht-root)"
    fi
    if [[ -n "$CT_ID" ]] && ! [[ "$CT_ID" =~ ^[0-9]+$ ]]; then
        die "Ungültige Container-ID: '$CT_ID' (numerisch erwartet)"
    fi
    if [[ -n "$CT_ID" ]] && { [[ "$CT_ID" -lt 100 ]] || [[ "$CT_ID" -gt 999999999 ]]; }; then
        die "Ungültige Container-ID: '$CT_ID' (100–999999999 erwartet)"
    fi
    if [[ -z "$CT_HOSTNAME" ]] || ! [[ "$CT_HOSTNAME" =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$ ]]; then
        die "Ungültiger Hostname: '$CT_HOSTNAME' (RFC-1123: Buchstaben/Zahlen/Bindestrich, lowercase empfohlen)"
    fi
    if ! [[ "$UPSTREAM_REF" =~ ^[A-Za-z0-9._/-]+$ ]]; then
        die "Ungültige Upstream-Referenz: '$UPSTREAM_REF' (Release-Tag, Branch oder Commit erwartet)"
    fi
    if [[ -n "$TZ_NAME" ]] && ! [[ "$TZ_NAME" =~ ^[A-Za-z0-9_+.-]+(/[A-Za-z0-9_+.-]+)*$ ]]; then
        die "Ungültige Zeitzone: '$TZ_NAME' (z. B. Europe/Berlin)"
    fi
    if [[ "$CT_IP" != "dhcp" && ! "$CT_IP" =~ ^[0-9a-fA-F:.]+/[0-9]+$ ]]; then
        die "Ungültige --ip-Angabe: '$CT_IP' (CIDR wie 192.168.1.50/24 oder 'dhcp' erwartet)"
    fi
    if [[ "$CT_IP" != "dhcp" && -z "$CT_GATEWAY" ]]; then
        die "Statische IP '$CT_IP' verlangt --gateway (z. B. --gateway 192.168.1.1)"
    fi
    if [[ -n "$CT_GATEWAY" && ! "$CT_GATEWAY" =~ ^[0-9a-fA-F:.]+$ ]]; then
        die "Ungültiges Gateway: '$CT_GATEWAY' (IP-Adresse erwartet)"
    fi
}

print_help() {
    cat <<'EOF'
🦫 BeaverHabits – Proxmox-Installer (Gewohnheits-Tracker, daya0576/beaverhabits)

Installation:   bash -c "$(wget --no-cache --no-cookies --header="Cache-Control: no-cache" -qLO - https://raw.githubusercontent.com/HatchetMan111/BeaverHabitServer/main/install/beaverhabits.sh)"

Optionen (hinter dem schließenden Anführungszeichen anhängen, z. B. ... " --id 211):
  --id ID            Container-ID (Default: nächste freie ab 200)
  --hostname NAME    Container-Hostname (Default: beaverhabits)
  --storage NAME     Storage für rootfs (Default: automatisch – Thin-Pool zuerst, mit Platzprüfung)
  --rootfs GB        Disk-Größe (Default: 4 – Debian 13 + Python 3.14 + venv + Daten)
  --cores N          vCPUs (Default: 2)
  --memory MB        RAM (Default: 1024)
  --swap MB          Swap (Default: 512)
  --bridge BR        Netzwerk-Bridge (Default: vmbr0)
  --ip CIDR          Statt DHCP, z. B. 192.168.1.50/24 (+ --gateway 192.168.1.1)
  --gateway GW       Gateway für statische IP
  --password PW      Root-Passwort des CT (Default: automatisch generiert)
  --sshkey PFAD      Public-Key-Datei oder URL – ssh-key-Login als root im CT
  --tz ZONE          Zeitzone (Default: Host-Zeitzone, sonst Europe/Berlin)
  --port PORT        Web-Port in der LXC (Default: 8080; 1024–65535)
  --version REF      Upstream-Release-Tag/Branch/Commit (Default: neuestes GitHub-Release,
                     Fallback gepinnt v0.11.1)
  --privileged       Privileged Container (NICHT empfohlen – mehr Host-Angriffsfläche)
  --force            Vorhandenen Container mit gleichem Hostname löschen und neu anlegen
  --yes / -y         Rückfragen/Prompts überspringen (Default-Werte verwenden)
  --non-interactive  Wie --yes (Automation ohne TTY)
  --update           BeaverHabits im bestehenden Container aktualisieren (neuestes Release,
                     Daten + Secrets bleiben erhalten; --version REF pinnt)
  --uninstall        Container stoppen und löschen (ALLE Daten gehen verloren!)
  --status           Status, Service, Version, Pfade und Web-UI anzeigen
  --debug            Vollständiges bash -x-Trace

  Modus:  Install (Default) / --update / --uninstall / --status / --debug

Nach der Installation: http://<CT-IP>:8080/modern/ (ModernUI) → Konto erstellen
                       klassisch: http://<CT-IP>:8080/register
EOF
}

# ── Interaktion (nur TTY, nicht bei --yes/--non-interactive) ───────────────
ask_value() { # prompt default varname
    local prompt=$1 default=$2 __var=$3 answer=""
    if [[ -n "$default" ]]; then
        read -erp "${prompt} [${default}]: " answer || answer=""
    else
        read -erp "${prompt}: " answer || answer=""
    fi
    printf -v "$__var" '%s' "${answer:-$default}"
}

ask_yes_no() { # prompt default y|n
    local prompt=$1 default=${2:-n} answer=""
    read -r -p "${prompt} [j/N]: " answer || answer=""
    answer=${answer:-$default}
    [[ "$answer" =~ ^[jJyY]$ ]]
}

detect_interactive() {
    INTERACTIVE=false
    if ! $ASSUME_YES && ! $NON_INTERACTIVE && [[ -t 0 ]]; then
        INTERACTIVE=true
    fi
}

prompt_ct_settings() {
    $INTERACTIVE || return 0
    header "🛠️  Container-Einstellungen"

    local auto_id
    auto_id=$(find_free_id)
    while true; do
        ask_value "Container-ID" "${CT_ID:-$auto_id}" CT_ID
        if [[ "$CT_ID" =~ ^[0-9]+$ ]] && ((CT_ID >= 100 && CT_ID <= 999999999)); then
            break
        fi
        warn "Container-ID muss eine Zahl zwischen 100 und 999999999 sein."
    done
    while true; do
        ask_value "CPU-Kerne" "$CT_CORES" CT_CORES
        if [[ "$CT_CORES" =~ ^[0-9]+$ ]] && ((CT_CORES >= 1)); then break; fi
        warn "CPU-Kerne: Zahl >= 1 erwartet."
    done
    while true; do
        ask_value "RAM in MB" "$CT_MEMORY" CT_MEMORY
        if [[ "$CT_MEMORY" =~ ^[0-9]+$ ]] && ((CT_MEMORY >= 512)); then break; fi
        warn "RAM: Zahl >= 512 MB erwartet."
    done
    while true; do
        ask_value "Disk in GB" "$CT_ROOTFS" CT_ROOTFS
        if [[ "$CT_ROOTFS" =~ ^[0-9]+$ ]] && ((CT_ROOTFS >= 4)); then break; fi
        warn "Disk: Zahl >= 4 GB erwartet."
    done
    if ask_yes_no "Unprivileged Container (empfohlen)?" j; then
        UNPRIV=1
    else
        UNPRIV=0
        warn "Privileged Container: mehr Rechte im Host-Kernel – nur wenn die App es zwingend braucht."
    fi
    local ip_in=""
    [[ "$CT_IP" != "dhcp" ]] && ip_in="$CT_IP"
    while true; do
        ask_value "Statische IP (CIDR, leer = DHCP)" "$ip_in" CT_IP
        if [[ -z "$CT_IP" ]]; then
            CT_IP="dhcp"
            break
        fi
        if [[ "$CT_IP" =~ ^[0-9a-fA-F:.]+/[0-9]+$ ]]; then
            break
        fi
        warn "Ungültige IP-Angabe – CIDR wie 192.168.1.50/24 oder leer für DHCP."
        ip_in="$CT_IP"
    done
    if [[ "$CT_IP" != "dhcp" ]]; then
        while [[ -z "$CT_GATEWAY" ]]; do
            ask_value "Gateway (z. B. 192.168.1.1)" "${CT_GATEWAY:-}" CT_GATEWAY
            [[ -n "$CT_GATEWAY" ]] || warn "Gateway ist für eine statische IP erforderlich."
        done
    fi
    if [[ -z "$CT_PASSWORD" ]]; then
        local pw=""
        read -rsp "Root-Passwort für den Container (leer = automatisch generieren): " pw || pw=""
        echo
        CT_PASSWORD="$pw"
    fi
}

# ── In-Container-Setup-Script (idempotent) ─────────────────────────────────
# ACHTUNG: QUOTETER Heredoc ('INNEREOF') – nichts wird vom HOST-Script expandiert.
write_inner_script() {
    cat > "$TMP_DIR/setup-inner.sh" <<'INNEREOF'
#!/usr/bin/env bash
# =============================================================================
# BeaverHabits In-Container-Setup (idempotent – safe für Update & Re-Run)
# Variablen via env: APP_DIR, APP_USER, STATE_DIR, APP_PORT, ENV_DIR, ENV_FILE,
#                    UPSTREAM_REPO, UPSTREAM_REF, TZ_IN, HOST_DNS, UV_PIN
# =============================================================================
set -Eeuo pipefail
trap 'echo "✘ Setup-Fehler: exit $? in Zeile $LINENO: $BASH_COMMAND" >&2' ERR
export DEBIAN_FRONTEND=noninteractive
export LC_ALL=C   # verhindert perl/locale-Warnungen im frischen Debian-CT
export PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

err(){ echo "✘ $1" >&2; }
ok(){ echo "✔ $1"; }
warn(){ echo "⚠ $1"; }
die(){ err "$1"; exit 1; }

: "${APP_DIR:?APP_DIR fehlt (env)}"
: "${APP_USER:?APP_USER fehlt (env)}"
: "${STATE_DIR:?STATE_DIR fehlt (env)}"
: "${APP_PORT:?APP_PORT fehlt (env)}"
: "${ENV_DIR:?ENV_DIR fehlt (env)}"
: "${ENV_FILE:?ENV_FILE fehlt (env)}"
: "${MODERN_DIR:?MODERN_DIR fehlt (env)}"
: "${MODERN_REPO_URL:?MODERN_REPO_URL fehlt (env)}"
: "${UPSTREAM_REPO:?UPSTREAM_REPO fehlt (env)}"
: "${UPSTREAM_REF:?UPSTREAM_REF fehlt (env)}"
TZ_IN="${TZ_IN:-Europe/Berlin}"
UV_PIN="${UV_PIN:-0.14.0}"
PYTHON_VERSION="${PYTHON_VERSION:-3.14}"
SERVICE_NAME="beaverhabits"

# shellcheck disable=SC1091  # /etc/os-release kommt aus dem Template
. /etc/os-release
CODENAME="${VERSION_CODENAME:-bookworm}"
echo ">>> System: Debian ${VERSION_ID:-?} (${CODENAME})"

echo ">>> DNS festschreiben (DHCP-DNS des Netzes ist unzuverlässig) ..."
mkdir -p /etc/dhcp/dhclient-enter-hooks.d
printf '# BeaverHabits: resolv.conf nicht von DHCP überschreiben lassen\nmake_resolv_conf() { :; }\n' > /etc/dhcp/dhclient-enter-hooks.d/no-dns
printf 'domain home.arpa\nsearch home.arpa\nnameserver %s\nnameserver 1.1.1.1\nnameserver 8.8.8.8\nnameserver 9.9.9.9\n' "${HOST_DNS:-1.1.1.1}" > /etc/resolv.conf

echo ">>> Paketlisten aktualisieren und Basis-Abhängigkeiten installieren ..."
apt-get update -qq
BASE_PKGS=(ca-certificates curl git openssl)
apt-get install -y -qq --no-install-recommends "${BASE_PKGS[@]}" >/dev/null

echo ">>> Zeitzone setzen (${TZ_IN}) ..."
if [[ "$TZ_IN" =~ ^[A-Za-z0-9_+.-]+(/[A-Za-z0-9_+.-]+)*$ ]] && [[ -f "/usr/share/zoneinfo/$TZ_IN" ]]; then
    ln -sf "/usr/share/zoneinfo/$TZ_IN" /etc/localtime
    echo "$TZ_IN" > /etc/timezone
else
    warn "Zeitzone '${TZ_IN}' nicht gefunden – Systemzeitzone bleibt unverändert."
    TZ_IN="UTC"
fi

echo ">>> Dienstuser und Verzeichnisse vorbereiten ..."
if ! id "$APP_USER" &>/dev/null; then
    useradd --system --user-group --home-dir "$STATE_DIR" --no-create-home --shell /usr/sbin/nologin "$APP_USER"
    ok "Systemuser '${APP_USER}' angelegt"
fi
mkdir -p "$APP_DIR" "$STATE_DIR"

# Laufender Dienst muss vor Code-/Dependency-Update stoppen (auf frischem CT aktiv: nein).
if systemctl is-active --quiet "$SERVICE_NAME" 2>/dev/null; then
    echo ">>> Stoppe laufenden Dienst ${SERVICE_NAME} für das Update ..."
    systemctl stop "$SERVICE_NAME"
fi

echo ">>> Upstream-Quelle holen (${UPSTREAM_REPO} @ ${UPSTREAM_REF}) ..."
# /opt/beaverhabits gehört dem Dienstuser; root-git verweigert sonst mit
# "detected dubious ownership" (exit 128) – safe.directory nur für diese Aufrufe.
git_app() { git -c safe.directory="$APP_DIR" -C "$APP_DIR" "$@"; }
if [[ ! -d "$APP_DIR/.git" ]]; then
    if [[ -n "$(ls -A "$APP_DIR" 2>/dev/null)" ]]; then
        die "$APP_DIR ist nicht leer und kein Git-Checkout – bitte prüfen (Sicherung/Altlast?)."
    fi
    git clone --no-checkout "$UPSTREAM_REPO" "$APP_DIR" \
        || die "git clone fehlgeschlagen (GitHub nicht erreichbar?)."
else
    git_app remote set-url origin "$UPSTREAM_REPO"
    git_app fetch --tags --force origin \
        '+refs/heads/*:refs/remotes/origin/*' '+refs/tags/*:refs/tags/*' \
        || die "git fetch fehlgeschlagen (GitHub nicht erreichbar?)."
fi
if ! git_app checkout -f "$UPSTREAM_REF" 2>/dev/null; then
    git_app fetch --force origin "$UPSTREAM_REF" \
        || die "Upstream-Referenz '$UPSTREAM_REF' konnte nicht geholt werden.\n  Debug: git -C $APP_DIR fetch origin $UPSTREAM_REF"
    git_app checkout -f FETCH_HEAD || die "Checkout von FETCH_HEAD fehlgeschlagen."
fi
git_app reset --hard HEAD >/dev/null 2>&1 || true
# -fd (ohne -x) lässt ignorierte Dateien stehen: .user/, .venv*, *.db, .nicegui
git_app clean -fd >/dev/null 2>&1 || true
REF_SHORT=$(git_app rev-parse --short=7 HEAD)
REF_TAG=$(git_app describe --tags --always 2>/dev/null || echo "$REF_SHORT")
echo "    Upstream-Commit: ${REF_SHORT} (${REF_TAG})"
for f in pyproject.toml uv.lock beaverhabits/main.py beaverhabits/configs.py; do
    [[ -e "$APP_DIR/$f" ]] || die "Upstream-Quelle unvollständig – '$f' fehlt in ${APP_DIR} (Referenz ${UPSTREAM_REF})."
done
chown -R "$APP_USER:$APP_USER" "$APP_DIR" "$STATE_DIR"
ok "Upstream-Quelle bereit (${REF_TAG}, Commit ${REF_SHORT})"

echo ">>> uv installieren/prüfen ..."
if [[ -x /usr/local/bin/uv ]] && /usr/local/bin/uv --version >/dev/null 2>&1; then
    ok "uv bereits vorhanden: $(/usr/local/bin/uv --version)"
else
    case "$(uname -m)" in
        x86_64)        uv_arch="x86_64-unknown-linux-gnu" ;;
        aarch64|arm64) uv_arch="aarch64-unknown-linux-gnu" ;;
        *) die "Architektur $(uname -m) wird von uv nicht unterstützt (x86_64/arm64 erwartet)." ;;
    esac
    UV_VER=$(curl -fsSL --max-time 15 -H 'Accept: application/vnd.github+json' \
        "https://api.github.com/repos/astral-sh/uv/releases/latest" 2>/dev/null \
        | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1 || true)
    if [[ -z "$UV_VER" || ! "$UV_VER" =~ ^[0-9][A-Za-z0-9._-]*$ ]]; then
        UV_VER="$UV_PIN"
        warn "uv-Release-Abfrage fehlgeschlagen – nutze gepinnte Version ${UV_VER}"
    fi
    uv_file="uv-${uv_arch}.tar.gz"
    uv_tmp="/tmp/${uv_file}"
    uv_url="https://github.com/astral-sh/uv/releases/download/${UV_VER}/${uv_file}"
    echo "    lade uv ${UV_VER} (${uv_file}) ..."
    curl -fsSL --retry 3 --max-time 120 "$uv_url" -o "$uv_tmp" \
        || curl -fsSL --retry 3 --max-time 120 "https://releases.astral.sh/github/uv/releases/download/${UV_VER}/${uv_file}" -o "$uv_tmp" \
        || die "uv-Tarball nicht ladbar (GitHub/astral nicht erreichbar?)."
    curl -fsSL --retry 3 --max-time 30 "${uv_url}.sha256" -o "${uv_tmp}.sha256" \
        || curl -fsSL --retry 3 --max-time 30 "https://releases.astral.sh/github/uv/releases/download/${UV_VER}/${uv_file}.sha256" -o "${uv_tmp}.sha256" \
        || die "uv-Prüfsumme nicht ladbar."
    ( cd /tmp && sha256sum -c "${uv_file}.sha256" >/dev/null ) \
        || die "SHA-256-Prüfung des uv-Tarballs fehlgeschlagen!"
    rm -rf /tmp/uv-extract && mkdir -p /tmp/uv-extract
    tar -xzf "$uv_tmp" -C /tmp/uv-extract || die "uv-Tarball konnte nicht entpackt werden."
    uv_bin_found=$(find /tmp/uv-extract -maxdepth 2 -type f -name uv -perm -u+x | head -1 || true)
    [[ -n "$uv_bin_found" ]] || die "uv-Binary im Tarball nicht gefunden."
    install -m 755 "$uv_bin_found" /usr/local/bin/uv
    rm -rf /tmp/uv-extract "$uv_tmp" "${uv_tmp}.sha256"
    /usr/local/bin/uv --version >/dev/null 2>&1 || die "uv-Installation fehlgeschlagen."
    ok "uv installiert: $(/usr/local/bin/uv --version)"
fi

as_app() {
    runuser -u "$APP_USER" -- env HOME="$STATE_DIR" \
        UV_CACHE_DIR="$STATE_DIR/.cache/uv" UV_PYTHON_INSTALL_DIR="$STATE_DIR/.python" \
        UV_HTTP_TIMEOUT=600 UV_PYTHON_DOWNLOADS=automatic \
        PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin" "$@"
}
as_app_bash() {
    runuser -u "$APP_USER" -- env HOME="$STATE_DIR" \
        UV_CACHE_DIR="$STATE_DIR/.cache/uv" UV_PYTHON_INSTALL_DIR="$STATE_DIR/.python" \
        UV_HTTP_TIMEOUT=600 UV_PYTHON_DOWNLOADS=automatic \
        PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
        bash -c "cd '$APP_DIR' && $1"
}

echo ">>> Python ${PYTHON_VERSION} + Abhängigkeiten installieren (uv sync --frozen --no-dev) ..."
uv_ok=0
for attempt in 1 2 3; do
    if as_app_bash "uv sync --frozen --no-install-project --no-dev --python ${PYTHON_VERSION}"; then
        uv_ok=1
        break
    fi
    warn "uv sync Versuch ${attempt}/3 fehlgeschlagen – Retry in 5 s ..."
    sleep 5
done
if [[ "$uv_ok" -ne 1 ]]; then
    die "uv sync nach 3 Versuchen fehlgeschlagen.\n  Debug: runuser -u ${APP_USER} -- bash -c 'cd ${APP_DIR} && uv sync --frozen --no-install-project --no-dev --python ${PYTHON_VERSION}'\n  (Exit 137 = OOM: CT-RAM erhöhen, z. B. --memory 2048; sonst DNS/Firewall zu github.com/pypi.org prüfen)"
fi
[[ -x "$APP_DIR/.venv/bin/python" ]] || die "Python-venv fehlt (${APP_DIR}/.venv/bin/python)."
[[ -x "$APP_DIR/.venv/bin/gunicorn" ]] || die "gunicorn fehlt in der venv – uv.lock/Abhängigkeiten prüfen."
as_app_bash ".venv/bin/python -c 'import beaverhabits.main, gunicorn, uvicorn_worker'" \
    || die "Import-Test fehlgeschlagen (beaverhabits.main/gunicorn/uvicorn_worker).\n  Debug: runuser -u ${APP_USER} -- bash -c 'cd ${APP_DIR} && .venv/bin/python -c \"import beaverhabits.main\"'"
ok "Python-Abhängigkeiten installiert und importierbar"
# uv-Cache (~150 MB) leeren – spart Platz auf der kompakten Disk; Python bleibt in $STATE_DIR/.python
rm -rf "$STATE_DIR/.cache/uv" 2>/dev/null || true

echo ">>> ModernUI holen/deployen (${MODERN_REPO_URL}) ..."
MODERN_READY=0
modern_tmp="/tmp/beaver-modern.$$"
rm -rf "$modern_tmp" && mkdir -p "$modern_tmp/extract"
if curl -fsSL --retry 3 --max-time 90 "$MODERN_REPO_URL" -o "$modern_tmp/repo.tar.gz"; then
    if tar -xzf "$modern_tmp/repo.tar.gz" -C "$modern_tmp/extract" --wildcards --strip-components=1 '*/modern/*' 2>/dev/null; then
        if [[ -f "$modern_tmp/extract/modern/modern_app.py" && -f "$modern_tmp/extract/modern/static/index.html" && -d "$modern_tmp/extract/modern/static/assets" ]]; then
            rm -rf "${MODERN_DIR}.new"
            cp -a "$modern_tmp/extract/modern" "${MODERN_DIR}.new"
            chown -R root:root "${MODERN_DIR}.new"
            chmod -R u=rwX,go=rX "${MODERN_DIR}.new"
            rm -rf "$MODERN_DIR"
            mv "${MODERN_DIR}.new" "$MODERN_DIR"
            MODERN_READY=1
            ok "ModernUI installiert (${MODERN_DIR})"
        else
            warn "ModernUI-Tarball unvollständig (modern_app.py, static/index.html oder assets fehlen)."
        fi
    else
        warn "ModernUI konnte nicht aus dem Repo-Tarball extrahiert werden."
    fi
else
    warn "ModernUI-Repo-Tarball nicht ladbar (GitHub nicht erreichbar?)."
fi
rm -rf "$modern_tmp"
if [[ "$MODERN_READY" != "1" && -f "$MODERN_DIR/modern_app.py" && -f "$MODERN_DIR/static/index.html" ]]; then
    MODERN_READY=1
    warn "ModernUI-Update fehlgeschlagen – vorhandene ModernUI-Version bleibt aktiv."
fi
if [[ "$MODERN_READY" == "1" ]]; then
    ok "ModernUI aktiv unter /modern/ (Wrapper modern_app:app)"
else
    warn "Keine ModernUI verfügbar – klassische Oberfläche unter / bleibt aktiv."
fi

echo ">>> Konfiguration + Secrets vorbereiten (${ENV_FILE}) ..."
mkdir -p "$ENV_DIR"
chmod 700 "$ENV_DIR"
if [[ ! -f "$ENV_FILE" ]]; then
    gen_secret() { openssl rand -hex 32; }
    umask 077
    cat > "$ENV_FILE" <<ENVEOF
# BeaverHabits – vom Installer erzeugte Konfiguration.
# Secrets bleiben bei --update erhalten. Erweiterbar (siehe Upstream-Wiki "Environment variables").
ENV=production
HABITS_STORAGE=USER_DISK
NICEGUI_STORAGE_PATH=${APP_DIR}/.user/.nicegui
NICEGUI_STORAGE_SECRET=$(gen_secret)
JWT_SECRET=$(gen_secret)
RESET_PASSWORD_TOKEN_SECRET=$(gen_secret)
ENVEOF
    umask 022
    ok "Konfiguration erstellt – Secrets (JWT/Session/Reset) zufällig generiert"
else
    ok "Konfiguration vorhanden – bleibt erhalten (Secrets werden nicht überschrieben)"
fi
chown root:root "$ENV_FILE"
chmod 600 "$ENV_FILE"

mkdir -p "$APP_DIR/.user" "$APP_DIR/.user/.nicegui" "$STATE_DIR"
chown -R "$APP_USER:$APP_USER" "$APP_DIR" "$STATE_DIR"

echo ">>> systemd-Unit '${SERVICE_NAME}' schreiben (Restart=always, Nicht-root) ..."
if [[ "$MODERN_READY" == "1" ]]; then
    APP_MODULE="modern_app:app"
    MODERN_UNIT_ENV="Environment=PYTHONPATH=${MODERN_DIR}"
else
    APP_MODULE="beaverhabits.main:app"
    MODERN_UNIT_ENV=""
fi
cat > /etc/systemd/system/${SERVICE_NAME}.service <<UNITEOF
[Unit]
Description=BeaverHabits – Self-hosted Habit Tracker
Documentation=https://github.com/daya0576/beaverhabits
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
User=${APP_USER}
Group=${APP_USER}
WorkingDirectory=${APP_DIR}
Environment=HOME=${STATE_DIR}
Environment=TZ=${TZ_IN}
EnvironmentFile=${ENV_FILE}
${MODERN_UNIT_ENV}
ExecStart=${APP_DIR}/.venv/bin/gunicorn ${APP_MODULE} --bind 0.0.0.0:${APP_PORT} -w 1 -k uvicorn_worker.UvicornWorker --no-control-socket --max-requests 100000 --max-requests-jitter 5000 --graceful-timeout 15 --log-level info
Restart=always
RestartSec=5
TimeoutStopSec=30
KillMode=control-group
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=full

[Install]
WantedBy=multi-user.target
UNITEOF
systemctl daemon-reload
systemctl enable "$SERVICE_NAME" >/dev/null 2>&1 || true
systemctl restart "$SERVICE_NAME"

echo ">>> Warte auf BeaverHabits (http://127.0.0.1:${APP_PORT}/health, max. 180 s) ..."
http_ok=0
http_code="000"
for _ in $(seq 1 90); do
    if systemctl is-active --quiet "$SERVICE_NAME"; then
        http_code=$(curl -s -o /dev/null --max-time 3 -w '%{http_code}' "http://127.0.0.1:${APP_PORT}/health" || true)
        if [[ "$http_code" == "200" ]]; then
            http_ok=1
            break
        fi
    fi
    sleep 2
done
if [[ "$http_ok" -ne 1 ]]; then
    echo "--- journalctl -u ${SERVICE_NAME} (letzte 80 Zeilen) ---"
    journalctl -u "$SERVICE_NAME" --no-pager -n 80 2>/dev/null | sed 's/^/    /' || true
    echo "--- systemctl status ${SERVICE_NAME} ---"
    systemctl status "$SERVICE_NAME" --no-pager 2>/dev/null | tail -n 25 | sed 's/^/    /' || true
    die "BeaverHabits antwortet nicht (letzter HTTP-Code auf /health: ${http_code:-keiner}).\n  Debug: systemctl status ${SERVICE_NAME} && journalctl -u ${SERVICE_NAME} -n 100"
fi
ok "BeaverHabits antwortet (HTTP ${http_code} auf /health, Port ${APP_PORT})"

if [[ "$MODERN_READY" == "1" ]]; then
    modern_code="000"
    for _ in 1 2 3 4 5; do
        modern_code=$(curl -s -o /dev/null --max-time 5 -w '%{http_code}' "http://127.0.0.1:${APP_PORT}/modern/" || true)
        [[ "$modern_code" == "200" ]] && break
        sleep 1
    done
    if [[ "$modern_code" == "200" ]]; then
        ok "ModernUI antwortet unter /modern/ (HTTP 200)"
    else
        warn "ModernUI antwortet nicht unter /modern/ (HTTP ${modern_code:-000}) – klassische UI läuft weiter."
    fi
fi

echo ">>> Datenpfade und Rechte prüfen ..."
[[ -d "$APP_DIR/.user" ]] || die "Datenverzeichnis ${APP_DIR}/.user fehlt."
[[ -f "$APP_DIR/.user/habits.db" ]] || die "SQLite-Datenbank ${APP_DIR}/.user/habits.db fehlt nach dem Start."
env_mode=$(stat -c '%a' "$ENV_FILE" 2>/dev/null || echo "?")
[[ "$env_mode" == "600" ]] || die "${ENV_FILE} hat Modus ${env_mode} statt 600."
ok "Daten: ${APP_DIR}/.user (habits.db + JSONs + .nicegui) | Env: ${ENV_FILE} (0600)"

echo ">>> Setup abgeschlossen."
INNEREOF
}

# ── Host-Wrapper für das In-Container-Setup ────────────────────────────────
run_inner_setup() {
    local ct_id="$1"
    header "⚙️  Installiere BeaverHabits im Container $ct_id"

    local host_dns
    host_dns=$(grep -h '^nameserver' /etc/resolv.conf 2>/dev/null \
               | awk '{print $2}' | grep -v '^127\.' | head -1 || true)

    local tz_in="$TZ_NAME"
    if [[ -z "$tz_in" ]]; then
        if [[ -r /etc/timezone ]]; then
            tz_in=$(tr -d '[:space:]' < /etc/timezone)
        elif [[ -L /etc/localtime ]]; then
            tz_in=$(readlink /etc/localtime | sed 's#.*/zoneinfo/##')
        fi
    fi
    [[ -n "$tz_in" ]] || tz_in="Europe/Berlin"
    if ! [[ "$tz_in" =~ ^[A-Za-z0-9_+.-]+(/[A-Za-z0-9_+.-]+)*$ ]]; then
        warn "Host-Zeitzone '${tz_in}' ungültig – nutze Europe/Berlin"
        tz_in="Europe/Berlin"
    fi

    write_inner_script
    pct push "$ct_id" "$TMP_DIR/setup-inner.sh" /root/setup-inner.sh
    # Variablen via env in den Container (kein Expansion-Heredoc → keine
    # Escaping-Gruben). set -o pipefail: ein Crash im Inner-Script darf nicht
    # durch `tee` maskiert werden.
    if ! pct exec "$ct_id" -- env \
        APP_DIR="$APP_DIR" \
        APP_USER="$APP_USER" \
        STATE_DIR="$STATE_DIR" \
        APP_PORT="$APP_PORT" \
        ENV_DIR="$ENV_DIR" \
        ENV_FILE="$ENV_FILE" \
        MODERN_DIR="$MODERN_DIR" \
        MODERN_REPO_URL="$MODERN_REPO_URL" \
        UPSTREAM_REPO="$UPSTREAM_REPO_URL" \
        UPSTREAM_REF="$UPSTREAM_REF" \
        UV_PIN="$UV_PIN" \
        PYTHON_VERSION="$PYTHON_VERSION" \
        TZ_IN="$tz_in" \
        HOST_DNS="${host_dns:-1.1.1.1}" \
        bash -c 'set -o pipefail; bash /root/setup-inner.sh 2>&1 | tee /var/log/beaverhabits-setup.log'; then
        err "In-Container-Setup fehlgeschlagen – Details im Log oben (Setup-Log: /var/log/beaverhabits-setup.log)."
        return 1
    fi
}

# ── Verifikation ───────────────────────────────────────────────────────────
verify_installation() {
    local ct_id="$1" tries=0 code="" active=false

    header "✅ Verifikation"

    while true; do
        if pct exec "$ct_id" -- systemctl is-active --quiet beaverhabits 2>/dev/null; then
            active=true
            break
        fi
        tries=$((tries + 1))
        if [[ $tries -ge 30 ]]; then
            break
        fi
        sleep 1
    done
    if $active; then
        ok "Service beaverhabits läuft (systemctl is-active)"
    else
        die "Service beaverhabits läuft nicht.\n  Debug: pct exec $ct_id -- journalctl -u beaverhabits -e && pct exec $ct_id -- systemctl status beaverhabits"
    fi

    if pct exec "$ct_id" -- systemctl is-enabled --quiet beaverhabits 2>/dev/null; then
        ok "Service beaverhabits ist beim Booten aktiviert (systemctl enable)"
    else
        warn "Service beaverhabits ist nicht enabled (systemctl is-enabled meldete nein) – prüfen: pct exec $ct_id -- systemctl is-enabled beaverhabits"
    fi

    tries=0
    code="000"
    while true; do
        code=$(pct exec "$ct_id" -- curl -s -o /dev/null --max-time 3 -w '%{http_code}' \
               "http://127.0.0.1:${APP_PORT}/health" || true)
        if [[ "$code" == "200" ]]; then
            ok "Health-Endpoint antwortet im Container (HTTP ${code} auf /health, Port ${APP_PORT})"
            break
        fi
        tries=$((tries + 1))
        if [[ $tries -ge 30 ]]; then
            die "Health-Endpoint antwortet nicht im Container (letzter HTTP-Code: ${code:-unbekannt}).\n  Debug: pct exec $ct_id -- journalctl -u beaverhabits -n 100"
        fi
        sleep 2
    done

    if pct exec "$ct_id" -- curl -s -o /dev/null --max-time 5 -w '%{http_code}' \
           "http://127.0.0.1:${APP_PORT}/register" 2>/dev/null | grep -q '^200$'; then
        ok "Registrierungsseite /register antwortet (HTTP 200)"
    else
        warn "Registrierungsseite /register antwortet unerwartet – bitte im Browser prüfen."
    fi

    if pct exec "$ct_id" -- curl -s -o /dev/null --max-time 5 -w '%{http_code}' \
           "http://127.0.0.1:${APP_PORT}/modern/" 2>/dev/null | grep -q '^200$'; then
        ok "ModernUI antwortet im Container unter /modern/ (HTTP 200)"
    else
        warn "ModernUI unter /modern/ antwortet nicht – klassische Oberfläche funktioniert weiterhin."
    fi

    if pct exec "$ct_id" -- test -f "${APP_DIR}/.user/habits.db" 2>/dev/null; then
        ok "SQLite-Datenbank vorhanden (${APP_DIR}/.user/habits.db)"
    else
        warn "SQLite-Datei ${APP_DIR}/.user/habits.db (noch) nicht gefunden – Logs prüfen."
    fi

    local env_mode
    env_mode=$(pct exec "$ct_id" -- stat -c '%a' "$ENV_FILE" 2>/dev/null || true)
    if [[ "$env_mode" == "600" ]]; then
        ok "Env-Datei ist nur für root lesbar (0600)"
    else
        warn "Env-Datei-Modus unerwartet: '${env_mode:-unbekannt}' (erwartet 600)"
    fi

    if pct config "$ct_id" 2>/dev/null | grep -q '^onboot: 1'; then
        ok "Container startet beim Booten (onboot=1)"
    else
        warn "onboot=1 nicht bestätigt – pct config $ct_id | grep onboot prüfen"
    fi

    local ct_ip="" host_code=""
    ct_ip=$(get_ct_ip "$ct_id")
    if [[ -n "$ct_ip" ]]; then
        host_code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 \
                    "http://${ct_ip}:${APP_PORT}/health" || true)
        if [[ "$host_code" == "200" ]]; then
            ok "Vom Host erreichbar: http://${ct_ip}:${APP_PORT}/health (HTTP ${host_code})"
        else
            warn "Im CT OK, aber vom Proxmox-Host nicht erreichbar (HTTP ${host_code:-000} über http://${ct_ip}:${APP_PORT}/health)."
            info "Prüfe CT-Firewall (pct config $ct_id | grep -E 'net0|firewall') und Bridge-Setup."
        fi
    else
        warn "Container-IP konnte nicht ermittelt werden."
    fi
}

# ── Zusammenfassung ────────────────────────────────────────────────────────
print_summary() {
    header "🦫  BeaverHabits ist bereit!"

    local ct_ip="" app_version=""
    ct_ip=$(get_ct_ip "$CT_ID")
    if [[ -z "$ct_ip" ]]; then
        ct_ip="<IP-ADRESSE>"
    fi
    app_version=$(pct exec "$CT_ID" -- git -c safe.directory="$APP_DIR" -C "$APP_DIR" \
        describe --tags --always 2>/dev/null | tail -1 || true)
    [[ -n "$app_version" ]] || app_version="${UPSTREAM_REF}"

    echo ""
    echo -e "  ${GREEN}${BOLD}════════════════════════════════════════════════════════════${NC}"
    echo -e "  ${GREEN}  🌐 ModernUI:  http://${ct_ip}:${APP_PORT}/modern/${NC}"
    echo -e "  ${GREEN}  🖥️  Klassisch: http://${ct_ip}:${APP_PORT}/${NC}"
    echo -e "  ${GREEN}  👤 Konto:     im Browser unter /modern/ → „Konto erstellen“ (gilt für beide UIs)${NC}"
    echo -e "  ${GREEN}  🐚 Terminal:  pct enter ${CT_ID}${NC}"
    if [[ -n "$CT_PASSWORD" ]]; then
        echo -e "  ${GREEN}  🔑 Root-PW:   ${CT_PASSWORD}${NC}"
    fi
    echo -e "  ${GREEN}  🔧 Installer: v${INSTALLER_VERSION} (upstream ${UPSTREAM_OWNER}/${UPSTREAM_REPO} ${app_version})${NC}"
    echo -e "  ${GREEN}  📦 App:       ${APP_DIR} (Git-Checkout, Ref ${UPSTREAM_REF})${NC}"
    echo -e "  ${GREEN}  💾 Daten:     ${APP_DIR}/.user (habits.db, JSONs, .nicegui)${NC}"
    echo -e "  ${GREEN}  ⚙️  Env:       ${ENV_FILE} (0600, Secrets generiert)${NC}"
    echo -e "  ${GREEN}${BOLD}════════════════════════════════════════════════════════════${NC}"
    echo ""
    echo -e "  ${CYAN}Erste Schritte:${NC}"
    echo "  1. http://${ct_ip}:${APP_PORT}/modern/ öffnen → Konto erstellen oder anmelden"
    echo "  2. Gewohnheiten anlegen und täglich abhaken (Grid, Streaks, Heatmap, Statistiken)"
    echo "  3. Optional: Tags, Notizen, Export/Import, API-Tokens (klassische UI: /gui/tokens)"
    echo ""
    echo -e "  ${CYAN}Nützliche Befehle (exakt kopierbar):${NC}"
    echo "  Status:    ${ONE_LINER} --status"
    echo "  Update:    ${ONE_LINER} --update"
    echo "  Deinstall: ${ONE_LINER} --uninstall"
    echo "  Logs:      pct exec ${CT_ID} -- journalctl -u beaverhabits -f"
    echo "  Neustart:  pct exec ${CT_ID} -- systemctl restart beaverhabits"
    echo ""
    warn "Daten (habits.db, JSONs, NiceGUI-Storage) und Secrets liegen im CT – --update erhält sie, pct destroy löscht sie."
    warn "Für Backups: pct backup / vzdump (oder regelmäßiger Snapshot). Die Env-Datei enthält die JWT-/Session-Secrets."
    warn "Registrierung ist standardmäßig offen – Account gleich nach der Installation anlegen. Port ${APP_PORT} nur im LAN erreichbar lassen; für Fernzugriff Reverse Proxy/HTTPS davorsetzen."
    if [[ "$CT_IP" == "dhcp" ]]; then
        warn "CT hat DHCP – empfohlen: DHCP-Reservierung im Router, damit die URL stabil bleibt."
    fi
}

# ── Install ────────────────────────────────────────────────────────────────
do_install() {
    header "🦫 Installiere BeaverHabits (LXC)"
    info "Installer-Version: v${INSTALLER_VERSION}"

    if [[ $EUID -ne 0 ]]; then
        die "Bitte als root ausführen (auf dem Proxmox-Host)."
    fi
    if ! command -v pct >/dev/null 2>&1; then
        die "pct nicht gefunden – das Script muss auf einem Proxmox-VE-Host laufen."
    fi

    detect_interactive

    local existing
    existing=$(find_ct_id_by_hostname || true)
    if [[ -n "$existing" ]]; then
        if $FORCE_RECREATE; then
            warn "Container $existing ($CT_HOSTNAME) existiert – --force: lösche und lege neu an."
            pct stop "$existing" || true
            pct destroy "$existing" --purge
        elif $INTERACTIVE && ask_yes_no "Container $existing ($CT_HOSTNAME) existiert bereits – Update durchführen?" j; then
            UPDATE=true
            do_update
            exit 0
        else
            die "Container $existing mit Hostname '$CT_HOSTNAME' existiert bereits.\n  Update:  ${ONE_LINER} --update\n  Neu aufsetzen:  ${ONE_LINER} --force"
        fi
    fi

    prompt_ct_settings
    resolve_upstream_ref

    # Debian-Template sicherstellen (13 bevorzugt, Fallback 12), arch-bewusst.
    header "🧱 Container-Template"
    local arch template="" t_arch
    arch=$(host_arch)
    if [[ -z "$arch" ]]; then
        die "Host-Architektur $(uname -m) wird nicht unterstützt (amd64/arm64 erwartet)."
    fi
    info "Host-Architektur: $(uname -m) → Template-Suffix '${arch}'"

    template=$(pveam list local 2>/dev/null | awk '{print $1}' \
        | grep -o "debian-1[23]-standard[^ ]*_${arch}\\.tar[^ ]*" | sort -rV | head -1 || true)
    if [[ -z "$template" ]]; then
        info "Kein passendes Debian-12/13-Template (${arch}) vorhanden – lade es herunter ..."
        pveam update >/dev/null 2>&1 || true
        template=$(pveam available --section system 2>/dev/null \
            | grep -o "debian-1[23]-standard[^ ]*_${arch}\\.tar[^ ]*" | sort -rV | head -1 || true)
        if [[ -z "$template" ]]; then
            die "Kein debian-12/13-standard-Template für ${arch} gefunden (pveam available leer?)."
        fi
        pveam download local "$template" >/dev/null 2>&1 || true
    fi
    ok "Template: ${template} (arch ${arch})"

    t_arch="${template%.tar*}"
    t_arch="${t_arch##*_}"
    if [[ "$t_arch" != "$arch" ]]; then
        die "Template '${template}' passt nicht zur Host-Architektur ($(uname -m) → ${arch}).\n  Bitte ein ${arch}-Template bereitstellen: pveam available --section system | grep ${arch}"
    fi

    select_storage

    # ID, Passwort & Validierung
    if [[ -z "$CT_ID" ]]; then
        CT_ID=$(find_free_id)
        info "Nächste freie CT-ID: $CT_ID"
    fi
    if ! [[ "$CT_ID" =~ ^[0-9]+$ ]] || ((CT_ID < 100 || CT_ID > 999999999)); then
        die "Ungültige Container-ID: '$CT_ID' (100–999999999 erwartet)"
    fi
    if pct status "$CT_ID" &>/dev/null || { command -v qm >/dev/null 2>&1 && qm status "$CT_ID" &>/dev/null; }; then
        die "ID ${CT_ID} ist bereits belegt (CT oder VM)."
    fi
    if [[ -z "$CT_PASSWORD" ]]; then
        CT_PASSWORD=$(openssl rand -base64 18 2>/dev/null | tr -dc 'A-Za-z0-9' | cut -c1-16 || true)
        if [[ -z "$CT_PASSWORD" ]]; then
            CT_PASSWORD="${APP_SLUG}-$(date +%s)"
        fi
    fi

    # Container anlegen
    header "🚀 Erzeuge Container $CT_ID ($CT_HOSTNAME)"
    local net0="name=eth0,bridge=${CT_BRIDGE},ip=${CT_IP}"
    if [[ -n "$CT_GATEWAY" ]]; then
        net0+=",gateway=${CT_GATEWAY}"
    fi
    net0+=",firewall=0"
    local ssh_keys_args=()
    if [[ -n "$CT_SSHKEY" ]]; then
        if [[ "$CT_SSHKEY" == http://* || "$CT_SSHKEY" == https://* ]]; then
            info "Lade SSH-Public-Key herunter ..."
            wget -q --tries=3 -O "$TMP_DIR/sshkey.pub" "$CT_SSHKEY" || die "SSH-Key-URL nicht ladbar: $CT_SSHKEY"
        elif [[ -f "$CT_SSHKEY" ]]; then
            cp "$CT_SSHKEY" "$TMP_DIR/sshkey.pub"
        else
            die "SSH-Key-Datei nicht gefunden: $CT_SSHKEY"
        fi
        if [[ ! -s "$TMP_DIR/sshkey.pub" ]]; then
            die "SSH-Key-Datei ist leer: $CT_SSHKEY"
        fi
        SSH_KEY_FILE="$TMP_DIR/sshkey.pub"
        ok "SSH-Public-Key wird in den Container installiert (ssh-key-Login als root)"
        ssh_keys_args=(--ssh-public-keys "$SSH_KEY_FILE")
    fi
    pct create "$CT_ID" "local:vztmpl/${template}" \
        --hostname "$CT_HOSTNAME" \
        --cores "$CT_CORES" \
        --memory "$CT_MEMORY" \
        --swap "$CT_SWAP" \
        --rootfs "${CT_STORAGE}:${CT_ROOTFS}" \
        --net0 "$net0" \
        --unprivileged "$UNPRIV" \
        --features nesting=1,keyctl=1 \
        --onboot 1 \
        --start 1 \
        --description "${APP_NAME} – https://github.com/${UPSTREAM_OWNER}/${UPSTREAM_REPO}" \
        --password "$CT_PASSWORD" \
        "${ssh_keys_args[@]}"
    verify_ct_started "$CT_ID"

    wait_for_ct_network "$CT_ID"
    verify_ct_dns "$CT_ID"

    run_inner_setup "$CT_ID"
    verify_installation "$CT_ID"
    print_summary
}

# ── Update ─────────────────────────────────────────────────────────────────
do_update() {
    header "🔄 Update BeaverHabits (Daten + Secrets bleiben erhalten)"

    local ct_id
    ct_id="${CT_ID:-$(find_ct_id_by_hostname || true)}"
    if [[ -z "$ct_id" ]]; then
        die "Kein Container mit Hostname '$CT_HOSTNAME' gefunden.\n  Erst installieren:  ${ONE_LINER}"
    fi
    CT_ID="$ct_id"

    resolve_upstream_ref
    ensure_ct_running "$ct_id"
    verify_ct_dns "$ct_id"

    run_inner_setup "$ct_id"
    verify_installation "$ct_id"

    ok "Update abgeschlossen – Daten (.user) und Secrets blieben erhalten."
    print_summary
}

# ── Uninstall ──────────────────────────────────────────────────────────────
do_uninstall() {
    header "🗑️  Deinstalliere BeaverHabits"

    local ct_id
    ct_id="${CT_ID:-$(find_ct_id_by_hostname || true)}"
    if [[ -z "$ct_id" ]]; then
        warn "Kein Container mit Hostname '$CT_HOSTNAME' gefunden – nichts zu tun."
        return 0
    fi
    CT_ID="$ct_id"

    warn "Container $ct_id ($CT_HOSTNAME) wird GESTOPPT und GELÖSCHT."
    warn "ALLE Daten gehen verloren: habits.db, Habit-JSONs, NiceGUI-Storage und Secrets."
    if ! $ASSUME_YES; then
        local answer=""
        if ! read -r -t 60 -p "Wirklich löschen? (ja/NEIN): " answer; then
            die "Keine Bestätigung erhalten (nicht-interaktiv?) – nichts gelöscht.\n  Erzwingen:  ${ONE_LINER} --uninstall --yes"
        fi
        if [[ "$answer" != "ja" ]]; then
            info "Abgebrochen – nichts gelöscht."
            return 0
        fi
    fi
    pct stop "$ct_id" || true
    pct destroy "$ct_id" --purge
    ok "Container $ct_id entfernt."
}

# ── Status ─────────────────────────────────────────────────────────────────
do_status() {
    header "📊 Status BeaverHabits"
    info "Installer-Version: v${INSTALLER_VERSION} | Upstream-Pin: ${UPSTREAM_PIN}"

    local ct_id
    ct_id="${CT_ID:-$(find_ct_id_by_hostname || true)}"
    if [[ -z "$ct_id" ]]; then
        warn "Kein Container mit Hostname '$CT_HOSTNAME' gefunden."
        info "Installieren:  ${ONE_LINER}"
        return 0
    fi
    CT_ID="$ct_id"

    pct list 2>/dev/null | awk -v id="$ct_id" '$1==id {print "Container:  " $1 " (" $2 ") – " $NF}'

    local state
    state=$(pct status "$ct_id" 2>/dev/null | awk '{print $2}' || true)
    if [[ "$state" != "running" ]]; then
        warn "Container $ct_id ist nicht gestartet (${state:-unbekannt}) – Service/Web-UI ohne Start nicht prüfbar."
        info "Starten:    pct start $ct_id"
        return 0
    fi

    if pct exec "$ct_id" -- systemctl is-active --quiet beaverhabits 2>/dev/null; then
        ok "Service:   beaverhabits läuft (systemctl is-active)"
    else
        err "Service:   beaverhabits läuft NICHT"
        info "Logs:      pct exec $ct_id -- journalctl -u beaverhabits -e"
    fi
    if pct exec "$ct_id" -- systemctl is-enabled --quiet beaverhabits 2>/dev/null; then
        info "Boot:      beaverhabits ist enabled (startet automatisch)"
    else
        warn "Boot:      beaverhabits ist NICHT enabled"
    fi

    local ver commit
    ver=$(pct exec "$ct_id" -- git -c safe.directory="$APP_DIR" -C "$APP_DIR" \
        describe --tags --always 2>/dev/null | tail -1 || true)
    commit=$(pct exec "$ct_id" -- git -c safe.directory="$APP_DIR" -C "$APP_DIR" \
        rev-parse --short=7 HEAD 2>/dev/null | tail -1 || true)
    info "Version:   ${ver:-unbekannt} (Commit ${commit:-unbekannt})"

    local data_size=""
    data_size=$(pct exec "$ct_id" -- du -sh "$APP_DIR/.user" 2>/dev/null | awk '{print $1}' || true)
    [[ -n "$data_size" ]] && info "Daten:     ${data_size} (${APP_DIR}/.user)"

    if pct exec "$ct_id" -- curl -s -o /dev/null --max-time 3 -w '%{http_code}' \
        "http://127.0.0.1:${APP_PORT}/health" 2>/dev/null | grep -q '^200$'; then
        ok "Web-UI:    antwortet im Container auf Port ${APP_PORT} (/health 200)"
    else
        warn "Web-UI:    antwortet im Container nicht (Port ${APP_PORT})"
    fi

    if pct exec "$ct_id" -- curl -s -o /dev/null --max-time 3 -w '%{http_code}' \
        "http://127.0.0.1:${APP_PORT}/modern/" 2>/dev/null | grep -q '^200$'; then
        info "ModernUI:  aktiv unter /modern/ (HTTP 200)"
    else
        warn "ModernUI:  /modern/ antwortet nicht – klassische UI unter /"
    fi

    local ip code=""
    ip=$(get_ct_ip "$ct_id")
    if [[ -n "$ip" ]]; then
        code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "http://${ip}:${APP_PORT}/health" || true)
        if [[ "$code" == "200" ]]; then
            ok "ModernUI:  http://${ip}:${APP_PORT}/modern/"
            ok "Klassisch: http://${ip}:${APP_PORT}/  (/health HTTP ${code})"
        else
            warn "URL:       HTTP-Code ${code:-unbekannt} von http://${ip}:${APP_PORT}/health"
        fi
    else
        warn "Container hat keine IP (läuft er?)."
    fi
}

# ── Main ───────────────────────────────────────────────────────────────────
parse_args "$@"

TMP_DIR=$(mktemp -d)

if $UNINSTALL; then
    do_uninstall
elif $UPDATE; then
    do_update
elif $STATUS_CHECK; then
    do_status
else
    do_install
fi
