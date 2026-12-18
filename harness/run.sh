#!/usr/bin/env bash
# =============================================================================
#  🦫 BeaverHabitServer – Mock-Harness
#  Testet install/beaverhabits.sh End-to-End gegen gemockte Proxmox-Werkzeuge:
#   - `unshare -rm` mappt den Harness-User auf root (EUID-Prüfung des Scripts)
#   - pct/qm/pvesm/pveam/curl/wget/openssl/uname als Mocks (Fakebin)
#   - Der Host-Teil des Installers läuft ECHT, `pct exec` wird gemockt
#     (In-Container-Setup wird anhand der Env-Variablen + Exit-Code simuliert)
#   - Statische Prüfung des In-Container-Setups (uv, Python 3.14, systemd,
#     Env-Schutz, Nicht-root-Service, Health-Check)
#
#  Usage: bash harness/run.sh [-v]   (Exit 0 = alle Cases grün)
# =============================================================================
set -uo pipefail

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/install/beaverhabits.sh"
[[ -f "$SCRIPT" ]] || { echo "✘ Installer nicht gefunden: $SCRIPT"; exit 1; }

# Root-Rechte im User-Namespace (EUID 0) für die Root-Prüfung des Installers
if [[ "${BEAVER_HARNESS_INNER:-}" != "1" ]]; then
    if command -v unshare >/dev/null 2>&1 && unshare -rm true 2>/dev/null; then
        exec unshare -rm env BEAVER_HARNESS_INNER=1 bash "$0" "$@"
    fi
    echo "✘ unshare -rm nicht verfügbar – Harness braucht User-Namespaces." >&2
    exit 1
fi

MK=$(mktemp -d /tmp/beaver-harness.XXXXXX)
KEEP="${HARNESS_KEEP:-0}"
trap 'if [[ "$KEEP" == "1" ]]; then echo "(Behalten: $MK)"; else rm -rf "$MK"; fi' EXIT
HS="$MK/state"
BIN="$MK/bin"
CASES="$MK/cases"
mkdir -p "$HS" "$BIN" "$CASES"
export HARNESS_STATE="$HS"

CT_IP="10.120.5.42"
PASS="MockCTPassw0rd12"
PIN="v0.11.1"
LATEST="v0.12.0"

PASSED=0; FAILED=0; CUR_NAME=""; CUR_DIR=""; OUT=""; RC=0
VERBOSE=0
[[ "${1:-}" == "-v" ]] && VERBOSE=1

pass() { PASSED=$((PASSED + 1)); echo "  ✔ $CUR_NAME – $1"; }
fail() { FAILED=$((FAILED + 1)); echo "  ✘ $CUR_NAME – $1"; [[ -n "${2:-}" ]] && echo "      ↳ $2"; }
t() { CUR_NAME="$1"; CUR_DIR=$(mktemp -d "$CASES/case.XXXXXX"); }
assert_rc() {
    if [[ "$RC" == "$1" ]]; then pass "exit=$1"; else fail "exit=$RC, erwartet $1"; [[ "$VERBOSE" == 1 ]] && tail -n 30 "$CUR_DIR/out.log"; fi
}
assert_out() {
    if grep -qF -- "$1" "$CUR_DIR/out.log" 2>/dev/null; then pass "Ausgabe enthält: $1"; else fail "Ausgabe enthält NICHT: $1"; fi
}
assert_no_out() {
    if grep -qF -- "$1" "$CUR_DIR/out.log" 2>/dev/null; then fail "Ausgabe enthält (sollte nicht): $1"; else pass "Ausgabe enthält nicht (korrekt): $1"; fi
}
assert_file() { [[ -f "$1" ]] && pass "Datei: $(basename "$1")" || fail "Datei fehlt: $1"; }
assert_fcontains() {
    if [[ -f "$1" ]] && grep -qF -- "$2" "$1"; then pass "$(basename "$1") enthält: $2"; else fail "$(basename "$1") enthält NICHT: $2"; fi
}
assert_no_fcontains() {
    if [[ -f "$1" ]] && grep -qF -- "$2" "$1"; then fail "$(basename "$1") enthält (sollte nicht): $2"; else pass "$(basename "$1") enthält nicht (korrekt): $2"; fi
}
assert_calls() { # needle
    if grep -qF -- "$1" "$HS/calls.log" 2>/dev/null; then pass "Call geloggt: $1"; else fail "Call fehlt: $1"; fi
}
assert_no_calls() { # needle
    if grep -qF -- "$1" "$HS/calls.log" 2>/dev/null; then fail "Call unerwartet: $1"; else pass "Call nicht vorhanden (korrekt): $1"; fi
}

run_installer() {
    OUT=$(HARNESS_STATE="$HS" PATH="$BIN:$PATH" bash "$SCRIPT" "$@" </dev/null 2>&1)
    RC=$?
    printf '%s\n' "$OUT" > "$CUR_DIR/out.log"
    return 0
}

# ── Mock-Suite schreiben ───────────────────────────────────────────────────
cat > "$BIN/_common.sh" <<'EOF'
state_get() { cat "$HARNESS_STATE/$1" 2>/dev/null; }
log_call() { echo "$(basename "$0") $*" >> "$HARNESS_STATE/calls.log"; }
ct_has() { awk -v id="$1" '$1==id {f=1} END {exit !f}' "$HARNESS_STATE/ct_list" 2>/dev/null; }
EOF

cat > "$BIN/pct" <<'EOF'
#!/usr/bin/env bash
source "$(dirname "$0")/_common.sh"
log_call "$@"
cmd="${1:-}"
case "$cmd" in
  list)
    echo "VMID       Status     Lock         Name"
    cat "$HARNESS_STATE/ct_list" 2>/dev/null || true
    exit 0
    ;;
  create)
    id="$2"; shift 2
    printf '%s\n' "$*" > "$HARNESS_STATE/pct-create.args"
    host=""
    prev=""
    for a in "$@"; do
      [[ "$prev" == "--hostname" ]] && host="$a"
      prev="$a"
    done
    echo "$id running $host" >> "$HARNESS_STATE/ct_list"
    echo "Created container $id"
    exit 0
    ;;
  push)
    exit 0
    ;;
esac
id="${2:-}"; shift 2 2>/dev/null || shift $#
[[ "${1:-}" == "--" ]] && shift
args="$*"
case "$cmd" in
  status)
    if ct_has "$id"; then
      st=$(awk -v id="$id" '$1==id {print $2; exit}' "$HARNESS_STATE/ct_list")
      echo "status: $st"; exit 0
    fi
    exit 1
    ;;
  config)
    if ct_has "$id"; then
      echo "onboot: $(state_get onboot | head -1)"; exit 0
    fi
    exit 1
    ;;
  start|stop)
    if ct_has "$id"; then
      new="running"; [[ "$cmd" == "stop" ]] && new="stopped"
      awk -v id="$id" -v st="$new" '$1==id {$2=st} {print}' "$HARNESS_STATE/ct_list" > "$HARNESS_STATE/ct_list.tmp"
      mv "$HARNESS_STATE/ct_list.tmp" "$HARNESS_STATE/ct_list"
      exit 0
    fi
    exit 1
    ;;
  destroy)
    if ct_has "$id"; then
      awk -v id="$id" '$1!=id' "$HARNESS_STATE/ct_list" > "$HARNESS_STATE/ct_list.tmp"
      mv "$HARNESS_STATE/ct_list.tmp" "$HARNESS_STATE/ct_list"
      exit 0
    fi
    exit 1
    ;;
  exec)
    if [[ "$args" == *"setup-inner.sh"* ]]; then
      : > "$HARNESS_STATE/inner-env.txt"
      for a in "$@"; do
        [[ "$a" == *=* ]] && echo "$a" >> "$HARNESS_STATE/inner-env.txt"
      done
      if [[ "$(state_get inner_fail)" == "1" ]]; then
        echo "✘ Setup-Fehler: exit 1 in Zeile 99: mock"
        exit 1
      fi
      echo "✔ Mock-In-Container-Setup abgeschlossen"
      exit 0
    fi
    if [[ "$args" == *"hostname -I"* ]]; then
      cat "$HARNESS_STATE/ct_ip" 2>/dev/null || echo "10.120.5.42"
      exit 0
    fi
    if [[ "$args" == *"getent hosts"* ]]; then
      [[ "$(state_get dns_ok)" == "1" ]] && exit 0 || exit 2
    fi
    if [[ "$args" == *"systemctl is-active"* ]]; then
      [[ "$(state_get service_active)" == "1" ]] && exit 0 || exit 3
    fi
    if [[ "$args" == *"systemctl is-enabled"* ]]; then
      [[ "$(state_get service_enabled)" == "1" ]] && exit 0 || exit 1
    fi
    if [[ "$args" == *"curl"* && "$args" == *"127.0.0.1"* ]]; then
      if [[ "$args" == *"/register"* ]]; then
        state_get inner_register_code || echo "200"
      elif [[ "$args" == *"/modern"* ]]; then
        state_get inner_modern_code || echo "200"
      else
        state_get inner_http_code || echo "200"
      fi
      exit 0
    fi
    if [[ "$args" == *"test -f"*"habits.db"* ]]; then
      [[ "$(state_get db_exists)" == "1" ]] && exit 0 || exit 1
    fi
    if [[ "$args" == *"stat -c"* ]]; then
      state_get env_mode || echo "600"
      exit 0
    fi
    if [[ "$args" == *"describe --tags"* ]]; then
      state_get ct_version || echo "v0.11.1"
      exit 0
    fi
    if [[ "$args" == *"rev-parse"* ]]; then
      state_get ct_commit || echo "eb32923"
      exit 0
    fi
    if [[ "$args" == *"du -sh"* ]]; then
      echo "12M"
      exit 0
    fi
    if [[ "$args" == *"tail -n 40 /var/log/beaverhabits-setup.log"* || "$args" == *"journalctl -u beaverhabits"* || "$args" == *"systemctl status beaverhabits"* ]]; then
      echo "mock journal: service failed"
      exit 0
    fi
    exit 0
    ;;
esac
exit 0
EOF

cat > "$BIN/qm" <<'EOF'
#!/usr/bin/env bash
source "$(dirname "$0")/_common.sh"
log_call "$@"
case "${1:-}" in
  list) echo "VMID NAME STATUS"; cat "$HARNESS_STATE/qm_list" 2>/dev/null || true; exit 0 ;;
  status) grep -q "^${2:-} " "$HARNESS_STATE/qm_list" 2>/dev/null && exit 0 || exit 1 ;;
esac
exit 0
EOF

cat > "$BIN/pvesm" <<'EOF'
#!/usr/bin/env bash
source "$(dirname "$0")/_common.sh"
log_call "$@"
if [[ "${1:-}" == "status" ]]; then
  echo "Name             Type     Status     Total (KiB)      Used (KiB)      Available (KiB)      %"
  cat "$HARNESS_STATE/pvesm.txt" 2>/dev/null || true
fi
exit 0
EOF

cat > "$BIN/pveam" <<'EOF'
#!/usr/bin/env bash
source "$(dirname "$0")/_common.sh"
log_call "$@"
case "${1:-}" in
  list) cat "$HARNESS_STATE/templates.txt" 2>/dev/null || true ;;
  available) cat "$HARNESS_STATE/available_templates.txt" 2>/dev/null || true ;;
  update) : ;;
  download)
    name="${3:-}"
    echo "local:vztmpl/$name" >> "$HARNESS_STATE/templates.txt"
    ;;
esac
exit 0
EOF

cat > "$BIN/curl" <<'EOF'
#!/usr/bin/env bash
source "$(dirname "$0")/_common.sh"
log_call "$@"
url=""
for a in "$@"; do [[ "$a" == http://* || "$a" == https://* ]] && url="$a"; done
if [[ "$url" == *"api.github.com/repos/daya0576/beaverhabits/releases/latest"* ]]; then
  if [[ "$(state_get release_fail)" == "1" ]]; then exit 22; fi
  printf '{\n  "tag_name": "%s",\n  "name": "%s"\n}\n' "$(state_get latest_tag)" "$(state_get latest_tag)"
  exit 0
fi
if [[ "$url" == http://* ]]; then
  if [[ "$(state_get host_http_fail)" == "1" ]]; then echo -n "000"; else state_get host_http_code || echo -n "200"; fi
  exit 0
fi
exit 22
EOF

cat > "$BIN/wget" <<'EOF'
#!/usr/bin/env bash
source "$(dirname "$0")/_common.sh"
log_call "$@"
out=""
prev=""
for a in "$@"; do
  [[ "$prev" == "-O" ]] && out="$a"
  prev="$a"
done
if [[ -n "$out" ]]; then echo "ssh-ed25519 AAAAMockKey test@mock" > "$out"; fi
exit 0
EOF

cat > "$BIN/openssl" <<'EOF'
#!/usr/bin/env bash
echo "MockCTPassw0rd12"
EOF

cat > "$BIN/uname" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-m" ]]; then cat "$HARNESS_STATE/host_arch_m" 2>/dev/null || echo "x86_64"; else echo "Linux"; fi
EOF

chmod +x "$BIN"/pct "$BIN"/qm "$BIN"/pvesm "$BIN"/pveam "$BIN"/curl "$BIN"/wget "$BIN"/openssl "$BIN"/uname

# ── State-Helfer ───────────────────────────────────────────────────────────
reset_state() {
    : > "$HS/calls.log"
    : > "$HS/ct_list"
    : > "$HS/qm_list"
    : > "$HS/inner-env.txt"
    rm -f "$HS/pct-create.args"
    echo "$CT_IP" > "$HS/ct_ip"
    echo "x86_64" > "$HS/host_arch_m"
    echo "1" > "$HS/dns_ok"
    echo "1" > "$HS/service_active"
    echo "1" > "$HS/service_enabled"
    echo "1" > "$HS/db_exists"
    echo "600" > "$HS/env_mode"
    echo "1" > "$HS/onboot"
    echo "200" > "$HS/inner_http_code"
    echo "200" > "$HS/inner_register_code"
    echo "200" > "$HS/inner_modern_code"
    echo "200" > "$HS/host_http_code"
    echo "v0.11.1" > "$HS/ct_version"
    echo "eb32923" > "$HS/ct_commit"
    echo "$LATEST" > "$HS/latest_tag"
    echo "0" > "$HS/release_fail"
    echo "0" > "$HS/host_http_fail"
    echo "0" > "$HS/inner_fail"
    cat > "$HS/templates.txt" <<'T'
local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst
local:vztmpl/debian-13-standard_13.6-1_amd64.tar.zst
T
    cp "$HS/templates.txt" "$HS/available_templates.txt"
    sed -i 's|^local:vztmpl/|system          |' "$HS/available_templates.txt"
    # Realer Host-Zustand: local (dir) hat 9,2 GiB frei, local-lvm (thin) 5,0 GiB (96,8 % voll)
    # → Thin-Pool hat nicht 4 GB + 2 GB Puffer, Installer muss auf 'local' ausweichen.
    cat > "$HS/pvesm.txt" <<'P'
local            dir      active     71126168        57778816         9688600            81.23
local-lvm        lvmthin  active     165195776       159909511         5286264            96.80
P
}

inner_env() { grep -F -- "$1" "$HS/inner-env.txt" 2>/dev/null | head -1; }

# ── Cases ──────────────────────────────────────────────────────────────────
case_help() {
    t "help"
    run_installer --help
    assert_rc 0
    assert_out "--update"
    assert_out "--non-interactive"
    assert_out "--version REF"
    assert_out "/register"
    assert_out "--port PORT"
}

case_unknown_option() {
    t "unknown-option"
    run_installer --gibtsnicht
    assert_rc 1
    assert_out "Unbekannte Option: --gibtsnicht"
}

case_arg_validation() {
    t "arg-validation"
    run_installer --cores 0 --non-interactive
    assert_rc 1; assert_out "Ungültige CPU-Anzahl"
    run_installer --memory 100 --non-interactive
    assert_rc 1; assert_out "Ungültige RAM-Größe"
    run_installer --rootfs 2 --non-interactive
    assert_rc 1; assert_out "Ungültige Disk-Größe"
    run_installer --id abc --non-interactive
    assert_rc 1; assert_out "Ungültige Container-ID"
    run_installer --id 50 --non-interactive
    assert_rc 1; assert_out "Ungültige Container-ID"
    run_installer --ip 192.168.1.50/24 --non-interactive
    assert_rc 1; assert_out "verlangt --gateway"
    run_installer --tz "bad tz" --non-interactive
    assert_rc 1; assert_out "Ungültige Zeitzone"
    run_installer --version "bad;ref" --non-interactive
    assert_rc 1; assert_out "Ungültige Upstream-Referenz"
    run_installer --hostname "-bad" --non-interactive
    assert_rc 1; assert_out "Ungültiger Hostname"
    run_installer --gateway "kein-ip" --non-interactive
    assert_rc 1; assert_out "Ungültiges Gateway"
    run_installer --port 80 --non-interactive
    assert_rc 1; assert_out "Ungültiger Port"
    run_installer --port 99999 --non-interactive
    assert_rc 1; assert_out "Ungültiger Port"
    run_installer --port abc --non-interactive
    assert_rc 1; assert_out "Ungültiger Port"
    assert_no_calls "pct create"
}

case_fresh_install() {
    t "fresh-install"
    reset_state
    run_installer --non-interactive
    assert_rc 0
    assert_out "Kein Thin-Pool mit 4 GB + 2 GB Puffer frei (local-lvm (5 GB frei))"
    assert_out "nutze stattdessen 'local (9 GB frei)'"
    assert_out "Upstream-Release: ${LATEST}"
    assert_out "Template: debian-13-standard_13.6-1_amd64.tar.zst"
    assert_out "BeaverHabits ist bereit!"
    assert_out "http://${CT_IP}:8080/modern/"
    assert_out "http://${CT_IP}:8080/"
    assert_out "Root-PW:   ${PASS}"
    assert_out "--update"
    assert_out "--status"
    assert_out "Service beaverhabits läuft"
    assert_out "Health-Endpoint antwortet im Container (HTTP 200 auf /health, Port 8080)"
    assert_out "Registrierungsseite /register antwortet (HTTP 200)"
    assert_out "ModernUI antwortet im Container unter /modern/ (HTTP 200)"
    assert_out "Vom Host erreichbar: http://${CT_IP}:8080/health (HTTP 200)"
    assert_out "Env-Datei ist nur für root lesbar (0600)"

    local c="$HS/pct-create.args"
    assert_file "$c"
    assert_fcontains "$c" "--hostname beaverhabits"
    assert_fcontains "$c" "--cores 2"
    assert_fcontains "$c" "--memory 1024"
    assert_fcontains "$c" "--swap 512"
    assert_fcontains "$c" "--rootfs local:4"
    assert_fcontains "$c" "--net0 name=eth0,bridge=vmbr0,ip=dhcp,firewall=0"
    assert_fcontains "$c" "--unprivileged 1"
    assert_fcontains "$c" "--features nesting=1,keyctl=1"
    assert_fcontains "$c" "--onboot 1"
    assert_fcontains "$c" "--start 1"
    assert_fcontains "$c" "--password ${PASS}"
    assert_fcontains "$c" "local:vztmpl/debian-13-standard_13.6-1_amd64.tar.zst"
    assert_fcontains "$c" "BeaverHabits – https://github.com/daya0576/beaverhabits"

    assert_file "$HS/inner-env.txt"
    assert_fcontains "$HS/inner-env.txt" "APP_DIR=/opt/beaverhabits"
    assert_fcontains "$HS/inner-env.txt" "APP_USER=beaverhabits"
    assert_fcontains "$HS/inner-env.txt" "STATE_DIR=/var/lib/beaverhabits"
    assert_fcontains "$HS/inner-env.txt" "APP_PORT=8080"
    assert_fcontains "$HS/inner-env.txt" "ENV_FILE=/etc/beaverhabits/beaverhabits.env"
    assert_fcontains "$HS/inner-env.txt" "MODERN_DIR=/opt/beaverhabits-modern"
    assert_fcontains "$HS/inner-env.txt" "MODERN_REPO_URL=https://github.com/HatchetMan111/BeaverHabitServer/archive/refs/heads/main.tar.gz"
    assert_fcontains "$HS/inner-env.txt" "UPSTREAM_REF=${LATEST}"
    assert_fcontains "$HS/inner-env.txt" "UPSTREAM_REPO=https://github.com/daya0576/beaverhabits.git"
    assert_fcontains "$HS/inner-env.txt" "PYTHON_VERSION=3.14"
    assert_fcontains "$HS/inner-env.txt" "TZ_IN=Europe/Berlin"
    assert_calls "pct push 200"
}

case_thin_storage() {
    t "thin-storage"
    reset_state
    cat > "$HS/pvesm.txt" <<'P'
local            dir      active     71126168        46854932        20612480            65.88
local-lvm        lvmthin  active     165195776       80000000        85000000            50.00
P
    run_installer --non-interactive
    assert_rc 0
    assert_out "Storage automatisch gewählt: local-lvm"
    assert_fcontains "$HS/pct-create.args" "--rootfs local-lvm:4"

    t "explicit-storage"
    reset_state
    run_installer --non-interactive --storage local-lvm
    assert_rc 0
    assert_fcontains "$HS/pct-create.args" "--rootfs local-lvm:4"
    assert_no_out "Kein Thin-Pool"

    t "invalid-storage"
    reset_state
    run_installer --non-interactive --storage gibt-es-nicht
    assert_rc 1
    assert_out "Storage 'gibt-es-nicht' existiert nicht"
}

case_template_download() {
    t "template-download"
    reset_state
    : > "$HS/templates.txt"
    run_installer --non-interactive
    assert_rc 0
    assert_out "Kein passendes Debian-12/13-Template (amd64) vorhanden"
    assert_calls "pveam update"
    assert_calls "pveam download local debian-13-standard_13.6-1_amd64.tar.zst"
    assert_fcontains "$HS/pct-create.args" "local:vztmpl/debian-13-standard_13.6-1_amd64.tar.zst"
}

case_arm64_template() {
    t "arm64-template"
    reset_state
    echo "aarch64" > "$HS/host_arch_m"
    cat > "$HS/templates.txt" <<'T'
local:vztmpl/debian-13-standard_13.6-1_amd64.tar.zst
local:vztmpl/debian-13-standard_13.6-1_arm64.tar.zst
local:vztmpl/debian-12-standard_12.12-1_arm64.tar.zst
T
    cp "$HS/templates.txt" "$HS/available_templates.txt"
    run_installer --non-interactive
    assert_rc 0
    assert_out "Template-Suffix 'arm64'"
    assert_out "Template: debian-13-standard_13.6-1_arm64.tar.zst"
    assert_fcontains "$HS/pct-create.args" "--rootfs local:4"
    assert_no_fcontains "$HS/pct-create.args" "amd64"
}

case_existing_ct() {
    t "existing-ct"
    reset_state
    echo "250 stopped beaverhabits" > "$HS/ct_list"
    run_installer --non-interactive
    assert_rc 1
    assert_out "Container 250 mit Hostname 'beaverhabits' existiert bereits"
    assert_no_calls "pct create"

    t "force-recreate"
    reset_state
    echo "250 stopped beaverhabits" > "$HS/ct_list"
    run_installer --non-interactive --force
    assert_rc 0
    assert_out "--force: lösche und lege neu an"
    assert_calls "pct stop 250"
    assert_calls "pct destroy 250 --purge"
    assert_fcontains "$HS/pct-create.args" "--hostname beaverhabits"
}

case_id_conflict() {
    t "id-conflict-ct"
    reset_state
    echo "260 running other" > "$HS/ct_list"
    run_installer --non-interactive --id 260
    assert_rc 1
    assert_out "ID 260 ist bereits belegt"
    assert_no_calls "pct create"

    t "id-conflict-vm"
    reset_state
    echo "260 othervm" > "$HS/qm_list"
    run_installer --non-interactive --id 260
    assert_rc 1
    assert_out "ID 260 ist bereits belegt"
    assert_no_calls "pct create"
}

case_static_ip_sshkey() {
    t "static-ip-sshkey-version-port"
    reset_state
    # genug Platz auf 'local' für 8 GB, Thin-Pool bleibt zu voll
    cat > "$HS/pvesm.txt" <<'P'
local            dir      active     71126168        46854932        20612480            65.88
local-lvm        lvmthin  active     165195776       161941419         3254356            98.03
P
    printf 'ssh-ed25519 AAAAMockKey test@mock\n' > "$MK/key.pub"
    run_installer --non-interactive --id 270 --hostname habits \
        --ip 192.168.1.50/24 --gateway 192.168.1.1 --password SecretPW \
        --cores 4 --memory 2048 --rootfs 8 --tz Europe/Berlin \
        --port 8090 --sshkey "$MK/key.pub" --version "$PIN"
    assert_rc 0
    assert_out "Upstream-Version (--version): ${PIN}"
    assert_no_calls "api.github.com"
    assert_out "SSH-Public-Key wird in den Container installiert"
    assert_out "http://192.168.1.50:8090/modern/"
    assert_out "Root-PW:   SecretPW"
    local c="$HS/pct-create.args"
    assert_fcontains "$c" "--hostname habits"
    assert_fcontains "$c" "--cores 4"
    assert_fcontains "$c" "--memory 2048"
    assert_fcontains "$c" "--rootfs local:8"
    assert_fcontains "$c" "--net0 name=eth0,bridge=vmbr0,ip=192.168.1.50/24,gateway=192.168.1.1,firewall=0"
    assert_fcontains "$c" "--ssh-public-keys"
    assert_fcontains "$HS/inner-env.txt" "UPSTREAM_REF=${PIN}"
    assert_fcontains "$HS/inner-env.txt" "APP_PORT=8090"
    assert_fcontains "$HS/inner-env.txt" "TZ_IN=Europe/Berlin"
}

case_release_fallback() {
    t "release-fallback"
    reset_state
    echo "1" > "$HS/release_fail"
    run_installer --non-interactive
    assert_rc 0
    assert_out "GitHub-Release-Abfrage fehlgeschlagen – nutze gepinnte Version ${PIN}"
    assert_fcontains "$HS/inner-env.txt" "UPSTREAM_REF=${PIN}"
}

case_dns_fallback() {
    t "dns-fallback"
    reset_state
    echo "0" > "$HS/dns_ok"
    run_installer --non-interactive
    assert_rc 1
    assert_out "DNS im Container defekt – schreibe Fallback-Nameserver"
    assert_out "DNS im Container weiterhin ohne Funktion"
    assert_calls "no-dns"
}

case_install_failure() {
    t "inner-setup-failure"
    reset_state
    echo "1" > "$HS/inner_fail"
    run_installer --non-interactive
    assert_rc 1
    assert_out "In-Container-Setup fehlgeschlagen"
    assert_out "Container 200 wurde NICHT gelöscht"
    assert_out "pct enter 200"
    assert_calls "journalctl -u beaverhabits"
    assert_calls "tail -n 40 /var/log/beaverhabits-setup.log"
}

case_update() {
    t "update"
    reset_state
    echo "250 running beaverhabits" > "$HS/ct_list"
    run_installer --update --non-interactive
    assert_rc 0
    assert_out "Upstream-Release: ${LATEST}"
    assert_out "Update abgeschlossen"
    assert_out "http://${CT_IP}:8080/modern/"
    assert_no_calls "pct create"
    assert_fcontains "$HS/inner-env.txt" "UPSTREAM_REF=${LATEST}"
    assert_no_out "Container mit Hostname 'beaverhabits' gefunden" # kein Fehler

    t "update-pinned-and-stopped"
    reset_state
    echo "250 stopped beaverhabits" > "$HS/ct_list"
    run_installer --update --non-interactive --version "$PIN"
    assert_rc 0
    assert_out "Container 250 läuft nicht"
    assert_calls "pct start 250"
    assert_fcontains "$HS/inner-env.txt" "UPSTREAM_REF=${PIN}"
    assert_no_calls "api.github.com"

    t "update-missing-ct"
    reset_state
    run_installer --update --non-interactive
    assert_rc 1
    assert_out "Kein Container mit Hostname 'beaverhabits' gefunden"
}

case_status() {
    t "status-running"
    reset_state
    echo "250 running beaverhabits" > "$HS/ct_list"
    run_installer --status
    assert_rc 0
    assert_out "Service:   beaverhabits läuft"
    assert_out "Version:   v0.11.1 (Commit eb32923)"
    assert_out "Daten:     12M (/opt/beaverhabits/.user)"
    assert_out "ModernUI:  aktiv unter /modern/ (HTTP 200)"
    assert_out "ModernUI:  http://${CT_IP}:8080/modern/"
    assert_out "Klassisch: http://${CT_IP}:8080/  (/health HTTP 200)"

    t "status-stopped"
    reset_state
    echo "250 stopped beaverhabits" > "$HS/ct_list"
    run_installer --status
    assert_rc 0
    assert_out "ist nicht gestartet"
    assert_out "Starten:    pct start 250"

    t "status-http-warn"
    reset_state
    echo "250 running beaverhabits" > "$HS/ct_list"
    echo "1" > "$HS/host_http_fail"
    run_installer --status
    assert_rc 0
    assert_out "HTTP-Code 000"

    t "status-no-ct"
    reset_state
    run_installer --status
    assert_rc 0
    assert_out "Kein Container mit Hostname 'beaverhabits' gefunden"
}

case_uninstall() {
    t "uninstall-needs-confirm"
    reset_state
    echo "250 running beaverhabits" > "$HS/ct_list"
    run_installer --uninstall
    assert_rc 1
    assert_out "Keine Bestätigung erhalten"
    assert_no_calls "pct destroy"

    t "uninstall-yes"
    reset_state
    echo "250 running beaverhabits" > "$HS/ct_list"
    run_installer --uninstall --yes
    assert_rc 0
    assert_calls "pct stop 250"
    assert_calls "pct destroy 250 --purge"
    assert_out "Container 250 entfernt"

    t "uninstall-no-ct"
    reset_state
    run_installer --uninstall --yes
    assert_rc 0
    assert_out "nichts zu tun"
    assert_no_calls "pct destroy"
}

case_inner_script_static() {
    t "inner-script-static"
    local inner="$CUR_DIR/setup-inner.sh"
    sed -n "/cat > \"\$TMP_DIR\/setup-inner.sh\" <<'INNEREOF'/,/^INNEREOF$/p" "$SCRIPT" | sed '1d;$d' > "$inner"
    assert_file "$inner"
    if bash -n "$inner" 2>"$CUR_DIR/inner-syntax.err"; then pass "In-Container-Setup: bash -n OK"; else fail "In-Container-Setup: bash -n fehlgeschlagen" "$(cat "$CUR_DIR/inner-syntax.err")"; fi

    assert_fcontains "$inner" "releases/download/\${UV_VER}/\${uv_file}"
    assert_fcontains "$inner" "sha256sum -c"
    assert_fcontains "$inner" "install -m 755 \"\$uv_bin_found\" /usr/local/bin/uv"
    assert_fcontains "$inner" "uv sync --frozen --no-install-project --no-dev --python \${PYTHON_VERSION}"
    assert_fcontains "$inner" "UV_PYTHON_INSTALL_DIR=\"\$STATE_DIR/.python\""
    assert_fcontains "$inner" "useradd --system --user-group --home-dir \"\$STATE_DIR\""
    assert_fcontains "$inner" "git clone --no-checkout \"\$UPSTREAM_REPO\" \"\$APP_DIR\""
    assert_fcontains "$inner" "git_app() { git -c safe.directory=\"\$APP_DIR\" -C \"\$APP_DIR\" \"\$@\"; }"
    assert_fcontains "$inner" "git_app clean -fd"
    assert_no_fcontains "$inner" "clean -fdx"
    assert_fcontains "$inner" "beaverhabits/main.py"
    assert_fcontains "$inner" "beaverhabits/configs.py"
    assert_fcontains "$inner" "HABITS_STORAGE=USER_DISK"
    assert_fcontains "$inner" "NICEGUI_STORAGE_PATH=\${APP_DIR}/.user/.nicegui"
    assert_fcontains "$inner" "NICEGUI_STORAGE_SECRET=\$(gen_secret)"
    assert_fcontains "$inner" "JWT_SECRET=\$(gen_secret)"
    assert_fcontains "$inner" "RESET_PASSWORD_TOKEN_SECRET=\$(gen_secret)"
    assert_fcontains "$inner" "if [[ ! -f \"\$ENV_FILE\" ]]; then"
    assert_fcontains "$inner" "chmod 600 \"\$ENV_FILE\""
    assert_fcontains "$inner" "mkdir -p \"\$APP_DIR/.user\" \"\$APP_DIR/.user/.nicegui\""
    assert_fcontains "$inner" ": \"\${MODERN_DIR:?MODERN_DIR fehlt (env)}\""
    assert_fcontains "$inner" "curl -fsSL --retry 3 --max-time 90 \"\$MODERN_REPO_URL\""
    assert_fcontains "$inner" "--wildcards --strip-components=1 '*/modern/*'"
    assert_fcontains "$inner" "modern_app.py"
    assert_fcontains "$inner" "APP_MODULE=\"modern_app:app\""
    assert_fcontains "$inner" "Environment=PYTHONPATH=\${MODERN_DIR}"
    assert_fcontains "$inner" "ExecStart=\${APP_DIR}/.venv/bin/gunicorn \${APP_MODULE} --bind 0.0.0.0:\${APP_PORT}"
    assert_fcontains "$inner" "http://127.0.0.1:\${APP_PORT}/modern/"
    assert_fcontains "$inner" "MODERN_READY=0"
    assert_fcontains "$inner" "APP_MODULE=\"beaverhabits.main:app\""
    assert_fcontains "$inner" "User=\${APP_USER}"
    assert_fcontains "$inner" "Group=\${APP_USER}"
    assert_fcontains "$inner" "WorkingDirectory=\${APP_DIR}"
    assert_fcontains "$inner" "Environment=HOME=\${STATE_DIR}"
    assert_fcontains "$inner" "EnvironmentFile=\${ENV_FILE}"
    assert_fcontains "$inner" "uvicorn_worker.UvicornWorker"
    assert_fcontains "$inner" "Restart=always"
    assert_fcontains "$inner" "NoNewPrivileges=true"
    assert_fcontains "$inner" "systemctl enable \"\$SERVICE_NAME\""
    assert_fcontains "$inner" "systemctl restart \"\$SERVICE_NAME\""
    assert_fcontains "$inner" "systemctl stop \"\$SERVICE_NAME\""
    assert_fcontains "$inner" "http://127.0.0.1:\${APP_PORT}/health"
    assert_fcontains "$inner" "http_code\" == \"200\""
    assert_fcontains "$inner" "habits.db"
    assert_fcontains "$inner" "systemd-Unit"
    assert_no_fcontains "$inner" "docker"
    assert_no_fcontains "$inner" "User=root"
    assert_no_fcontains "$inner" "uvicorn beaverhabits.main:app --reload"
    assert_no_fcontains "$inner" ".venv/bin/uvicorn beaverhabits.main:app"
}

# ── Run ────────────────────────────────────────────────────────────────────
case_help
case_unknown_option
case_arg_validation
case_fresh_install
case_thin_storage
case_template_download
case_arm64_template
case_existing_ct
case_id_conflict
case_static_ip_sshkey
case_release_fallback
case_dns_fallback
case_install_failure
case_update
case_status
case_uninstall
case_inner_script_static

echo ""
echo "════════════════════════════════════════════"
if ((FAILED == 0)); then
    echo "✅ Harness: ${PASSED}/${PASSED} Assertions grün"
    exit 0
else
    echo "❌ Harness: ${PASSED} grün, ${FAILED} rot (von $((PASSED + FAILED)))"
    exit 1
fi
