#!/usr/bin/env bash
# =============================================================================
#  Healthy Angel — self-extracting installer v2.2.0 (heredoc edition)
#
#  Every application file is embedded below as plain text in the form
#        cat > "path/to/file" <<'HA_EOF'
#        ...file contents...
#        HA_EOF
#  grouped into one shell function per module (write_config, write_core, …),
#  so the whole package can be read and audited before it is run.
#  (The four logo images are binary and are embedded as base64 text.)
#
#  Layout created:
#    <base>/healthyangel/        code — manage.py, passenger_wsgi.py, apps      (750 / 640)
#    <base>/healthyangel_data/   PRIVATE — .env, SQLite DB, logs, uploads,
#                                outgoing mail, backups, code manifest          (700 / 600)
#
#  Usage (cPanel Terminal or SSH):
#      bash healthyangel-installer.sh              guided install
#      bash healthyangel-installer.sh --help       all options
#      bash healthyangel-installer.sh --verify     re-run all checks
# =============================================================================
set -Eeuo pipefail
umask 027

INSTALLER_VERSION="2.2.0"
APP_NAME="Healthy Angel"
FILE_COUNT=138

# ---------------------------------------------------------------- defaults
BASE_DIR="${HA_BASE_DIR:-$HOME}"
PYTHON_BIN="${HA_PYTHON:-}"
DOMAIN="${HA_DOMAIN:-}"
DB_ENGINE="${HA_DB_ENGINE:-}"
DB_NAME="${HA_DB_NAME:-}"
DB_USER="${HA_DB_USER:-}"
DB_PASSWORD="${HA_DB_PASSWORD:-}"
DB_HOST="${HA_DB_HOST:-localhost}"
DB_PORT="${HA_DB_PORT:-}"
ADMIN_EMAIL="${HA_ADMIN_EMAIL:-}"
ADMIN_PASSWORD="${HA_ADMIN_PASSWORD:-}"
GATEWAY="${HA_PAYMENT_GATEWAY:-dummy}"
ALLOW_TEST_PAYMENTS=0
SAMPLE=0
DEMO_PASSWORD="${HA_DEMO_PASSWORD:-}"
NONINTERACTIVE=0
MODE="install"            # install | verify | extract
EXTRACT_DIR=""
CPANEL_APP=0
CREATE_DB=""              # "" = ask (cPanel only), 1 = create automatically, 0 = use existing
HA_MYSQL_ADMIN_USER="${HA_MYSQL_ADMIN_USER:-}"     # VPS only: MySQL admin account used to create the app database + user
HERO_IMAGE="${HA_HERO_IMAGE:-}"                    # optional homepage hero photo (.jpg/.png/.webp, max 3 MB)
DB_REUSED=0
CPANEL_PY_VERSION="${HA_CPANEL_PY_VERSION:-}"
SKIP_TESTS=0
RECONFIGURE=0
ASSUME_YES=0

# ---------------------------------------------------------------- output helpers
if [[ -t 1 ]]; then C_G=$'\e[32m'; C_Y=$'\e[33m'; C_R=$'\e[31m'; C_B=$'\e[1;34m'; C_0=$'\e[0m'; else C_G=; C_Y=; C_R=; C_B=; C_0=; fi
LOG_FILE="$(mktemp "${TMPDIR:-/tmp}/healthyangel-install-XXXXXX")"   # private (mode 600); moved to the data folder later
log()  { printf '%s\n' "$*" | tee -a "$LOG_FILE" >&2; }
step() { log ""; log "${C_B}==> $*${C_0}"; }
ok()   { log "  ${C_G}✔${C_0} $*"; }
warn() { log "  ${C_Y}!${C_0} $*"; }
die()  { log "  ${C_R}✘ $*${C_0}"; log "  Full log: $LOG_FILE"; exit 1; }
run()  { echo "+ $*" >>"$LOG_FILE"; "$@" >>"$LOG_FILE" 2>&1; }
trap 'rc=$?; log "${C_R}✘ Failed at line $LINENO (exit $rc). See $LOG_FILE${C_0}"; exit $rc' ERR

usage() {
  cat <<EOF
$APP_NAME installer v$INSTALLER_VERSION  ($FILE_COUNT embedded files)

Usage: bash $(basename "$0") [options]

Location
  --base PATH             Parent folder (default: \$HOME). Creates PATH/healthyangel (code)
                          and PATH/healthyangel_data (private data). Must be outside public_html.
  --python PATH           Python interpreter (default: newest python3 >= 3.8; an active
                          virtualenv such as cPanel's is used automatically)
  --cpanel-app            Also create the cPanel "Python App" via cloudlinux-selector (needs --domain)
  --cpanel-python VER     Python version for --cpanel-app, e.g. 3.11

Site settings (asked interactively if missing)
  --domain NAME           Public domain, e.g. healthyangel.in (omit for a local/test install)
  --db mysql|sqlite       Database engine (cPanel: mysql)
  --create-db             cPanel: create a new MySQL database + user with a strong random
                          password automatically (default when no --db-name is given)
  --existing-db           Use a database you already created (asks for name, user, password)
  --db-admin-user USER    VPS / dedicated server (no cPanel): MySQL admin account used to create the database
                          'healthyangel' and user 'ha_app'. Admin password: HA_MYSQL_ADMIN_PASSWORD or prompt.
                          The created credentials are saved in healthyangel_data/.db-credentials and reused
                          on every later run, so no second database is ever created.
  --hero-image FILE       Homepage hero photo (.jpg/.png/.webp, max 3 MB). Remembered in healthyangel_data/branding.
  --db-name NAME  --db-user USER  --db-host HOST  --db-port PORT
                          Database password: environment variable HA_DB_PASSWORD
  --admin-email EMAIL     Create this admin account. Password: HA_ADMIN_PASSWORD or prompt
  --gateway dummy|razorpay  Payment gateway (default: dummy = simulated)
  --allow-test-payments   Let a LIVE site accept simulated payments (staging only — anyone
                          could confirm bookings without paying)
  --sample                Load sample providers and time slots (demo / staging only)
  --demo-password PW      With --sample, create demo logins with this password

Modes
  --verify                Run the verification and security checks on an existing install
  --extract-only DIR      Only write the application files into DIR/healthyangel and exit
  --reconfigure           Rewrite healthyangel_data/.env (the old one is backed up)
  --skip-tests            Skip the automated test suite
  --non-interactive       Never prompt; fail if a required value is missing
  -y, --yes               Answer yes to confirmations
  -h, --help              Show this help

Example (non-interactive, cPanel MySQL):
  HA_DB_PASSWORD='…' HA_ADMIN_PASSWORD='…' bash $(basename "$0") --domain healthyangel.in \\
      --db mysql --db-name cpuser_ha --db-user cpuser_ha --admin-email admin@healthyangel.in -y
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --base) BASE_DIR="$2"; shift 2 ;;
    --python) PYTHON_BIN="$2"; shift 2 ;;
    --cpanel-app) CPANEL_APP=1; shift ;;
    --cpanel-python) CPANEL_PY_VERSION="$2"; shift 2 ;;
    --domain) DOMAIN="$2"; shift 2 ;;
    --db) DB_ENGINE="$2"; shift 2 ;;
    --db-name) DB_NAME="$2"; shift 2 ;;
    --db-user) DB_USER="$2"; shift 2 ;;
    --db-host) DB_HOST="$2"; shift 2 ;;
    --db-port) DB_PORT="$2"; shift 2 ;;
    --create-db) CREATE_DB=1; shift ;;
    --existing-db) CREATE_DB=0; shift ;;
    --db-admin-user) HA_MYSQL_ADMIN_USER="$2"; shift 2 ;;
    --hero-image) HERO_IMAGE="$2"; shift 2 ;;
    --admin-email) ADMIN_EMAIL="$2"; shift 2 ;;
    --gateway) GATEWAY="$2"; shift 2 ;;
    --allow-test-payments) ALLOW_TEST_PAYMENTS=1; shift ;;
    --sample) SAMPLE=1; shift ;;
    --demo-password) DEMO_PASSWORD="$2"; shift 2 ;;
    --verify) MODE="verify"; shift ;;
    --extract-only) MODE="extract"; EXTRACT_DIR="$2"; shift 2 ;;
    --reconfigure) RECONFIGURE=1; shift ;;
    --skip-tests) SKIP_TESTS=1; shift ;;
    --non-interactive) NONINTERACTIVE=1; shift ;;
    -y|--yes) ASSUME_YES=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage; die "Unknown option: $1" ;;
  esac
done
[[ -t 0 ]] || NONINTERACTIVE=1
BASE_DIR="$(cd "$(dirname "$BASE_DIR")" 2>/dev/null && pwd)/$(basename "$BASE_DIR")" || die "Invalid --base"
BASE_DIR="${BASE_DIR%/}"
APP_DIR="$BASE_DIR/healthyangel"
DATA_DIR="$BASE_DIR/healthyangel_data"
ENV_FILE="$DATA_DIR/.env"
DOMAIN="${DOMAIN#http://}"; DOMAIN="${DOMAIN#https://}"; DOMAIN="${DOMAIN%%/*}"
case "$DOMAIN" in ""|[A-Za-z0-9]*) ;; *) die "Invalid domain: $DOMAIN" ;; esac
[[ "$DOMAIN" =~ ^[A-Za-z0-9.-]*$ ]] || die "Invalid domain: $DOMAIN"

ask() { # ask VAR "Question" "default" [secret]
  local __var="$1" q="$2" def="${3:-}" secret="${4:-}" ans=""
  if [[ -n "${!__var:-}" ]]; then return; fi
  if [[ $NONINTERACTIVE -eq 1 ]]; then printf -v "$__var" '%s' "$def"; return; fi
  if [[ -n "$secret" ]]; then read -r -s -p "  $q: " ans; echo >&2; else read -r -p "  $q${def:+ [$def]}: " ans; fi
  printf -v "$__var" '%s' "${ans:-$def}"
}
ask_required() { # ask_required VAR "Question" [secret] — keeps asking until non-empty
  local __var="$1"
  ask "$@"
  while [[ -z "${!__var:-}" && $NONINTERACTIVE -eq 0 ]]; do
    warn "This value is required."
    ask "$@"
  done
}
uapi_call() { # uapi_call Module function key=value… → prints JSON; returns 1 on cPanel error (message on stderr)
  local out
  out="$(uapi --output=json "$@" 2>&1)" || { echo "$out" >&2; return 1; }
  printf '%s' "$out" | "$VENV_PY" -c '
import json, sys
try:
    r = json.load(sys.stdin)["result"]
except Exception as e:
    sys.stderr.write("unexpected uapi output\n"); sys.exit(1)
if not r.get("status"):
    sys.stderr.write("; ".join(r.get("errors") or ["unknown cPanel error"]) + "\n"); sys.exit(1)
print(json.dumps(r.get("data")))'
}
# ---------------------------------------------------------------- MySQL provisioning
# Built-in version of ha-mysql-setup.sh. Creates (or reuses) a dedicated database + user and remembers
# them in $DATA_DIR/.db-credentials (mode 600, same format as ha-mysql-setup.sh), so re-running the
# installer — including with --reconfigure — never creates a second database or orphans the first.
db_login_test() { # db_login_test NAME USER PASS HOST PORT → exit 0 if the login works; error text on stdout if not
  HA_T_NAME="$1" HA_T_USER="$2" HA_T_PASS="$3" HA_T_HOST="$4" HA_T_PORT="${5:-3306}" "$VENV_PY" - 2>&1 <<'PY'
import os, pymysql
try:
    pymysql.connect(host=os.environ["HA_T_HOST"], port=int(os.environ["HA_T_PORT"]), user=os.environ["HA_T_USER"],
                    password=os.environ["HA_T_PASS"], database=os.environ["HA_T_NAME"], connect_timeout=10).close()
except Exception as e:
    print(str(e)); raise SystemExit(1)
PY
}
gen_db_password() { # 28 random letters and digits (no shell/URL-special characters, so it is safe in every tool)
  "$VENV_PY" -c '
import secrets, string
a = string.ascii_letters + string.digits
while True:
    p = "".join(secrets.choice(a) for _ in range(28))
    if any(c.islower() for c in p) and any(c.isupper() for c in p) and any(c.isdigit() for c in p):
        print(p); break'
}
uapi_try() { # uapi_try Module function key=value… → returns 0/1; sets UAPI_OUT (data) and UAPI_ERR (message)
  local ef; ef="$(mktemp)"
  if UAPI_OUT="$(uapi_call "$@" 2>"$ef")"; then UAPI_ERR=""; rm -f "$ef"; return 0; fi
  UAPI_ERR="$(tr '\n' ' ' <"$ef")"; rm -f "$ef"; return 1
}
db_state_save() { # db_state_save NAME USER PASS HOST
  ( umask 077; printf 'S_NAME=%q\nS_USER=%q\nS_PASS=%q\nS_HOST=%q\n' "$1" "$2" "$3" "$4" >"$DATA_DIR/.db-credentials" )
  chmod 600 "$DATA_DIR/.db-credentials"
}
provision_via_cpanel() { # provision_via_cpanel PREFIX PASSWORD → sets DB_NAME / DB_USER / DB_PASSWORD / DB_HOST
  local pfx="$1" pw="$2" dbs users n name user
  uapi_try Mysql list_databases || { warn "cPanel: could not list databases: $UAPI_ERR"; return 1; }; dbs="$UAPI_OUT"
  uapi_try Mysql list_users || { warn "cPanel: could not list database users: $UAPI_ERR"; return 1; }; users="$UAPI_OUT"
  name="${pfx}_healthyangel"; n=2
  while printf '%s' "$dbs" | grep -q "\"$name\""; do name="${pfx}_healthyangel$n"; n=$((n + 1)); done
  user="${pfx}_ha"; n=2
  while printf '%s' "$users" | grep -q "\"$user\""; do user="${pfx}_ha$n"; n=$((n + 1)); done
  uapi_try Mysql create_database "name=$name" || { warn "Could not create database $name: $UAPI_ERR"; return 1; }
  ok "Created database $name"
  if ! uapi_try Mysql create_user "name=$user" "password=$pw"; then
    warn "Could not create user $user: $UAPI_ERR"
    uapi_try Mysql delete_database "name=$name" || true
    return 1
  fi
  ok "Created database user $user (random 28-character password)"
  if ! uapi_try Mysql set_privileges_on_database "user=$user" "database=$name" "privileges=ALL PRIVILEGES" \
     && ! uapi_try Mysql set_privileges_on_database "user=$user" "database=$name" "privileges=ALL"; then
    warn "Could not grant privileges: $UAPI_ERR"
    uapi_try Mysql delete_user "name=$user" || true
    uapi_try Mysql delete_database "name=$name" || true
    return 1
  fi
  ok "Granted $user full access to $name"
  DB_NAME="$name"; DB_USER="$user"; DB_PASSWORD="$pw"; DB_HOST="localhost"
}
provision_via_admin() { # provision_via_admin PASSWORD → VPS / dedicated server: uses HA_MYSQL_ADMIN_USER (+ HA_MYSQL_ADMIN_PASSWORD)
  local pw="$1" name=healthyangel user=ha_app apw="${HA_MYSQL_ADMIN_PASSWORD:-}" scope=localhost err
  if [[ -z "$apw" && $NONINTERACTIVE -eq 0 ]]; then ask apw "MySQL admin password for $HA_MYSQL_ADMIN_USER (empty if none)" "" secret; fi
  case "$DB_HOST" in localhost|127.0.0.1|::1) scope=localhost ;; *) scope='%' ;; esac
  if ! err="$(HA_A_USER="$HA_MYSQL_ADMIN_USER" HA_A_PASS="$apw" HA_A_HOST="$DB_HOST" HA_A_PORT="$DB_PORT" \
              HA_N="$name" HA_U="$user" HA_P="$pw" HA_S="$scope" "$VENV_PY" - 2>&1 <<'PY'
import os, pymysql
e = os.environ
try:
    c = pymysql.connect(host=e["HA_A_HOST"], port=int(e["HA_A_PORT"]), user=e["HA_A_USER"], password=e["HA_A_PASS"],
                        connect_timeout=10, autocommit=True)
    cur = c.cursor()
    cur.execute("CREATE DATABASE IF NOT EXISTS `%s` CHARACTER SET utf8mb4" % e["HA_N"])
    cur.execute("CREATE USER IF NOT EXISTS %s@%s IDENTIFIED BY %s", (e["HA_U"], e["HA_S"], e["HA_P"]))
    cur.execute("ALTER USER %s@%s IDENTIFIED BY %s", (e["HA_U"], e["HA_S"], e["HA_P"]))
    cur.execute("GRANT ALL PRIVILEGES ON `%s`.* TO %%s@%%s" % e["HA_N"], (e["HA_U"], e["HA_S"]))
    cur.execute("FLUSH PRIVILEGES")
    c.close()
except Exception as ex:
    print(str(ex)); raise SystemExit(1)
PY
)"; then warn "MySQL admin login or SQL failed: ${err##*$'\n'}"; return 1; fi
  ok "Created database $name and user $user (random 28-character password)"
  DB_NAME="$name"; DB_USER="$user"; DB_PASSWORD="$pw"
}
provision_mysql() { # provision_mysql ACCOUNT → sets DB_NAME / DB_USER / DB_PASSWORD / DB_HOST; DB_REUSED=1 when saved ones still work
  local acct="$1" pfx="${1:0:8}" state="$DATA_DIR/.db-credentials" pw i
  local S_NAME="" S_USER="" S_PASS="" S_HOST=""
  if [[ -f "$state" ]]; then
    # shellcheck disable=SC1090
    . "$state"
    if [[ -n "$S_NAME" && -n "$S_USER" && -n "$S_PASS" ]] \
       && db_login_test "$S_NAME" "$S_USER" "$S_PASS" "${S_HOST:-$DB_HOST}" "$DB_PORT" >/dev/null; then
      DB_NAME="$S_NAME"; DB_USER="$S_USER"; DB_PASSWORD="$S_PASS"; DB_HOST="${S_HOST:-$DB_HOST}"; DB_REUSED=1
      ok "Reusing database $DB_NAME (user $DB_USER) — the credentials saved by an earlier run still work"
      return 0
    fi
    warn "The database credentials saved in $state no longer work; creating new ones"
  fi
  pw="$(gen_db_password)"
  if command -v uapi >/dev/null 2>&1; then
    provision_via_cpanel "$pfx" "$pw" || return 1
  elif [[ -n "${HA_MYSQL_ADMIN_USER:-}" ]]; then
    provision_via_admin "$pw" || return 1
  else
    warn "No cPanel 'uapi' found. On a VPS set HA_MYSQL_ADMIN_USER (and HA_MYSQL_ADMIN_PASSWORD) first."
    return 1
  fi
  for i in 1 2 3; do db_login_test "$DB_NAME" "$DB_USER" "$DB_PASSWORD" "$DB_HOST" "$DB_PORT" >/dev/null && break; sleep 2; done
  if ! db_login_test "$DB_NAME" "$DB_USER" "$DB_PASSWORD" "$DB_HOST" "$DB_PORT" >/dev/null; then
    warn "The database and user were created, but the login test failed."
    DB_NAME=""; DB_USER=""; DB_PASSWORD=""
    return 1
  fi
  db_state_save "$DB_NAME" "$DB_USER" "$DB_PASSWORD" "$DB_HOST"
  ok "Database login works; credentials saved privately in $state (mode 600)"
}
# ---------------------------------------------------------------- optional hero photo
sha256_of() { if command -v sha256sum >/dev/null; then sha256sum "$1" | awk '{print $1}'; else shasum -a 256 "$1" | awk '{print $1}'; fi; }
apply_hero_image() { # Uses --hero-image FILE (remembered in the data folder) or an earlier saved one; keeps the SHA-256 manifest accurate
  local src="$HERO_IMAGE" ext keep="" f size h
  mkdir -p "$DATA_DIR/branding"; chmod 700 "$DATA_DIR/branding"
  if [[ -n "$src" ]]; then
    [[ -f "$src" ]] || { warn "Hero image not found: $src (skipped)"; return 0; }
    ext="$(printf '%s' "${src##*.}" | tr 'A-Z' 'a-z')"
    case "$ext" in jpg|jpeg|png|webp) ;; *) warn "Hero image must be .jpg, .png or .webp (skipped)"; return 0 ;; esac
    size="$(wc -c <"$src" | tr -d ' ')"
    [[ "$size" -le 3145728 ]] || { warn "Hero image is larger than 3 MB — please shrink it (skipped)"; return 0; }
    rm -f "$DATA_DIR"/branding/hero.*; cp "$src" "$DATA_DIR/branding/hero.$ext"; chmod 600 "$DATA_DIR/branding/hero.$ext"
  fi
  for f in "$DATA_DIR"/branding/hero.jpg "$DATA_DIR"/branding/hero.jpeg "$DATA_DIR"/branding/hero.png "$DATA_DIR"/branding/hero.webp; do
    [[ -f "$f" ]] && { keep="$f"; break; }
  done
  [[ -n "$keep" ]] || return 0
  ext="${keep##*.}"
  cp "$keep" "$STAGE/static/img/hero.$ext"
  sed -i.bak "s|class=\"hero-photo baked\" src=\"{% static 'img/hero-default.jpg' %}\"|class=\"hero-photo\" src=\"{% static 'img/hero.$ext' %}\"|" "$STAGE/templates/core/home.html" \
    && rm -f "$STAGE/templates/core/home.html.bak"
  h="$(sha256_of "$STAGE/templates/core/home.html")"
  sed -i.bak "s|^[0-9a-f]\{64\}  templates/core/home.html\$|$h  templates/core/home.html|" "$STAGE/.manifest.sha256" && rm -f "$STAGE/.manifest.sha256.bak"
  printf '%s  static/img/hero.%s\n' "$(sha256_of "$STAGE/static/img/hero.$ext")" "$ext" >>"$STAGE/.manifest.sha256"
  ok "Homepage hero photo applied ($(basename "$keep"))"
}
app_venv_root() { echo "$HOME/virtualenv/${APP_DIR#"$HOME"/}"; }
venv_is_ours() { # true if the given virtualenv belongs to this app (cPanel app venv for healthyangel, or the local venv)
  local v="${1%/}"
  [[ "$v" == "$(app_venv_root)"/* || "$v" == "$APP_DIR/venv" ]]
}
confirm_default_yes() { # always asks when interactive, even with -y
  [[ $NONINTERACTIVE -eq 1 ]] && return 0
  local a; read -r -p "  $1 [Y/n]: " a; [[ -z "$a" || "$a" =~ ^[Yy] ]]
}
DB_CREATED=0
confirm() {
  [[ $ASSUME_YES -eq 1 ]] && return 0
  [[ $NONINTERACTIVE -eq 1 ]] && return 1
  local a; read -r -p "  $1 [Y/n]: " a; [[ -z "$a" || "$a" =~ ^[Yy] ]]
}
sha256_check() { if command -v sha256sum >/dev/null; then sha256sum --quiet -c "$@"; else shasum -a 256 -c "$@" | grep -v ': OK$' || true; fi; }
in_web_root() { case "/$1/" in */public_html/*|*/htdocs/*|*/httpdocs/*) return 0 ;; esac; return 1; }

# =============================================================================
#  EMBEDDED APPLICATION FILES
#  Each function writes one module into "$STAGE" (the code folder being built).
# =============================================================================
write_project_root() {
  cat > "$STAGE/.env.example" <<'HA_EOF'
# Copy to ../healthyangel_data/.env (the private data folder, NOT next to manage.py), then: chmod 600 .env
# The installer writes this file for you.
DEBUG=False
SECRET_KEY=change-me-to-a-long-random-string
ALLOWED_HOSTS=healthyangel.example.com,www.healthyangel.example.com
CSRF_TRUSTED_ORIGINS=https://healthyangel.example.com,https://www.healthyangel.example.com
SITE_URL=https://healthyangel.example.com

# Database: sqlite (testing) or mysql (cPanel MySQL Databases)
DB_ENGINE=mysql
DB_NAME=cpaneluser_healthyangel
DB_USER=cpaneluser_ha
DB_PASSWORD=your-db-password
DB_HOST=localhost
DB_PORT=3306

# Static/media files. WhiteNoise serves /static/ from STATIC_ROOT.
# Put MEDIA_ROOT inside public_html so Apache serves uploaded photos directly.
STATIC_ROOT=/home/cpaneluser/healthyangel/staticfiles
# MEDIA_ROOT defaults to healthyangel_data/media (private). Provider photos are served via /media/providers/ only.

# Private admin address (keep it secret), e.g. ha-admin-7f3k2/
ADMIN_URL=admin/

# Payments: "dummy" (simulated, for testing) or "razorpay" (live)
PAYMENT_GATEWAY=dummy
# On a live site simulated payments are refused unless this is True (testing only!)
ALLOW_TEST_PAYMENTS=False
RAZORPAY_KEY_ID=
RAZORPAY_KEY_SECRET=
RAZORPAY_WEBHOOK_SECRET=

# Fees (INR). Confirm GST treatment with your chartered accountant.
PLATFORM_FEE=25
PLATFORM_FEE_TAX_RATE=0.18
DEFAULT_COMMISSION_PERCENT=5
SLOT_HOLD_MINUTES=15

# Email (cPanel → Email Accounts gives SMTP settings)
EMAIL_BACKEND=django.core.mail.backends.smtp.EmailBackend
EMAIL_HOST=mail.healthyangel.example.com
EMAIL_PORT=587
EMAIL_HOST_USER=no-reply@healthyangel.example.com
EMAIL_HOST_PASSWORD=
EMAIL_USE_TLS=True
DEFAULT_FROM_EMAIL=Healthy Angel <no-reply@healthyangel.example.com>
CARE_TEAM_EMAILS=careteam@healthyangel.example.com

EMERGENCY_NUMBERS=108 (ambulance) or 112
SECURE_SSL_REDIRECT=True
SECURE_HSTS_SECONDS=2592000
SESSION_COOKIE_AGE=28800
LOGIN_MAX_FAILURES=5
LOGIN_LOCKOUT_MINUTES=15
HA_EOF
  cat > "$STAGE/.gitignore" <<'HA_EOF'
.env
*.sqlite3
__pycache__/
*.pyc
staticfiles/
media/
*.log
tmp/
HA_EOF
  cat > "$STAGE/README.md" <<'HA_EOF'
# Healthy Angel — Django platform

Healthy Angel lets families find, book and pay for healthcare services in Kerala. It also runs
**Care for Parents**, a monthly care service for parents whose children live abroad.

The platform follows the *Consumer Journey: Online Booking & Payments* document:
Discover → Compare → Select → Book → Pay → Confirm → Receive Service → Review.

## What's included

| Area | Features |
|---|---|
| **Consumers** | Search with filters (location, category, verified, home visit, online, language, price, wheelchair access, availability). Provider profiles with published prices. Family profiles (book for self, father, mother…). Slot picker with double-booking protection. Review screen showing every fee and the cancellation policy. Secure payment, confirmation, reminders, cancel / reschedule / refund tracking, verified reviews, enquiries, saved providers. **My Healthcare** dashboard. |
| **Providers** | Self-registration and profile, services and prices, availability calendar (bulk slot generator, block/unblock), accept / decline requests, mark in progress / completed / no-show, settlement report (commission and amount payable), reply to reviews and enquiries. |
| **Care for Parents** | Watch / Care / Care+ plans, onboarding with an emergency protocol (preferred hospital, ambulance, local contact, pre-authorised deposit), monthly payment, visit reports with vitals emailed to the family, **Emergency alert** button. A **care team console** where staff respond to alerts, send updates and log visits. |
| **Admin** (`/admin/`) | Verify providers, mark sponsored listings, manage categories and plans, view bookings with full history, payments, refunds, settlements. |
| **Payments** | Razorpay (UPI, cards including international cards, net banking, wallets). Signatures are checked on the server, webhooks are supported, refunds go through the gateway, and duplicate payments are detected. A **test gateway** lets you run the full flow without real money. |

Booking statuses: Created → Payment pending → Paid (awaiting provider) → Confirmed → In progress → Completed.
Other outcomes: Cancelled, Rescheduled, Refund pending, Refunded, Provider declined, No-show, Expired.

---

## Run it on your computer

```bash
python3 -m venv venv && source venv/bin/activate      # Windows: venv\Scripts\activate
pip install -r requirements.txt
mkdir -m 700 ../healthyangel_data && cp .env.example ../healthyangel_data/.env   # set DEBUG=True, DB_ENGINE=sqlite
python manage.py createcachetable
python manage.py migrate
python manage.py seed_demo --sample --demo-password "Demo@12345"
python manage.py createsuperuser
python manage.py runserver
```

Open http://127.0.0.1:8000. Demo accounts (password `Demo@12345`):

- `family@demo.healthyangel.local`: a daughter abroad with her mother in Thiruvalla
- `provider1@demo.healthyangel.local`: Physio Centre A's dashboard (`provider2`–`provider4` own the other sample providers)
- `careteam@demo.healthyangel.local`: care team console

Run the tests with `python manage.py test`.

---

## Folder layout and data security

```
~/healthyangel/          code (manage.py, passenger_wsgi.py, apps, templates, static)   dirs 750, files 640
~/healthyangel_data/     PRIVATE — mode 700                                              files 600
    .env                 secrets: SECRET_KEY, database & Razorpay keys, admin URL
    db.sqlite3           (only if you use SQLite)
    media/               uploads (provider photos are the only files served, via /media/providers/)
    logs/                application log (phone numbers masked, no message contents)
    outbox/              emails saved here until SMTP is configured
    backups/             automatic backups taken before each upgrade
```

Both folders sit **outside `public_html`**, so Apache can never serve them. Settings are read only from
`healthyangel_data/.env` (or from the `HA_DATA_DIR` environment variable, if you set it).

Built-in protections:
- **Accounts:** login lock after 5 failed attempts (per account and IP, shared across all server processes); passwords of at least 10 characters; 8-hour sessions; secure, HttpOnly, SameSite cookies.
- **Abuse limits:** rate limits on sign-up, password reset, enquiries and emergency alerts.
- **Browser protection:** Content-Security-Policy with no inline scripts, HSTS, X-Frame-Options DENY, nosniff, a strict Referrer-Policy, and no caching of signed-in pages.
- **Admin and payments:** a private admin address (`ADMIN_URL`). Simulated payments are refused on a live site unless explicitly enabled. Payment signatures are verified on the server and webhooks are HMAC-checked.
- **Data access:** patients, bookings and payments are always looked up by owner. Providers only see their own bookings. Open redirects are blocked.
- **Logs:** personal data is masked in logs.
- **Monitoring:** `manage.py check --deploy` includes Healthy Angel's own checks (data-folder permissions, `.env` location, payment mode and admin URL).

## Fastest: the self-extracting installer

Upload `healthyangel-installer.sh` to your home folder, open cPanel → **Terminal**, and run:

```bash
bash healthyangel-installer.sh            # guided: asks for domain, database, admin
bash healthyangel-installer.sh --help     # every option (non-interactive installs, --cpanel-app, --sample …)
bash healthyangel-installer.sh --verify   # re-run the checks at any time
```

It unpacks the app, sets up the Python environment, writes `.env`, migrates the database, collects
static files, loads categories and care plans, creates the admin account, and then verifies everything.
Running it again upgrades in place: it takes a backup first and keeps your `.env`, database and uploads.
The manual steps below describe the same process.

## Deploy on cPanel manually (Setup Python App / Passenger)

Your host must offer **"Setup Python App"** in cPanel (CloudLinux + Passenger). Most Indian and international cPanel hosts do. Python 3.10 or newer is recommended. With Python 3.8–3.9, pip installs Django 4.2 LTS automatically, which also works.

### 1. Create the database
cPanel → **MySQL® Databases**:
1. Create a database, e.g. `cpaneluser_healthyangel`.
2. Create a user with a strong password.
3. Add the user to the database with **ALL PRIVILEGES**.

### 2. Upload the code
Upload this folder (or the zip, then **Extract**) to `/home/cpaneluser/healthyangel`, **outside** `public_html`.

### 3. Create the Python app
cPanel → **Setup Python App** → **Create Application**:
- **Python version:** the newest offered (3.10+)
- **Application root:** `healthyangel`
- **Application URL:** your domain (or a subdomain such as `app.yourdomain.com`)
- **Application startup file:** `passenger_wsgi.py`
- **Application entry point:** `application`

Click **Create**. At the top, cPanel shows a command like
`source /home/cpaneluser/virtualenv/healthyangel/3.11/bin/activate && cd /home/cpaneluser/healthyangel`. Copy it.

### 4. Configure the environment
In cPanel → **Terminal** (or SSH), paste the command from step 3, then run:

```bash
pip install -r requirements.txt
mkdir -m 700 ~/healthyangel_data
cp .env.example ~/healthyangel_data/.env && chmod 600 ~/healthyangel_data/.env
nano ~/healthyangel_data/.env
```

In `healthyangel_data/.env`, set at least:
- `SECRET_KEY`: generate one with `python -c "import secrets; print(secrets.token_urlsafe(50))"`
- `DEBUG`, `ALLOWED_HOSTS`, `CSRF_TRUSTED_ORIGINS`, `SITE_URL`
- `DB_*`: your MySQL details
- `STATIC_ROOT`, `MEDIA_ROOT`
- the email settings

You can also enter these variables in the Python App screen instead of using `.env`.

### 5. Set up the database and files
```bash
python manage.py migrate
python manage.py createcachetable
python manage.py collectstatic --noinput
python manage.py seed_demo                 # categories + care plans (no sample providers)
python manage.py createsuperuser
mkdir -p tmp && touch tmp/restart.txt      # restart the app
```

Visit your domain. Then sign in at `/admin/` to add providers, or let providers sign up themselves.

Static files are served by WhiteNoise, so no Apache configuration is needed. Uploaded photos are saved in `healthyangel_data/media`. Only provider photos are served, through `/media/providers/`.

### 6. Enable HTTPS
cPanel → **SSL/TLS Status** → **Run AutoSSL**. Keep `SECURE_SSL_REDIRECT=True`.

### 7. Schedule reminders
cPanel → **Cron Jobs**. Add a job that runs every 15 minutes (`*/15 * * * *`):

```
/home/cpaneluser/virtualenv/healthyangel/3.11/bin/python /home/cpaneluser/healthyangel/manage.py send_reminders >> /home/cpaneluser/healthyangel_data/logs/cron.log 2>&1
```

This sends the 24-hour and 2-hour appointment reminders and releases slots held by unpaid bookings.

### 8. Take real payments (Razorpay)
1. Create a Razorpay account and complete KYC. Enable **International payments** if NRIs will pay with foreign cards.
2. In Dashboard → **API Keys**, generate keys and put them in `RAZORPAY_KEY_ID` / `RAZORPAY_KEY_SECRET`.
3. In Dashboard → **Webhooks**, add `https://YOUR-DOMAIN/pay/webhook/razorpay/` with the events `payment.captured`, `payment.failed`, `order.paid` and `refund.processed`. Choose a secret and put it in `RAZORPAY_WEBHOOK_SECRET`.
4. Set `PAYMENT_GATEWAY=razorpay`, then run `touch tmp/restart.txt`.

Test with Razorpay **test keys** first. Switch to live keys only after a full booking, cancellation and refund cycle works.

### After updating the code
```bash
source /home/cpaneluser/virtualenv/healthyangel/3.11/bin/activate && cd ~/healthyangel
pip install -r requirements.txt
python manage.py migrate
python manage.py collectstatic --noinput
touch tmp/restart.txt
```

### Troubleshooting
- **500 error:** check `healthyangel_data/logs/healthyangel.log` and the Passenger log (`stderr.log`). Temporarily set `DEBUG=True` to see the error, then set it back.
- **"DisallowedHost":** add the domain to `ALLOWED_HOSTS`.
- **CSRF failures on forms:** add `https://your-domain` to `CSRF_TRUSTED_ORIGINS`.
- **mysqlclient won't install:** that's fine. PyMySQL from requirements.txt is used automatically.
- **Styles missing:** run `collectstatic` and check `STATIC_ROOT`.

---

## Project layout
```
config/        settings, URLs, WSGI
core/          home & static pages, notifications (email; SMS/WhatsApp hooks), template helpers, commands
accounts/      sign-up, profiles, family members, My Healthcare dashboard
providers/     categories, providers, services, slots, enquiries, search, provider dashboard
bookings/      booking lifecycle (services.py), reviews, tests
payments/      gateways (Razorpay + test), payment/refund logic, webhook
care/          Care for Parents plans, subscriptions, visits, emergency alerts, care team console
templates/     all pages and plain-text emails
static/        CSS, JavaScript (no inline scripts) and the Healthy Angel logo
passenger_wsgi.py   cPanel entry point
```

## Before launch, check with professionals
- **GST:** how GST applies to the platform fee, the commission and care-plan subscriptions (`PLATFORM_FEE_TAX_RATE`). Check with a chartered accountant.
- **Payments and law:** foreign-currency payments and FEMA rules, and payment-aggregator terms with Razorpay.
- **Data protection:** privacy policy, consent and data retention under India's DPDP Act. The policy text in `templates/core/policies.html` is a placeholder.
- **Kerala regulations:** registration under the Kerala Clinical Establishments Act and the new senior-citizen care law. Partner providers and your own care service may need to register.
- **SMS and WhatsApp:** connect a provider in `core/notify.py` (`send_sms`, `send_whatsapp`). In India, SMS needs DLT-registered templates.
HA_EOF
  cat > "$STAGE/manage.py" <<'HA_EOF'
#!/usr/bin/env python
"""Django's command-line utility for administrative tasks."""

import os
import sys


def main():
    """Run administrative tasks."""
    os.environ.setdefault("DJANGO_SETTINGS_MODULE", "config.settings")
    try:
        from django.core.management import execute_from_command_line
    except ImportError as exc:
        raise ImportError(
            "Couldn't import Django. Are you sure it's installed and "
            "available on your PYTHONPATH environment variable? Did you "
            "forget to activate a virtual environment?"
        ) from exc
    execute_from_command_line(sys.argv)


if __name__ == "__main__":
    main()
HA_EOF
  cat > "$STAGE/passenger_wsgi.py" <<'HA_EOF'
"""
Entry point for cPanel "Setup Python App" (Phusion Passenger).
cPanel calls this file; it must expose a WSGI callable named `application`.
"""
import os
import sys

PROJECT_DIR = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, PROJECT_DIR)
os.environ.setdefault("DJANGO_SETTINGS_MODULE", "config.settings")

from config.wsgi import application  # noqa: E402,F401
HA_EOF
  cat > "$STAGE/requirements.txt" <<'HA_EOF'
# Django 4.2 LTS supports Python 3.8–3.12; Django 5.x needs Python 3.10+.
# pip picks the newest version your cPanel Python supports.
Django>=4.2,<5.2
whitenoise>=6.5
python-dotenv>=1.0
requests>=2.31
PyMySQL>=1.1          # pure-Python MySQL driver: installs on any cPanel host
# mysqlclient>=2.2    # optional, faster; needs MySQL dev headers on the server
HA_EOF
}

write_config() {
  mkdir -p "$STAGE/config"
  cat > "$STAGE/config/__init__.py" <<'HA_EOF'
HA_EOF
  cat > "$STAGE/config/asgi.py" <<'HA_EOF'
"""
ASGI config for config project.

It exposes the ASGI callable as a module-level variable named ``application``.

For more information on this file, see
https://docs.djangoproject.com/en/5.1/howto/deployment/asgi/
"""

import os

from django.core.asgi import get_asgi_application

os.environ.setdefault("DJANGO_SETTINGS_MODULE", "config.settings")

application = get_asgi_application()
HA_EOF
  cat > "$STAGE/config/settings.py" <<'HA_EOF'
"""
Healthy Angel — Django settings.

Code lives in   <base>/healthyangel/        (this project, manage.py)
Private data in <base>/healthyangel_data/   (.env secrets, SQLite DB, logs, uploads, outgoing mail, backups)

The data folder is kept outside the code folder and outside public_html, with
owner-only permissions (700 / 600), so secrets and patient data can never be
served by the web server or shipped with the code. Override its location with
the HA_DATA_DIR environment variable.
"""
import os
from decimal import Decimal
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
DATA_DIR = Path(os.environ.get("HA_DATA_DIR", BASE_DIR.parent / "healthyangel_data")).resolve()
ENV_FILE = DATA_DIR / ".env"

try:  # python-dotenv is optional: variables can also be set in cPanel "Setup Python App"
    from dotenv import load_dotenv

    load_dotenv(ENV_FILE)
except ImportError:  # pragma: no cover
    pass


def env(name, default=None):
    return os.environ.get(name, default)


def env_bool(name, default=False):
    value = os.environ.get(name)
    if value is None:
        return default
    return value.strip().lower() in {"1", "true", "yes", "on"}


def env_list(name, default=""):
    return [item.strip() for item in os.environ.get(name, default).split(",") if item.strip()]


DEBUG = env_bool("DEBUG", False)
SECRET_KEY = env("SECRET_KEY") or ("dev-insecure-key-change-me" if DEBUG else None)
if not SECRET_KEY:
    raise RuntimeError(f"SECRET_KEY is not set. Expected it in {ENV_FILE} (see .env.example).")

ALLOWED_HOSTS = env_list("ALLOWED_HOSTS", "localhost,127.0.0.1")
CSRF_TRUSTED_ORIGINS = env_list("CSRF_TRUSTED_ORIGINS", "")
SITE_URL = env("SITE_URL", "http://localhost:8000").rstrip("/")
ADMIN_URL = env("ADMIN_URL", "admin/").strip("/") + "/"

INSTALLED_APPS = [
    "django.contrib.admin",
    "django.contrib.auth",
    "django.contrib.contenttypes",
    "django.contrib.sessions",
    "django.contrib.messages",
    "django.contrib.staticfiles",
    "django.contrib.humanize",
    "core",
    "accounts",
    "providers",
    "bookings",
    "payments",
    "care",
]

MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    "core.security.SecurityHeadersMiddleware",
    "whitenoise.middleware.WhiteNoiseMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
    "django.contrib.messages.middleware.MessageMiddleware",
    "django.middleware.clickjacking.XFrameOptionsMiddleware",
]

ROOT_URLCONF = "config.urls"

TEMPLATES = [
    {
        "BACKEND": "django.template.backends.django.DjangoTemplates",
        "DIRS": [BASE_DIR / "templates"],
        "APP_DIRS": True,
        "OPTIONS": {
            "context_processors": [
                "django.template.context_processors.debug",
                "django.template.context_processors.request",
                "django.contrib.auth.context_processors.auth",
                "django.contrib.messages.context_processors.messages",
                "core.context_processors.site",
            ],
        },
    },
]

WSGI_APPLICATION = "config.wsgi.application"

# --- Database -------------------------------------------------------------
DB_ENGINE = env("DB_ENGINE", "sqlite").lower()
if DB_ENGINE == "mysql":
    try:  # mysqlclient is fastest; PyMySQL is a pure-Python fallback that installs anywhere
        import MySQLdb  # noqa: F401
    except ImportError:
        import pymysql

        pymysql.install_as_MySQLdb()
    DATABASES = {
        "default": {
            "ENGINE": "django.db.backends.mysql",
            "NAME": env("DB_NAME"),
            "USER": env("DB_USER"),
            "PASSWORD": env("DB_PASSWORD"),
            "HOST": env("DB_HOST", "localhost"),
            "PORT": env("DB_PORT", "3306"),
            "OPTIONS": {"charset": "utf8mb4", "init_command": "SET sql_mode='STRICT_TRANS_TABLES'"},
            "CONN_MAX_AGE": 60,
        }
    }
elif DB_ENGINE == "postgres":
    DATABASES = {
        "default": {
            "ENGINE": "django.db.backends.postgresql",
            "NAME": env("DB_NAME"),
            "USER": env("DB_USER"),
            "PASSWORD": env("DB_PASSWORD"),
            "HOST": env("DB_HOST", "localhost"),
            "PORT": env("DB_PORT", "5432"),
        }
    }
else:
    DATABASES = {"default": {"ENGINE": "django.db.backends.sqlite3", "NAME": DATA_DIR / "db.sqlite3"}}

DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"

# Shared cache in the database, so login throttling works across all Passenger processes.
CACHES = {"default": {"BACKEND": "django.core.cache.backends.db.DatabaseCache", "LOCATION": "ha_cache"}}

# --- Authentication -------------------------------------------------------
AUTHENTICATION_BACKENDS = ["core.security.ThrottledModelBackend"]
LOGIN_MAX_FAILURES = int(env("LOGIN_MAX_FAILURES", "5"))  # per account + IP
LOGIN_LOCKOUT_MINUTES = int(env("LOGIN_LOCKOUT_MINUTES", "15"))
AUTH_PASSWORD_VALIDATORS = [
    {"NAME": "django.contrib.auth.password_validation.UserAttributeSimilarityValidator"},
    {"NAME": "django.contrib.auth.password_validation.MinimumLengthValidator", "OPTIONS": {"min_length": 10}},
    {"NAME": "django.contrib.auth.password_validation.CommonPasswordValidator"},
    {"NAME": "django.contrib.auth.password_validation.NumericPasswordValidator"},
]
LOGIN_URL = "login"
LOGIN_REDIRECT_URL = "accounts:dashboard"
LOGOUT_REDIRECT_URL = "core:home"
PASSWORD_RESET_TIMEOUT = 60 * 60  # reset links valid for 1 hour

# Sessions: health data, so sessions are shorter than Django's 2-week default.
SESSION_COOKIE_AGE = int(env("SESSION_COOKIE_AGE", str(8 * 60 * 60)))
SESSION_COOKIE_HTTPONLY = True
SESSION_COOKIE_SAMESITE = "Lax"
CSRF_COOKIE_HTTPONLY = True
CSRF_COOKIE_SAMESITE = "Lax"

LANGUAGE_CODE = "en-in"
TIME_ZONE = "Asia/Kolkata"
USE_I18N = True
USE_TZ = True

# --- Static & media -------------------------------------------------------
STATIC_URL = "/static/"
STATICFILES_DIRS = [BASE_DIR / "static"]
STATIC_ROOT = Path(env("STATIC_ROOT", BASE_DIR / "staticfiles"))  # public assets only (CSS, logo)
MEDIA_URL = "/media/"
MEDIA_ROOT = Path(env("MEDIA_ROOT", DATA_DIR / "media"))  # uploads stay in the private data folder
FILE_UPLOAD_PERMISSIONS = 0o640
FILE_UPLOAD_DIRECTORY_PERMISSIONS = 0o750
DATA_UPLOAD_MAX_MEMORY_SIZE = 5 * 1024 * 1024
FILE_UPLOAD_MAX_MEMORY_SIZE = 5 * 1024 * 1024
STORAGES = {
    "default": {"BACKEND": "django.core.files.storage.FileSystemStorage"},
    "staticfiles": {
        "BACKEND": "whitenoise.storage.CompressedManifestStaticFilesStorage"
        if not DEBUG
        else "django.contrib.staticfiles.storage.StaticFilesStorage"
    },
}

# --- Email ----------------------------------------------------------------
# Until SMTP is configured, the live site writes emails to private files in the data folder
# (never to the public web log), so booking details don't leak into server logs.
EMAIL_BACKEND = env("EMAIL_BACKEND", "django.core.mail.backends.console.EmailBackend" if DEBUG
                    else "django.core.mail.backends.filebased.EmailBackend")
EMAIL_FILE_PATH = str(DATA_DIR / "outbox")
EMAIL_HOST = env("EMAIL_HOST", "localhost")
EMAIL_PORT = int(env("EMAIL_PORT", "587"))
EMAIL_HOST_USER = env("EMAIL_HOST_USER", "")
EMAIL_HOST_PASSWORD = env("EMAIL_HOST_PASSWORD", "")
EMAIL_USE_TLS = env_bool("EMAIL_USE_TLS", True)
EMAIL_TIMEOUT = 20
DEFAULT_FROM_EMAIL = env("DEFAULT_FROM_EMAIL", "Healthy Angel <no-reply@localhost>")
SERVER_EMAIL = DEFAULT_FROM_EMAIL
CARE_TEAM_EMAILS = env_list("CARE_TEAM_EMAILS", "")

# --- Security headers (production) ---------------------------------------
SECURE_CONTENT_TYPE_NOSNIFF = True
SECURE_REFERRER_POLICY = "same-origin"
SECURE_CROSS_ORIGIN_OPENER_POLICY = "same-origin-allow-popups"  # Razorpay opens bank/UPI popups
X_FRAME_OPTIONS = "DENY"
if not DEBUG:
    SECURE_PROXY_SSL_HEADER = ("HTTP_X_FORWARDED_PROTO", "https")
    SECURE_SSL_REDIRECT = env_bool("SECURE_SSL_REDIRECT", True)
    SESSION_COOKIE_SECURE = True
    CSRF_COOKIE_SECURE = True
    SECURE_HSTS_SECONDS = int(env("SECURE_HSTS_SECONDS", "2592000"))  # 30 days; raise to 1 year once stable
    SECURE_HSTS_INCLUDE_SUBDOMAINS = env_bool("SECURE_HSTS_INCLUDE_SUBDOMAINS", False)
    SECURE_HSTS_PRELOAD = False

# --- Healthy Angel business settings ------------------------------------
PAYMENT_GATEWAY = env("PAYMENT_GATEWAY", "dummy")  # "dummy" (simulated) or "razorpay"
# On a live site (DEBUG off) simulated payments are refused unless explicitly allowed,
# so nobody can confirm bookings without paying.
ALLOW_TEST_PAYMENTS = env_bool("ALLOW_TEST_PAYMENTS", DEBUG)
RAZORPAY_KEY_ID = env("RAZORPAY_KEY_ID", "")
RAZORPAY_KEY_SECRET = env("RAZORPAY_KEY_SECRET", "")
RAZORPAY_WEBHOOK_SECRET = env("RAZORPAY_WEBHOOK_SECRET", "")
DUMMY_GATEWAY_SECRET = env("DUMMY_GATEWAY_SECRET", SECRET_KEY)

PLATFORM_FEE = Decimal(env("PLATFORM_FEE", "25"))
PLATFORM_FEE_TAX_RATE = Decimal(env("PLATFORM_FEE_TAX_RATE", "0.18"))  # confirm with your CA
DEFAULT_COMMISSION_PERCENT = Decimal(env("DEFAULT_COMMISSION_PERCENT", "5"))
SLOT_HOLD_MINUTES = int(env("SLOT_HOLD_MINUTES", "15"))
EMERGENCY_NUMBERS = env("EMERGENCY_NUMBERS", "108 (ambulance) or 112")

# --- Logging (private file in the data folder; personal data is masked) --
LOG_DIR = DATA_DIR / "logs"
_handlers = {"console": {"class": "logging.StreamHandler"}}
if LOG_DIR.is_dir() and os.access(LOG_DIR, os.W_OK):
    _handlers["file"] = {"class": "logging.handlers.RotatingFileHandler", "filename": str(LOG_DIR / "healthyangel.log"),
                         "maxBytes": 5 * 1024 * 1024, "backupCount": 5}
LOGGING = {
    "version": 1,
    "disable_existing_loggers": False,
    "handlers": _handlers,
    "root": {"handlers": list(_handlers), "level": env("LOG_LEVEL", "INFO")},
}
HA_EOF
  cat > "$STAGE/config/urls.py" <<'HA_EOF'
from django.conf import settings
from django.contrib import admin
from django.contrib.auth import views as auth_views
from django.urls import include, path, re_path
from django.views.static import serve

from core.security import rate_limited

admin.site.site_header = "Healthy Angel administration"
admin.site.site_title = "Healthy Angel admin"

urlpatterns = [
    path(settings.ADMIN_URL, admin.site.urls),
    path("login/", auth_views.LoginView.as_view(template_name="accounts/login.html", redirect_authenticated_user=True),
         name="login"),
    path("logout/", auth_views.LogoutView.as_view(), name="logout"),
    path("password-reset/", rate_limited("pwreset", 5, 3600)(
        auth_views.PasswordResetView.as_view(template_name="accounts/password_reset.html")), name="password_reset"),
    path("password-reset/sent/", auth_views.PasswordResetDoneView.as_view(template_name="accounts/simple_message.html",
         extra_context={"title": "Check your email", "message": "If an account exists for that email, we've sent a reset link."}), name="password_reset_done"),
    path("reset/<uidb64>/<token>/", auth_views.PasswordResetConfirmView.as_view(template_name="accounts/password_reset_confirm.html"), name="password_reset_confirm"),
    path("reset/done/", auth_views.PasswordResetCompleteView.as_view(template_name="accounts/simple_message.html",
         extra_context={"title": "Password updated", "message": "You can now sign in with your new password."}), name="password_reset_complete"),
    # Only provider photos (public by nature) are served from the private media folder.
    re_path(r"^media/providers/(?P<path>(?:[\w\-]+/)*[\w\-]+\.(?:jpg|jpeg|png|webp))$", serve, {"document_root": settings.MEDIA_ROOT / "providers"}),
    path("", include("core.urls")),
    path("me/", include("accounts.urls")),
    path("", include("providers.urls")),
    path("bookings/", include("bookings.urls")),
    path("pay/", include("payments.urls")),
    path("care-for-parents/", include("care.urls")),
]
HA_EOF
  cat > "$STAGE/config/wsgi.py" <<'HA_EOF'
"""
WSGI config for config project.

It exposes the WSGI callable as a module-level variable named ``application``.

For more information on this file, see
https://docs.djangoproject.com/en/5.1/howto/deployment/wsgi/
"""

import os

from django.core.wsgi import get_wsgi_application

os.environ.setdefault("DJANGO_SETTINGS_MODULE", "config.settings")

application = get_wsgi_application()
HA_EOF
}

write_core() {
  mkdir -p "$STAGE/core" "$STAGE/core/management" "$STAGE/core/management/commands" "$STAGE/core/migrations" "$STAGE/core/templatetags"
  cat > "$STAGE/core/__init__.py" <<'HA_EOF'
HA_EOF
  cat > "$STAGE/core/admin.py" <<'HA_EOF'
from django.contrib import admin

# Register your models here.
HA_EOF
  cat > "$STAGE/core/apps.py" <<'HA_EOF'
from django.apps import AppConfig


class CoreConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "core"

    def ready(self):
        from . import checks  # noqa: F401  (registers security checks)
HA_EOF
  cat > "$STAGE/core/checks.py" <<'HA_EOF'
"""Security system checks, run by `manage.py check --deploy` and by the installer's verification."""
import os
import stat

from django.conf import settings
from django.core.checks import Error, Tags, Warning, register


def _mode(path):
    return stat.S_IMODE(os.stat(path).st_mode)


@register(Tags.security, deploy=True)
def data_folder_checks(app_configs, **kwargs):
    issues = []
    data_dir = settings.DATA_DIR
    if {"public_html", "htdocs", "httpdocs"} & set(data_dir.parts):
        issues.append(Error(f"Data folder {data_dir} is inside the web root; secrets and patient data could be downloaded.",
                            hint="Move it outside public_html and set HA_DATA_DIR.", id="ha.E001"))
    if data_dir.is_dir() and _mode(data_dir) & 0o077:
        issues.append(Warning(f"Data folder {data_dir} is accessible to other users (mode {oct(_mode(data_dir))}).",
                              hint=f"chmod 700 {data_dir}", id="ha.W001"))
    env_file = settings.ENV_FILE
    if env_file.exists() and _mode(env_file) & 0o077:
        issues.append(Warning(f"{env_file} is readable by other users (mode {oct(_mode(env_file))}).",
                              hint=f"chmod 600 {env_file}", id="ha.W002"))
    if (settings.BASE_DIR / ".env").exists():
        issues.append(Warning(f"A .env file exists inside the code folder {settings.BASE_DIR}; it is not used and may leak secrets.",
                              hint="Delete it — settings are read from the data folder only.", id="ha.W003"))
    return issues


@register(Tags.security, deploy=True)
def payment_checks(app_configs, **kwargs):
    issues = []
    if not settings.DEBUG and settings.PAYMENT_GATEWAY == "dummy" and settings.ALLOW_TEST_PAYMENTS:
        issues.append(Warning("Simulated payments are allowed on a live site — bookings can be confirmed without paying.",
                              hint="Set PAYMENT_GATEWAY=razorpay (and ALLOW_TEST_PAYMENTS=False) before taking real customers.",
                              id="ha.W010"))
    if settings.PAYMENT_GATEWAY == "razorpay":
        if not (settings.RAZORPAY_KEY_ID and settings.RAZORPAY_KEY_SECRET):
            issues.append(Error("PAYMENT_GATEWAY=razorpay but RAZORPAY_KEY_ID / RAZORPAY_KEY_SECRET are empty.", id="ha.E010"))
        if not settings.RAZORPAY_WEBHOOK_SECRET:
            issues.append(Warning("RAZORPAY_WEBHOOK_SECRET is empty; webhooks will be rejected.", id="ha.W011"))
    if settings.ADMIN_URL == "admin/" and not settings.DEBUG:
        issues.append(Warning("The admin is at the default /admin/ address, a common target for attacks.",
                              hint="Set ADMIN_URL to a private path in .env.", id="ha.W012"))
    return issues
HA_EOF
  cat > "$STAGE/core/context_processors.py" <<'HA_EOF'
from django.conf import settings


def site(request):
    is_provider = is_manager = False
    if request.user.is_authenticated:
        profile = getattr(request.user, "profile", None)
        is_provider = bool(profile and profile.role == "provider")
        is_manager = bool(profile and profile.is_care_manager)
    return {
        "SITE_NAME": "Healthy Angel",
        "EMERGENCY_NUMBERS": settings.EMERGENCY_NUMBERS,
        "PAYMENT_GATEWAY": settings.PAYMENT_GATEWAY,
        "TEST_PAYMENTS_ALLOWED": settings.DEBUG or settings.ALLOW_TEST_PAYMENTS,
        "nav_is_provider": is_provider,
        "nav_is_manager": is_manager,
    }
HA_EOF
  cat > "$STAGE/core/management/__init__.py" <<'HA_EOF'
HA_EOF
  cat > "$STAGE/core/management/commands/__init__.py" <<'HA_EOF'
HA_EOF
  cat > "$STAGE/core/management/commands/seed_demo.py" <<'HA_EOF'
"""Load categories, Care for Parents plans and (optionally) sample providers and demo users."""
from datetime import datetime, time, timedelta
from decimal import Decimal

from django.contrib.auth import get_user_model
from django.core.management.base import BaseCommand
from django.db import transaction
from django.utils import timezone

from accounts.models import FamilyMember
from care.models import CarePlan
from providers.models import Category, Provider, Service, Slot, TeamMember

CATEGORIES = [
    ("Hospitals", "hospitals", "Multispecialty & specialty", "hospitals"),
    ("Doctors & Clinics", "doctors-clinics", "Consult in person or online", "doctors"),
    ("Dental", "dental", "Check-ups & procedures", "dental"),
    ("Diagnostics", "diagnostics", "Lab tests & scans", "diagnostics"),
    ("Physiotherapy", "physiotherapy", "Rehab & mobility", "physio"),
    ("Home Nursing", "home-nursing", "Nurses & caregivers at home", "home"),
    ("Elderly Care", "elderly-care", "Day care & assisted living", "elderly"),
    ("Old Age Homes", "old-age-homes", "Residential senior care", "oldage"),
    ("Palliative Care", "palliative-care", "Comfort & support", "palliative"),
    ("Eye Care", "eye-care", "Eye hospitals & vision", "eye"),
    ("Pharmacy", "pharmacy", "Medicines near you", "pharmacy"),
    ("Preventive Health", "preventive-health", "Screening & check-ups", "preventive"),
    ("Wellness", "wellness", "Gyms, yoga & nutrition", "wellness"),
    ("Health Tourism", "health-tourism", "Planned treatment in Kerala", "tourism"),
    ("Medical Equipment", "medical-equipment", "Buy or rent aids", "equipment"),
]

PLANS = [
    ("Watch", "watch", "Peace of mind for independent parents.", "4999", 1, 0, False,
     "Monthly nurse home visit with vitals and medicine review\n24×7 helpline for your parent and you\nEmergency protocol and preferred-hospital setup\nMonthly report to the family"),
    ("Care", "care", "Regular support for parents with ongoing health needs.", "9999", 2, 1, True,
     "Nurse visit every two weeks\nMonthly doctor teleconsultation\nSomeone to accompany them to hospital appointments\nLab tests at home (tests billed separately)\nEverything in Watch"),
    ("Care+", "care-plus", "High support, with a named care manager.", "19999", 4, 2, False,
     "Weekly nurse visits\nNamed care manager\nRemote monitoring devices set up\nHelp and advocacy during hospital admissions\nEverything in Care"),
]

SAMPLE_PROVIDERS = [
    dict(name="Physio Centre A", cat="physiotherapy", city="Thiruvalla", district="Pathanamthitta",
         address="Kuttapuzha", specialities="Knee & hip replacement rehab, elderly mobility, balance training",
         home_visit=True, online_consult=True, wheelchair_access=True, languages="Malayalam, English, Hindi",
         facilities="Ground-floor treatment rooms, Parking, Female therapist available",
         about="Physiotherapy and rehabilitation clinic with home-visit service across Thiruvalla.",
         services=[("Initial assessment", "800", 45, "centre", "instant", False),
                   ("Follow-up session", "700", 40, "centre", "instant", False),
                   ("Home visit session", "900", 45, "home", "request", False),
                   ("Knee replacement rehab — 10 sessions", "6300", 45, "home", "request", True)],
         team=[("Physiotherapist 1", "MPT (Orthopaedics)", 9), ("Physiotherapist 2", "BPT, Neuro rehab", 6)]),
    dict(name="Sunrise Diagnostics Lab", cat="diagnostics", city="Thiruvalla", district="Pathanamthitta",
         address="MC Road", specialities="Blood tests, health packages, home sample collection", home_visit=True,
         languages="Malayalam, English", facilities="Home sample collection, Online reports",
         about="Diagnostic laboratory offering health check-up packages and home sample collection.",
         services=[("Complete blood count (CBC)", "350", 15, "centre", "instant", False),
                   ("Thyroid profile", "600", 15, "centre", "instant", False),
                   ("Diabetes screening", "800", 15, "home", "instant", True),
                   ("Basic health check-up", "1499", 30, "home", "instant", True),
                   ("Comprehensive health check-up", "3499", 60, "centre", "instant", True)],
         team=[]),
    dict(name="CareWell Home Nursing", cat="home-nursing", city="Kochi", district="Ernakulam",
         address="Kadavanthra", specialities="Post-hospital care, wound care, elderly care, 12/24-hour nurses",
         home_visit=True, languages="Malayalam, English, Tamil", facilities="Trained nurses, Background-checked staff",
         about="Home nursing agency serving Kochi and nearby areas.",
         services=[("Nurse home visit (1 hour)", "750", 60, "home", "request", False),
                   ("12-hour home nurse — per day", "1800", 720, "home", "request", False),
                   ("Monthly caregiver arrangement", "25000", 60, "home", "enquiry", True)],
         team=[]),
    dict(name="Lakeside Eye Hospital", cat="eye-care", city="Kottayam", district="Kottayam",
         address="Baker Junction", specialities="Cataract surgery, glaucoma, diabetic eye checks",
         online_consult=False, wheelchair_access=True, languages="Malayalam, English, Arabic",
         facilities="Wheelchair access, Pharmacy, Parking",
         about="Eye hospital offering consultations, cataract surgery and diabetic retinopathy screening.",
         services=[("Eye consultation", "500", 20, "centre", "instant", False),
                   ("Diabetic eye screening", "900", 30, "centre", "instant", True),
                   ("Cataract surgery — enquiry", "0", 30, "centre", "enquiry", True)],
         team=[("Ophthalmologist 1", "MS (Ophthalmology)", 15)]),
]


class Command(BaseCommand):
    help = "Seed categories and care plans. Use --sample to add demo providers, slots and demo users."

    def add_arguments(self, parser):
        parser.add_argument("--sample", action="store_true", help="Add sample providers and slots (for demos only)")
        parser.add_argument("--demo-password", default="", help="Create demo users with this password")

    @transaction.atomic
    def handle(self, *args, **opts):
        for i, (name, slug, tagline, icon) in enumerate(CATEGORIES):
            Category.objects.update_or_create(slug=slug, defaults={"name": name, "tagline": tagline, "icon": icon, "order": i})
        for i, (name, slug, tagline, price, nurse, doc, popular, feats) in enumerate(PLANS):
            CarePlan.objects.update_or_create(slug=slug, defaults=dict(
                name=name, tagline=tagline, price_monthly=Decimal(price), nurse_visits_per_month=nurse,
                doctor_consults_per_month=doc, is_popular=popular, features=feats, order=i))
        self.stdout.write(self.style.SUCCESS(f"{len(CATEGORIES)} categories and {len(PLANS)} care plans ready."))

        if not opts["sample"]:
            return
        User = get_user_model()
        pw = opts["demo_password"]
        tz = timezone.get_current_timezone()
        today = timezone.localdate()
        for i, data in enumerate(SAMPLE_PROVIDERS):
            data = dict(data)
            services, team, cat = data.pop("services"), data.pop("team"), data.pop("cat")
            provider, _ = Provider.objects.update_or_create(
                name=data["name"], city=data["city"],
                defaults=dict(data, category=Category.objects.get(slug=cat), is_verified=True,
                              registration_number=f"[DEMO-REG-{i + 1:03d}]", is_sponsored=(i == 1),
                              phone="+91 00000 00000"))
            for j, (sname, price, mins, mode, bmode, pkg) in enumerate(services):
                Service.objects.update_or_create(provider=provider, name=sname, defaults=dict(
                    price=Decimal(price), duration_minutes=mins, mode=mode, booking_mode=bmode, is_package=pkg, order=j,
                    preparation_instructions="Fasting for 10–12 hours may be required — the lab will confirm." if cat == "diagnostics" else ""))
            for tname, q, yrs in team:
                TeamMember.objects.get_or_create(provider=provider, name=tname, defaults={"qualification": q, "years_experience": yrs})
            for d in range(1, 8):
                day = today + timedelta(days=d)
                if day.weekday() == 6:
                    continue
                for hour in (9, 10, 11, 14, 15, 16):
                    start = timezone.make_aware(datetime.combine(day, time(hour, 0)), tz)
                    Slot.objects.get_or_create(provider=provider, service=None, start=start,
                                               defaults={"end": start + timedelta(minutes=45)})
            if pw:
                uname = f"provider{i + 1}@demo.healthyangel.local"
                owner, created = User.objects.get_or_create(username=uname, defaults={"email": uname, "first_name": data["name"]})
                if created:
                    owner.set_password(pw)
                    owner.save()
                owner.profile.role = "provider"
                owner.profile.save()
                provider.owner = owner
                provider.save()
        if pw:
            fam, created = User.objects.get_or_create(username="family@demo.healthyangel.local",
                                                      defaults={"email": "family@demo.healthyangel.local", "first_name": "Demo", "last_name": "Daughter"})
            if created:
                fam.set_password(pw)
                fam.save()
                fam.profile.country = "United Arab Emirates"
                fam.profile.phone = "+971 00 000 0000"
                fam.profile.save()
                FamilyMember.objects.create(owner=fam, name="Demo Daughter", relation="self")
                FamilyMember.objects.create(owner=fam, name="Demo Mother", relation="mother", city="Thiruvalla",
                                            address="[Address], Thiruvalla", phone="+91 00000 00001")
            mgr, created = User.objects.get_or_create(username="careteam@demo.healthyangel.local",
                                                      defaults={"email": "careteam@demo.healthyangel.local", "first_name": "Care", "last_name": "Manager"})
            if created:
                mgr.set_password(pw)
                mgr.save()
                mgr.profile.role = "care_manager"
                mgr.profile.save()
            self.stdout.write("Demo users: family@ / provider1@ … provider4@ / careteam@demo.healthyangel.local")
        self.stdout.write(self.style.SUCCESS("Sample providers and 7 days of slots added."))
HA_EOF
  cat > "$STAGE/core/management/commands/send_reminders.py" <<'HA_EOF'
"""Cron (every 15 min): send 24-hour and 2-hour appointment reminders and release expired slot holds."""
from datetime import timedelta

from django.core.management.base import BaseCommand
from django.utils import timezone

from bookings.models import Booking
from bookings.services import expire_unpaid_holds
from core import notify


class Command(BaseCommand):
    help = "Send appointment reminders and release slots held by unpaid bookings."

    def handle(self, *args, **opts):
        now = timezone.now()
        active = Booking.objects.filter(status__in=[Booking.Status.CONFIRMED, Booking.Status.RESCHEDULED],
                                        scheduled_start__gt=now)
        sent = 0
        for b in active.filter(reminder_24h_sent=False, scheduled_start__lte=now + timedelta(hours=24),
                               scheduled_start__gt=now + timedelta(hours=3)):
            notify.booking_reminder(b, "tomorrow" if b.scheduled_start.date() != now.date() else "today")
            b.reminder_24h_sent = True
            b.save(update_fields=["reminder_24h_sent"])
            sent += 1
        for b in active.filter(reminder_2h_sent=False, scheduled_start__lte=now + timedelta(hours=3)):
            notify.booking_reminder(b, "in about 2 hours")
            b.reminder_2h_sent = True
            b.reminder_24h_sent = True
            b.save(update_fields=["reminder_2h_sent", "reminder_24h_sent"])
            sent += 1
        released = expire_unpaid_holds()
        self.stdout.write(self.style.SUCCESS(f"Reminders sent: {sent}; expired holds released: {released}"))
HA_EOF
  cat > "$STAGE/core/migrations/__init__.py" <<'HA_EOF'
HA_EOF
  cat > "$STAGE/core/models.py" <<'HA_EOF'
from django.db import models

# Create your models here.
HA_EOF
  cat > "$STAGE/core/notify.py" <<'HA_EOF'
"""
Notifications: email is built in. SMS and WhatsApp are left as hooks — plug in
your provider (e.g. MSG91, Twilio, Gupshup, WhatsApp Business API) in
`send_sms` / `send_whatsapp`. Every message is also logged.
"""
import logging

from django.conf import settings
from django.core.mail import send_mail
from django.template.loader import render_to_string

logger = logging.getLogger("healthyangel.notify")


def send_email(to, subject, template, context):
    recipients = [e for e in ([to] if isinstance(to, str) else to) if e]
    if not recipients:
        return
    context = {**context, "site_url": settings.SITE_URL}
    body = render_to_string(template, context)
    try:
        send_mail(subject, body, settings.DEFAULT_FROM_EMAIL, recipients, fail_silently=False)
    except Exception:  # never break a booking because an email failed
        logger.exception("Email failed (%d recipient(s)): %s", len(recipients), subject.split("·")[0].strip())


def mask_phone(phone):
    digits = "".join(ch for ch in str(phone) if ch.isdigit())
    return ("*" * max(len(digits) - 3, 0)) + digits[-3:] if digits else ""


def send_sms(phone, message):
    """Connect your SMS provider here. Logs never contain the message text or the full number."""
    if phone:
        logger.info("SMS queued to %s (%d chars)", mask_phone(phone), len(message))


def send_whatsapp(phone, message):
    """Connect the WhatsApp Business API here. Logs never contain the message text or the full number."""
    if phone:
        logger.info("WhatsApp queued to %s (%d chars)", mask_phone(phone), len(message))


def _when(booking):
    from django.utils import timezone

    if not booking.scheduled_start:
        return "time to be arranged"
    return timezone.localtime(booking.scheduled_start).strftime("%a %d %b, %I:%M %p")


def booking_confirmed(booking):
    ctx = {"booking": booking}
    send_email(booking.booked_by.email, f"Booking confirmed · {booking.reference}", "emails/booking_confirmed.txt", ctx)
    if booking.provider.email:
        send_email(booking.provider.email, f"New booking · {booking.reference}", "emails/provider_new_booking.txt", ctx)
    msg = f"Healthy Angel: {booking.service.name} with {booking.provider.name} on {_when(booking)}. Ref {booking.reference}"
    send_sms(booking.patient.phone, msg)
    profile = getattr(booking.booked_by, "profile", None)
    if profile and profile.whatsapp_opt_in:
        send_whatsapp(profile.phone, msg)


def booking_requested(booking):
    ctx = {"booking": booking}
    send_email(booking.booked_by.email, f"Booking request sent · {booking.reference}", "emails/booking_requested.txt", ctx)
    if booking.provider.email:
        send_email(booking.provider.email, f"Please confirm booking · {booking.reference}", "emails/provider_new_booking.txt", ctx)


def booking_status_changed(booking, headline):
    send_email(booking.booked_by.email, f"{headline} · {booking.reference}", "emails/booking_update.txt",
               {"booking": booking, "headline": headline})


def booking_reminder(booking, when_label):
    msg = f"Reminder: {booking.service.name} with {booking.provider.name} {when_label} ({_when(booking)}). Ref {booking.reference}"
    send_sms(booking.patient.phone, msg)
    send_email(booking.booked_by.email, f"Reminder · {booking.reference}", "emails/booking_update.txt",
               {"booking": booking, "headline": f"Your appointment is {when_label}"})


def care_visit_report(visit):
    sub = visit.subscription
    if sub.parent.consent_share_updates:
        send_email(sub.subscriber.email, f"Visit report for {sub.parent.name}", "emails/care_visit_report.txt", {"visit": visit})


def emergency_raised(alert):
    recipients = list(settings.CARE_TEAM_EMAILS)
    manager = alert.subscription.care_manager
    if manager and manager.email:
        recipients.append(manager.email)
    send_email(recipients, f"EMERGENCY · {alert.subscription.parent.name}", "emails/emergency_alert.txt", {"alert": alert})
    send_email(alert.subscription.subscriber.email, "We've received your emergency alert", "emails/emergency_alert.txt",
               {"alert": alert, "for_family": True})
HA_EOF
  cat > "$STAGE/core/security.py" <<'HA_EOF'
"""Security helpers: login throttling, rate limiting, security headers, safe redirects."""
import hashlib
import logging
from functools import wraps

from django.conf import settings
from django.contrib import messages
from django.contrib.auth.backends import ModelBackend
from django.core.cache import cache
from django.shortcuts import redirect
from django.utils.http import url_has_allowed_host_and_scheme

logger = logging.getLogger("healthyangel.security")


def client_ip(request):
    return (request.META.get("REMOTE_ADDR") or "unknown") if request is not None else "unknown"


def _key(*parts):
    return "ha:" + hashlib.sha256("|".join(str(p).lower() for p in parts).encode()).hexdigest()


def _cache_ok():
    try:
        cache.get("ha:probe")
        return True
    except Exception:  # cache table missing (e.g. before createcachetable) -> fail open, but log
        logger.warning("Cache unavailable; throttling disabled until 'manage.py createcachetable' is run")
        return False


class ThrottledModelBackend(ModelBackend):
    """Normal username/password login, locked for a while after repeated failures.

    Two counters: per account+IP (LOGIN_MAX_FAILURES) and per account from any IP (4x that),
    which slows down both targeted and distributed password guessing. Applies to the site
    login and the admin login alike.
    """

    def authenticate(self, request, username=None, password=None, **kwargs):
        if username is None or not _cache_ok():
            return super().authenticate(request, username=username, password=password, **kwargs)
        window = settings.LOGIN_LOCKOUT_MINUTES * 60
        k_ip, k_acct = _key("login", username, client_ip(request)), _key("login-acct", username)
        limit = settings.LOGIN_MAX_FAILURES
        if cache.get(k_ip, 0) >= limit or cache.get(k_acct, 0) >= limit * 4:
            logger.warning("Login locked for account hash %s from %s", k_acct[-10:], client_ip(request))
            if request is not None:
                request.login_locked = True
            return None
        user = super().authenticate(request, username=username, password=password, **kwargs)
        if user is None:
            for k in (k_ip, k_acct):
                cache.add(k, 0, window)
                try:
                    cache.incr(k)
                except ValueError:
                    cache.set(k, 1, window)
        else:
            cache.delete_many([k_ip])
        return user


def rate_limited(scope, limit, per_seconds, methods=("POST",)):
    """Decorator: allow `limit` requests per IP per window for the given methods."""

    def decorator(view):
        @wraps(view)
        def wrapper(request, *args, **kwargs):
            if request.method in methods and _cache_ok():
                k = _key("rl", scope, client_ip(request))
                cache.add(k, 0, per_seconds)
                try:
                    count = cache.incr(k)
                except ValueError:
                    cache.set(k, 1, per_seconds)
                    count = 1
                if count > limit:
                    logger.warning("Rate limit hit: %s from %s", scope, client_ip(request))
                    messages.error(request, "Too many attempts. Please wait a little and try again.")
                    return redirect(request.path)
            return view(request, *args, **kwargs)

        return wrapper

    return decorator


def safe_next(request, fallback):
    """Return the ?next= target only if it points to this site; otherwise `fallback` (prevents open redirects)."""
    nxt = request.GET.get("next") or request.POST.get("next")
    if nxt and url_has_allowed_host_and_scheme(nxt, allowed_hosts={request.get_host()},
                                                require_https=request.is_secure()):
        return nxt
    return fallback


CSP = "; ".join([
    "default-src 'self'",
    "script-src 'self' https://checkout.razorpay.com",
    "style-src 'self' 'unsafe-inline' https://fonts.googleapis.com",
    "font-src 'self' https://fonts.gstatic.com",
    "img-src 'self' data: https://*.razorpay.com",
    "connect-src 'self' https://*.razorpay.com",
    "frame-src https://*.razorpay.com",
    "form-action 'self'",
    "frame-ancestors 'none'",
    "base-uri 'self'",
    "object-src 'none'",
])


class SecurityHeadersMiddleware:
    """Content-Security-Policy and Permissions-Policy on every response; no caching of private pages."""

    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        response = self.get_response(request)
        response.setdefault("Content-Security-Policy", CSP)
        response.setdefault("Permissions-Policy", "camera=(), microphone=(), geolocation=(), payment=(self \"https://checkout.razorpay.com\")")
        user = getattr(request, "user", None)
        if user is not None and user.is_authenticated and not request.path.startswith(settings.STATIC_URL):
            response["Cache-Control"] = "no-store, private"
        return response
HA_EOF
  cat > "$STAGE/core/templatetags/__init__.py" <<'HA_EOF'
HA_EOF
  cat > "$STAGE/core/templatetags/ha.py" <<'HA_EOF'
from decimal import Decimal, InvalidOperation

from django import template
from django.utils.html import format_html
from django.utils.safestring import mark_safe

register = template.Library()

ICONS = {
    "hospitals": "M3 21h18M5 21V7l7-4 7 4v14M10 11h4M12 9v4",
    "doctors": "M6 3v6a4 4 0 0 0 8 0V3M10 13v3a5 5 0 0 0 10 0v-2M20 12a2 2 0 1 0 0-.1",
    "dental": "M7 3c-2 0-3 2-3 4 0 4 2 5 2 9 0 3 1 5 2 5s1-4 4-4 3 4 4 4 2-2 2-5c0-4 2-5 2-9 0-2-1-4-3-4s-3 1-5 1-3-1-5-1z",
    "diagnostics": "M9 3h6M10 3v6l-5 9a2 2 0 0 0 2 3h10a2 2 0 0 0 2-3l-5-9V3",
    "physio": "M13 4a2 2 0 1 0 0-.1M8 21l3-7 3 3v4M10 10l3-2 3 3 3 1M11 14l-3-1",
    "home": "M3 11l9-8 9 8M5 10v10h14V10M12 13v4M10 15h4",
    "elderly": "M12 21s-8-5-8-11a4.5 4.5 0 0 1 8-3 4.5 4.5 0 0 1 8 3c0 6-8 11-8 11z",
    "palliative": "M12 3c3 4 6 6 6 10a6 6 0 0 1-12 0c0-4 3-6 6-10z",
    "eye": "M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12zM12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6z",
    "pharmacy": "M10.5 3.5a5 5 0 0 1 7 7l-7 7a5 5 0 0 1-7-7zM7 10l7 7",
    "preventive": "M3 12h4l3-7 4 14 3-7h4",
    "wellness": "M6 7v10M18 7v10M3 10v4M21 10v4M6 12h12",
    "tourism": "M2 16l20-6-3-3-7 2-5-5-2 1 3 5-5 2-2-1-1 1z",
    "equipment": "M6 19a2 2 0 1 0 0-.1M18 19a2 2 0 1 0 0-.1M4 4h3l2 11h9l2-7H8",
    "oldage": "M4 21V10l8-6 8 6v11M9 21v-6h6v6",
    "shield": "M12 3l7 3v6c0 4.5-3 7.5-7 9-4-1.5-7-4.5-7-9V6zM9 12l2 2 4-4",
    "check": "M5 12l5 5 9-10",
    "phone": "M5 4h4l2 5-3 2a11 11 0 0 0 5 5l2-3 5 2v4a2 2 0 0 1-2 2A16 16 0 0 1 3 6a2 2 0 0 1 2-2z",
    "alert": "M12 3l10 18H2zM12 10v5M12 18v.01",
    "calendar": "M4 6h16v15H4zM4 10h16M9 3v4M15 3v4",
    "user": "M20 21a8 8 0 0 0-16 0M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8z",
    "search": "M11 19a8 8 0 1 0 0-16 8 8 0 0 0 0 16zM21 21l-4.3-4.3",
    "arrow": "M5 12h14M13 6l6 6-6 6",
    "family": "M17 21v-2a4 4 0 0 0-4-4H7a4 4 0 0 0-4 4v2M10 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM21 21v-2a4 4 0 0 0-3-3.9M16 3.1a4 4 0 0 1 0 7.8",
    "globe": "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM3 12h18M12 3a14 14 0 0 1 0 18M12 3a14 14 0 0 0 0 18",
    "pin": "M12 21s7-6 7-11a7 7 0 1 0-14 0c0 5 7 11 7 11zM12 12a2 2 0 1 0 0-4 2 2 0 0 0 0 4z",
    "card": "M3 6h18v12H3zM3 10h18M7 15h3",
    "checkcircle": "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM8 12l3 3 5-6",
    "star": "M12 3l2.7 5.6 6.1.9-4.4 4.3 1 6.1L12 17l-5.4 2.9 1-6.1L3.2 9.5l6.1-.9z",
}
GREEN = {"physio", "home", "elderly", "palliative", "preventive", "wellness", "oldage"}


@register.simple_tag
def icon(name, size=24, color=None):
    path = ICONS.get(name, ICONS["shield"])
    color = color or ("#2E7D16" if name in GREEN else "#1B6FC2")
    return format_html(
        '<svg width="{}" height="{}" viewBox="0 0 24 24" fill="none" stroke="{}" stroke-width="2" '
        'stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="{}"></path></svg>',
        size, size, color, path,
    )


@register.filter
def icon_is_green(name):
    return name in GREEN


@register.filter
def inr(value):
    """1499 -> ₹1,499 ; 1499.5 -> ₹1,499.50 (Indian digit grouping)."""
    try:
        d = Decimal(value)
    except (InvalidOperation, TypeError, ValueError):
        return value
    neg = d < 0
    d = abs(d).quantize(Decimal("0.01"))
    whole, frac = str(d).split(".")
    if len(whole) > 3:
        head, tail = whole[:-3], whole[-3:]
        groups = []
        while len(head) > 2:
            groups.insert(0, head[-2:])
            head = head[:-2]
        if head:
            groups.insert(0, head)
        whole = ",".join(groups + [tail])
    out = f"₹{whole}" + ("" if frac == "00" else f".{frac}")
    return f"-{out}" if neg else out


@register.inclusion_tag("includes/field.html")
def field(bound_field, css=""):
    return {"f": bound_field, "css": css}


@register.filter
def status_class(value):
    return mark_safe(f"status status-{value}")
HA_EOF
  cat > "$STAGE/core/tests.py" <<'HA_EOF'
"""Security regression tests."""
from datetime import timedelta
from decimal import Decimal

from django.contrib.auth import get_user_model
from django.core.cache import cache
from django.core.management import call_command
from django.test import TestCase, override_settings
from django.urls import reverse
from django.utils import timezone

from accounts.models import FamilyMember
from bookings import services
from core.notify import mask_phone
from payments.gateways import GatewayError, get_gateway
from providers.models import Category, Provider, Service, Slot

User = get_user_model()


class SecurityTests(TestCase):
    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        call_command("createcachetable", verbosity=0)

    def setUp(self):
        cache.clear()
        self.alice = User.objects.create_user("alice@example.com", "alice@example.com", "Correct-horse-9")
        self.bob = User.objects.create_user("bob@example.com", "bob@example.com", "Correct-horse-9")
        cat = Category.objects.create(name="Physio", slug="physio")
        self.p1 = Provider.objects.create(name="Clinic One", category=cat, city="Kochi", owner=self.bob)
        self.p2 = Provider.objects.create(name="Clinic Two", category=cat, city="Kochi")
        svc = Service.objects.create(provider=self.p2, name="Visit", price=Decimal("500"))
        start = timezone.now() + timedelta(days=2)
        slot = Slot.objects.create(provider=self.p2, start=start, end=start + timedelta(minutes=30))
        mum = FamilyMember.objects.create(owner=self.alice, name="Amma", relation="mother", medical_notes="Diabetic")
        self.booking = services.create_booking(self.alice, mum, svc, slot.pk)

    def test_login_lockout_after_repeated_failures(self):
        url = reverse("login")
        for _ in range(5):
            self.client.post(url, {"username": "alice@example.com", "password": "wrong"})
        r = self.client.post(url, {"username": "alice@example.com", "password": "Correct-horse-9"})
        self.assertEqual(r.status_code, 200)  # still locked even with the right password
        self.assertNotIn("_auth_user_id", self.client.session)

    def test_successful_login_works(self):
        r = self.client.post(reverse("login"), {"username": "alice@example.com", "password": "Correct-horse-9"})
        self.assertEqual(r.status_code, 302)

    def test_open_redirect_blocked(self):
        self.client.force_login(self.alice)
        r = self.client.post(reverse("accounts:family_add") + "?next=//evil.example.com/",
                             {"name": "Achan", "relation": "father", "gender": "male"})
        self.assertNotIn("evil", r["Location"])

    def test_cannot_view_other_users_booking(self):
        self.client.force_login(self.bob)
        self.assertEqual(self.client.get(self.booking.get_absolute_url()).status_code, 404)

    def test_provider_cannot_open_other_providers_booking(self):
        self.client.force_login(self.bob)  # owns Clinic One; booking is with Clinic Two
        r = self.client.get(reverse("providers:dash_booking", args=[self.booking.reference]))
        self.assertEqual(r.status_code, 404)

    def test_security_headers(self):
        r = self.client.get(reverse("core:home"))
        self.assertIn("script-src 'self'", r["Content-Security-Policy"])
        self.assertNotIn("unsafe-inline' https://checkout", r["Content-Security-Policy"])
        self.assertEqual(r["X-Frame-Options"], "DENY")
        self.assertEqual(r["X-Content-Type-Options"], "nosniff")
        self.assertNotIn(b"<script>", r.content)

    def test_private_pages_not_cached(self):
        self.client.force_login(self.alice)
        self.assertIn("no-store", self.client.get(reverse("accounts:dashboard"))["Cache-Control"])

    @override_settings(DEBUG=False, ALLOW_TEST_PAYMENTS=False, PAYMENT_GATEWAY="dummy")
    def test_simulated_payments_refused_on_live_site(self):
        with self.assertRaises(GatewayError):
            get_gateway()
        self.client.force_login(self.alice)
        r = self.client.post(reverse("payments:dummy_complete", args=["order_dummy_x"]), {"outcome": "success"})
        self.assertEqual(r.status_code, 404)

    def test_enquiry_rate_limited(self):
        url = self.p2.get_absolute_url()
        data = {"name": "X", "email": "x@example.com", "message": "Hello"}
        for _ in range(5):
            self.client.post(url, data)
        self.client.post(url, data)
        self.assertEqual(self.p2.enquiries.count(), 5)

    def test_phone_masked_in_logs(self):
        self.assertEqual(mask_phone("+91 98470 12345"), "*********345")

    def test_media_serving_limited_to_provider_photos(self):
        self.assertEqual(self.client.get("/media/../healthyangel_data/.env").status_code, 404)
        self.assertEqual(self.client.get("/media/providers/../../.env").status_code, 404)

    def test_password_policy(self):
        r = self.client.post(reverse("accounts:signup"), {
            "full_name": "Weak Pw", "email": "weak@example.com", "phone": "1", "country": "IN",
            "account_type": "consumer", "password1": "short12", "password2": "short12"})
        self.assertEqual(r.status_code, 200)
        self.assertFalse(User.objects.filter(email="weak@example.com").exists())
HA_EOF
  cat > "$STAGE/core/urls.py" <<'HA_EOF'
from django.urls import path

from . import views

app_name = "core"

urlpatterns = [
    path("", views.home, name="home"),
    path("how-it-works/", views.how_it_works, name="how"),
    path("emergency/", views.emergency, name="emergency"),
    path("for-providers/", views.for_providers, name="for_providers"),
    path("policies/", views.policies, name="policies"),
]
HA_EOF
  cat > "$STAGE/core/views.py" <<'HA_EOF'
from django.shortcuts import render

from care.models import CarePlan
from providers.models import Category, Provider, Service


def home(request):
    return render(request, "core/home.html", {
        "categories": Category.objects.filter(is_active=True),
        "plans": CarePlan.objects.filter(is_active=True)[:3],
        "packages": Service.objects.filter(is_active=True, is_package=True, provider__is_active=True,
                                           provider__category__slug__in=["diagnostics", "preventive-health"])
                    .select_related("provider")[:4],
        "featured": Provider.objects.filter(is_active=True, is_verified=True).select_related("category")[:4],
    })


def how_it_works(request):
    return render(request, "core/how_it_works.html")


def emergency(request):
    subs = []
    if request.user.is_authenticated:
        subs = request.user.care_subscriptions.filter(status="active").select_related("parent", "plan")
    return render(request, "core/emergency.html", {"subscriptions": subs})


def for_providers(request):
    return render(request, "core/for_providers.html")


def policies(request):
    return render(request, "core/policies.html")
HA_EOF
}

write_accounts() {
  mkdir -p "$STAGE/accounts" "$STAGE/accounts/migrations"
  cat > "$STAGE/accounts/__init__.py" <<'HA_EOF'
HA_EOF
  cat > "$STAGE/accounts/admin.py" <<'HA_EOF'
from django.contrib import admin

from .models import FamilyMember, Profile


@admin.register(Profile)
class ProfileAdmin(admin.ModelAdmin):
    list_display = ("user", "role", "phone", "country", "city")
    list_filter = ("role", "country")
    search_fields = ("user__email", "user__first_name", "user__last_name", "phone")
    filter_horizontal = ("saved_providers",)


@admin.register(FamilyMember)
class FamilyMemberAdmin(admin.ModelAdmin):
    list_display = ("name", "relation", "owner", "city", "phone")
    list_filter = ("relation", "city")
    search_fields = ("name", "owner__email", "phone")
HA_EOF
  cat > "$STAGE/accounts/apps.py" <<'HA_EOF'
from django.apps import AppConfig


class AccountsConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "accounts"
HA_EOF
  cat > "$STAGE/accounts/forms.py" <<'HA_EOF'
from django import forms
from django.contrib.auth import get_user_model
from django.contrib.auth.forms import UserCreationForm

from .models import FamilyMember, Profile

User = get_user_model()


class SignupForm(UserCreationForm):
    full_name = forms.CharField(max_length=120, label="Full name")
    email = forms.EmailField()
    phone = forms.CharField(max_length=20, label="Mobile number (with country code)")
    country = forms.CharField(max_length=60, initial="India", label="Country you live in")
    account_type = forms.ChoiceField(
        choices=[("consumer", "I'm booking care for myself or my family"), ("provider", "I'm a healthcare provider")],
        widget=forms.RadioSelect, initial="consumer",
    )
    whatsapp_opt_in = forms.BooleanField(required=False, label="Send me booking updates on WhatsApp")

    class Meta(UserCreationForm.Meta):
        model = User
        fields = ("email",)

    def clean_email(self):
        email = self.cleaned_data["email"].lower().strip()
        if User.objects.filter(username__iexact=email).exists() or User.objects.filter(email__iexact=email).exists():
            raise forms.ValidationError("An account with this email already exists. Try signing in.")
        return email

    def save(self, commit=True):
        user = super().save(commit=False)
        user.username = self.cleaned_data["email"]
        user.email = self.cleaned_data["email"]
        first, _, last = self.cleaned_data["full_name"].partition(" ")
        user.first_name, user.last_name = first, last
        if commit:
            user.save()
            profile, _ = Profile.objects.get_or_create(user=user)
            profile.phone = self.cleaned_data["phone"]
            profile.country = self.cleaned_data["country"]
            profile.whatsapp_opt_in = self.cleaned_data["whatsapp_opt_in"]
            profile.role = self.cleaned_data["account_type"]
            profile.save()
            if profile.role == Profile.Role.CONSUMER:
                FamilyMember.objects.create(owner=user, name=self.cleaned_data["full_name"], relation="self",
                                            phone=self.cleaned_data["phone"])
        return user


class FamilyMemberForm(forms.ModelForm):
    class Meta:
        model = FamilyMember
        fields = ["name", "relation", "date_of_birth", "gender", "phone", "address", "city",
                  "emergency_contact_name", "emergency_contact_phone", "medical_notes", "consent_share_updates"]
        widgets = {
            "date_of_birth": forms.DateInput(attrs={"type": "date"}),
            "address": forms.Textarea(attrs={"rows": 2}),
            "medical_notes": forms.Textarea(attrs={"rows": 3}),
        }


class ProfileForm(forms.ModelForm):
    first_name = forms.CharField(max_length=150, required=False)
    last_name = forms.CharField(max_length=150, required=False)

    class Meta:
        model = Profile
        fields = ["phone", "country", "city", "whatsapp_opt_in", "sms_opt_in"]
HA_EOF
  cat > "$STAGE/accounts/migrations/0001_initial.py" <<'HA_EOF'
# Generated by Django 5.1.15 on 2026-12-02 08:29

import django.db.models.deletion
from django.conf import settings
from django.db import migrations, models


class Migration(migrations.Migration):

    initial = True

    dependencies = [
        ("providers", "0001_initial"),
        migrations.swappable_dependency(settings.AUTH_USER_MODEL),
    ]

    operations = [
        migrations.CreateModel(
            name="FamilyMember",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True,
                        primary_key=True,
                        serialize=False,
                        verbose_name="ID",
                    ),
                ),
                ("name", models.CharField(max_length=120)),
                (
                    "relation",
                    models.CharField(
                        choices=[
                            ("self", "Myself"),
                            ("father", "Father"),
                            ("mother", "Mother"),
                            ("spouse", "Spouse"),
                            ("child", "Child"),
                            ("grandparent", "Grandparent"),
                            ("other", "Other"),
                        ],
                        default="self",
                        max_length=20,
                    ),
                ),
                ("date_of_birth", models.DateField(blank=True, null=True)),
                (
                    "gender",
                    models.CharField(
                        choices=[
                            ("female", "Female"),
                            ("male", "Male"),
                            ("other", "Other"),
                            ("undisclosed", "Prefer not to say"),
                        ],
                        default="undisclosed",
                        max_length=20,
                    ),
                ),
                (
                    "phone",
                    models.CharField(
                        blank=True,
                        help_text="The patient's own phone, for local confirmations",
                        max_length=20,
                    ),
                ),
                (
                    "address",
                    models.TextField(blank=True, help_text="Needed for home visits"),
                ),
                ("city", models.CharField(blank=True, max_length=80)),
                (
                    "emergency_contact_name",
                    models.CharField(blank=True, max_length=120),
                ),
                (
                    "emergency_contact_phone",
                    models.CharField(blank=True, max_length=20),
                ),
                (
                    "medical_notes",
                    models.TextField(
                        blank=True,
                        help_text="Allergies, conditions, current medicines (shared only with booked providers)",
                    ),
                ),
                (
                    "consent_share_updates",
                    models.BooleanField(
                        default=True,
                        help_text="Patient agrees that service updates may be shared with the account holder",
                    ),
                ),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                (
                    "owner",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="family_members",
                        to=settings.AUTH_USER_MODEL,
                    ),
                ),
            ],
            options={
                "ordering": ["relation", "name"],
            },
        ),
        migrations.CreateModel(
            name="Profile",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True,
                        primary_key=True,
                        serialize=False,
                        verbose_name="ID",
                    ),
                ),
                (
                    "role",
                    models.CharField(
                        choices=[
                            ("consumer", "Patient / family"),
                            ("provider", "Healthcare provider"),
                            ("care_manager", "Care manager (Healthy Angel staff)"),
                        ],
                        default="consumer",
                        max_length=20,
                    ),
                ),
                ("phone", models.CharField(blank=True, max_length=20)),
                (
                    "country",
                    models.CharField(
                        blank=True,
                        help_text="Where the account holder lives",
                        max_length=60,
                    ),
                ),
                ("city", models.CharField(blank=True, max_length=80)),
                ("whatsapp_opt_in", models.BooleanField(default=False)),
                ("sms_opt_in", models.BooleanField(default=True)),
                (
                    "saved_providers",
                    models.ManyToManyField(
                        blank=True, related_name="saved_by", to="providers.provider"
                    ),
                ),
                (
                    "user",
                    models.OneToOneField(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="profile",
                        to=settings.AUTH_USER_MODEL,
                    ),
                ),
            ],
        ),
    ]
HA_EOF
  cat > "$STAGE/accounts/migrations/__init__.py" <<'HA_EOF'
HA_EOF
  cat > "$STAGE/accounts/models.py" <<'HA_EOF'
from django.conf import settings
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Profile(models.Model):
    class Role(models.TextChoices):
        CONSUMER = "consumer", "Patient / family"
        PROVIDER = "provider", "Healthcare provider"
        CARE_MANAGER = "care_manager", "Care manager (Healthy Angel staff)"

    user = models.OneToOneField(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="profile")
    role = models.CharField(max_length=20, choices=Role.choices, default=Role.CONSUMER)
    phone = models.CharField(max_length=20, blank=True)
    country = models.CharField(max_length=60, blank=True, help_text="Where the account holder lives")
    city = models.CharField(max_length=80, blank=True)
    whatsapp_opt_in = models.BooleanField(default=False)
    sms_opt_in = models.BooleanField(default=True)
    saved_providers = models.ManyToManyField("providers.Provider", blank=True, related_name="saved_by")

    def __str__(self):
        return f"{self.user} ({self.get_role_display()})"

    @property
    def is_care_manager(self):
        return self.role == self.Role.CARE_MANAGER or self.user.is_staff


@receiver(post_save, sender=settings.AUTH_USER_MODEL)
def create_profile(sender, instance, created, **kwargs):
    if created:
        Profile.objects.get_or_create(user=instance)


class FamilyMember(models.Model):
    """A patient profile. The account holder books for themselves or for family members."""

    class Relation(models.TextChoices):
        SELF = "self", "Myself"
        FATHER = "father", "Father"
        MOTHER = "mother", "Mother"
        SPOUSE = "spouse", "Spouse"
        CHILD = "child", "Child"
        GRANDPARENT = "grandparent", "Grandparent"
        OTHER = "other", "Other"

    class Gender(models.TextChoices):
        FEMALE = "female", "Female"
        MALE = "male", "Male"
        OTHER = "other", "Other"
        UNDISCLOSED = "undisclosed", "Prefer not to say"

    owner = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="family_members")
    name = models.CharField(max_length=120)
    relation = models.CharField(max_length=20, choices=Relation.choices, default=Relation.SELF)
    date_of_birth = models.DateField(null=True, blank=True)
    gender = models.CharField(max_length=20, choices=Gender.choices, default=Gender.UNDISCLOSED)
    phone = models.CharField(max_length=20, blank=True, help_text="The patient's own phone, for local confirmations")
    address = models.TextField(blank=True, help_text="Needed for home visits")
    city = models.CharField(max_length=80, blank=True)
    emergency_contact_name = models.CharField(max_length=120, blank=True)
    emergency_contact_phone = models.CharField(max_length=20, blank=True)
    medical_notes = models.TextField(blank=True, help_text="Allergies, conditions, current medicines (shared only with booked providers)")
    consent_share_updates = models.BooleanField(
        default=True, help_text="Patient agrees that service updates may be shared with the account holder"
    )
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["relation", "name"]

    def __str__(self):
        return f"{self.name} ({self.get_relation_display()})"
HA_EOF
  cat > "$STAGE/accounts/urls.py" <<'HA_EOF'
from django.urls import path

from . import views

app_name = "accounts"

urlpatterns = [
    path("", views.dashboard, name="dashboard"),
    path("signup/", views.signup, name="signup"),
    path("profile/", views.profile_edit, name="profile"),
    path("family/add/", views.family_edit, name="family_add"),
    path("family/<int:pk>/", views.family_edit, name="family_edit"),
    path("saved/<slug:slug>/", views.toggle_saved, name="toggle_saved"),
]
HA_EOF
  cat > "$STAGE/accounts/views.py" <<'HA_EOF'
from django.contrib import messages
from django.contrib.auth import login
from django.contrib.auth.decorators import login_required
from django.shortcuts import get_object_or_404, redirect, render
from django.utils import timezone
from django.views.decorators.http import require_POST

from bookings.models import Booking
from payments.models import Payment, Refund
from providers.models import Enquiry, Provider

from core.security import rate_limited, safe_next

from .forms import FamilyMemberForm, ProfileForm, SignupForm
from .models import FamilyMember


@rate_limited("signup", 10, 3600)
def signup(request):
    if request.user.is_authenticated:
        return redirect("accounts:dashboard")
    form = SignupForm(request.POST or None)
    if request.method == "POST" and form.is_valid():
        user = form.save()
        login(request, user)
        messages.success(request, "Welcome to Healthy Angel.")
        if user.profile.role == "provider":
            return redirect("providers:dash_setup")
        return redirect(safe_next(request, "accounts:dashboard"))
    return render(request, "accounts/signup.html", {"form": form})


@login_required
def dashboard(request):
    """My Healthcare: bookings, family, payments, care plans, enquiries, saved providers."""
    user = request.user
    if user.profile.role == "provider" and user.providers.exists() and not request.GET.get("personal"):
        return redirect("providers:dash")
    bookings = Booking.objects.filter(booked_by=user).select_related("provider", "service", "patient")
    now = timezone.now()
    upcoming = [b for b in bookings if b.is_active and (b.scheduled_start is None or b.scheduled_start >= now)]
    pending_payment = [b for b in bookings if b.status in (Booking.Status.CREATED, Booking.Status.PAYMENT_PENDING)]
    past = [b for b in bookings if b not in upcoming and b not in pending_payment][:20]
    payments = Payment.objects.filter(booking__booked_by=user) | Payment.objects.filter(subscription__subscriber=user)
    context = {
        "upcoming": upcoming,
        "pending_payment": pending_payment,
        "past": past,
        "family": user.family_members.all(),
        "payments": payments.distinct().select_related("booking", "subscription__plan")[:20],
        "refunds": Refund.objects.filter(payment__booking__booked_by=user).select_related("payment__booking")[:10],
        "subscriptions": user.care_subscriptions.select_related("plan", "parent"),
        "enquiries": Enquiry.objects.filter(user=user).select_related("provider")[:10],
        "saved": user.profile.saved_providers.filter(is_active=True),
        "tab": request.GET.get("tab", "bookings"),
    }
    return render(request, "accounts/dashboard.html", context)


@login_required
def family_edit(request, pk=None):
    member = get_object_or_404(FamilyMember, pk=pk, owner=request.user) if pk else None
    form = FamilyMemberForm(request.POST or None, instance=member)
    if request.method == "POST" and form.is_valid():
        obj = form.save(commit=False)
        obj.owner = request.user
        obj.save()
        messages.success(request, f"{obj.name} saved.")
        return redirect(safe_next(request, f"{redirect('accounts:dashboard').url}?tab=family"))
    return render(request, "accounts/family_form.html", {"form": form, "member": member})


@login_required
def profile_edit(request):
    profile = request.user.profile
    form = ProfileForm(request.POST or None, instance=profile,
                       initial={"first_name": request.user.first_name, "last_name": request.user.last_name})
    if request.method == "POST" and form.is_valid():
        form.save()
        request.user.first_name = form.cleaned_data["first_name"]
        request.user.last_name = form.cleaned_data["last_name"]
        request.user.save(update_fields=["first_name", "last_name"])
        messages.success(request, "Profile updated.")
        return redirect("accounts:dashboard")
    return render(request, "accounts/profile_form.html", {"form": form})


@login_required
@require_POST
def toggle_saved(request, slug):
    provider = get_object_or_404(Provider, slug=slug, is_active=True)
    saved = request.user.profile.saved_providers
    if saved.filter(pk=provider.pk).exists():
        saved.remove(provider)
        messages.info(request, f"Removed {provider.name} from saved providers.")
    else:
        saved.add(provider)
        messages.success(request, f"Saved {provider.name}.")
    return redirect(provider.get_absolute_url())
HA_EOF
}

write_providers() {
  mkdir -p "$STAGE/providers" "$STAGE/providers/migrations"
  cat > "$STAGE/providers/__init__.py" <<'HA_EOF'
HA_EOF
  cat > "$STAGE/providers/admin.py" <<'HA_EOF'
from django.contrib import admin
from django.utils import timezone

from .models import Category, Enquiry, Provider, ProviderPhoto, Service, Slot, TeamMember


@admin.register(Category)
class CategoryAdmin(admin.ModelAdmin):
    list_display = ("name", "slug", "order", "is_active")
    list_editable = ("order", "is_active")
    prepopulated_fields = {"slug": ("name",)}


class ServiceInline(admin.TabularInline):
    model = Service
    extra = 0
    fields = ("name", "price", "duration_minutes", "mode", "booking_mode", "is_package", "is_active")


class TeamInline(admin.TabularInline):
    model = TeamMember
    extra = 0


class PhotoInline(admin.TabularInline):
    model = ProviderPhoto
    extra = 0


@admin.register(Provider)
class ProviderAdmin(admin.ModelAdmin):
    list_display = ("name", "category", "city", "is_verified", "is_sponsored", "is_active", "owner")
    list_filter = ("is_verified", "is_sponsored", "is_active", "category", "district", "home_visit")
    search_fields = ("name", "city", "registration_number", "owner__email")
    inlines = [ServiceInline, TeamInline, PhotoInline]
    readonly_fields = ("verified_at", "created_at")
    actions = ["mark_verified", "remove_verified", "mark_sponsored", "remove_sponsored"]

    @admin.action(description="Mark as verified (registration checked)")
    def mark_verified(self, request, queryset):
        queryset.update(is_verified=True, verified_at=timezone.now())

    @admin.action(description="Remove verified badge")
    def remove_verified(self, request, queryset):
        queryset.update(is_verified=False, verified_at=None)

    @admin.action(description="Mark as sponsored")
    def mark_sponsored(self, request, queryset):
        queryset.update(is_sponsored=True)

    @admin.action(description="Remove sponsored")
    def remove_sponsored(self, request, queryset):
        queryset.update(is_sponsored=False)


@admin.register(Service)
class ServiceAdmin(admin.ModelAdmin):
    list_display = ("name", "provider", "price", "mode", "booking_mode", "is_active")
    list_filter = ("mode", "booking_mode", "is_package", "is_active")
    search_fields = ("name", "provider__name")


@admin.register(Slot)
class SlotAdmin(admin.ModelAdmin):
    list_display = ("provider", "service", "start", "is_booked", "is_blocked", "held_until")
    list_filter = ("is_booked", "is_blocked", "provider")
    date_hierarchy = "start"


@admin.register(Enquiry)
class EnquiryAdmin(admin.ModelAdmin):
    list_display = ("provider", "name", "email", "status", "created_at")
    list_filter = ("status",)
HA_EOF
  cat > "$STAGE/providers/apps.py" <<'HA_EOF'
from django.apps import AppConfig


class ProvidersConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "providers"
HA_EOF
  cat > "$STAGE/providers/forms.py" <<'HA_EOF'
from datetime import datetime, time, timedelta

from django import forms
from django.utils import timezone

from .models import Enquiry, Provider, Service


class EnquiryForm(forms.ModelForm):
    class Meta:
        model = Enquiry
        fields = ["name", "email", "phone", "message"]
        widgets = {"message": forms.Textarea(attrs={"rows": 4, "placeholder": "What would you like to ask?"})}


class ProviderProfileForm(forms.ModelForm):
    class Meta:
        model = Provider
        fields = ["name", "category", "specialities", "about", "address", "city", "district", "pincode", "phone",
                  "email", "website", "opening_hours", "languages", "facilities", "home_visit", "online_consult",
                  "wheelchair_access", "registration_number", "free_cancellation_hours", "partial_refund_hours",
                  "partial_refund_percent"]
        widgets = {"about": forms.Textarea(attrs={"rows": 4})}
        help_texts = {"registration_number": "Required for the Verified badge. Our team checks it before approval."}

    def clean(self):
        data = super().clean()
        free, partial = data.get("free_cancellation_hours"), data.get("partial_refund_hours")
        if free is not None and partial is not None and partial > free:
            self.add_error("partial_refund_hours", "Must be less than or equal to the free cancellation window.")
        return data


class ServiceForm(forms.ModelForm):
    class Meta:
        model = Service
        fields = ["name", "description", "duration_minutes", "price", "mode", "booking_mode", "is_package",
                  "preparation_instructions", "is_active", "order"]
        widgets = {"description": forms.Textarea(attrs={"rows": 3}),
                   "preparation_instructions": forms.Textarea(attrs={"rows": 2})}


class SlotGeneratorForm(forms.Form):
    WEEKDAYS = [(0, "Mon"), (1, "Tue"), (2, "Wed"), (3, "Thu"), (4, "Fri"), (5, "Sat"), (6, "Sun")]

    service = forms.ModelChoiceField(queryset=Service.objects.none(), required=False,
                                     empty_label="Any service (shared calendar)")
    start_date = forms.DateField(widget=forms.DateInput(attrs={"type": "date"}))
    end_date = forms.DateField(widget=forms.DateInput(attrs={"type": "date"}))
    day_start = forms.TimeField(initial=time(9, 0), widget=forms.TimeInput(attrs={"type": "time"}))
    day_end = forms.TimeField(initial=time(17, 0), widget=forms.TimeInput(attrs={"type": "time"}))
    slot_minutes = forms.IntegerField(min_value=10, max_value=480, initial=30)
    weekdays = forms.TypedMultipleChoiceField(choices=WEEKDAYS, coerce=int, initial=[0, 1, 2, 3, 4, 5],
                                              widget=forms.CheckboxSelectMultiple)

    def __init__(self, *args, provider=None, **kwargs):
        super().__init__(*args, **kwargs)
        if provider is not None:
            self.fields["service"].queryset = provider.services.filter(is_active=True)
        today = timezone.localdate()
        self.fields["start_date"].initial = today + timedelta(days=1)
        self.fields["end_date"].initial = today + timedelta(days=14)

    def clean(self):
        data = super().clean()
        if data.get("start_date") and data.get("end_date"):
            if data["end_date"] < data["start_date"]:
                raise forms.ValidationError("End date must be after start date.")
            if (data["end_date"] - data["start_date"]).days > 90:
                raise forms.ValidationError("Please generate at most 90 days at a time.")
        if data.get("day_start") and data.get("day_end") and data["day_end"] <= data["day_start"]:
            raise forms.ValidationError("Day end must be after day start.")
        return data

    def iter_slots(self):
        d = self.cleaned_data
        tz = timezone.get_current_timezone()
        day = d["start_date"]
        step = timedelta(minutes=d["slot_minutes"])
        while day <= d["end_date"]:
            if day.weekday() in d["weekdays"]:
                cur = timezone.make_aware(datetime.combine(day, d["day_start"]), tz)
                stop = timezone.make_aware(datetime.combine(day, d["day_end"]), tz)
                while cur + step <= stop:
                    yield cur, cur + step
                    cur += step
            day += timedelta(days=1)


class DeclineForm(forms.Form):
    reason = forms.CharField(max_length=200, required=False)


class ReviewResponseForm(forms.Form):
    response = forms.CharField(widget=forms.Textarea(attrs={"rows": 3}), max_length=1000)


class EnquiryReplyForm(forms.Form):
    reply = forms.CharField(widget=forms.Textarea(attrs={"rows": 3}), max_length=2000)
HA_EOF
  cat > "$STAGE/providers/migrations/0001_initial.py" <<'HA_EOF'
# Generated by Django 5.1.15 on 2026-12-02 08:29

import django.core.validators
import django.db.models.deletion
import providers.models
from decimal import Decimal
from django.conf import settings
from django.db import migrations, models


class Migration(migrations.Migration):

    initial = True

    dependencies = [
        migrations.swappable_dependency(settings.AUTH_USER_MODEL),
    ]

    operations = [
        migrations.CreateModel(
            name="Category",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True,
                        primary_key=True,
                        serialize=False,
                        verbose_name="ID",
                    ),
                ),
                ("name", models.CharField(max_length=80)),
                ("slug", models.SlugField(unique=True)),
                ("tagline", models.CharField(blank=True, max_length=120)),
                (
                    "icon",
                    models.CharField(
                        blank=True,
                        help_text="Icon key used by the templates",
                        max_length=40,
                    ),
                ),
                ("order", models.PositiveIntegerField(default=0)),
                ("is_active", models.BooleanField(default=True)),
            ],
            options={
                "verbose_name_plural": "categories",
                "ordering": ["order", "name"],
            },
        ),
        migrations.CreateModel(
            name="Provider",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True,
                        primary_key=True,
                        serialize=False,
                        verbose_name="ID",
                    ),
                ),
                ("name", models.CharField(max_length=160)),
                ("slug", models.SlugField(blank=True, max_length=180, unique=True)),
                (
                    "specialities",
                    models.CharField(
                        blank=True, help_text="Comma-separated", max_length=255
                    ),
                ),
                ("about", models.TextField(blank=True)),
                ("address", models.CharField(blank=True, max_length=255)),
                ("city", models.CharField(db_index=True, max_length=80)),
                ("district", models.CharField(blank=True, max_length=80)),
                ("pincode", models.CharField(blank=True, max_length=10)),
                ("phone", models.CharField(blank=True, max_length=20)),
                ("email", models.EmailField(blank=True, max_length=254)),
                ("website", models.URLField(blank=True)),
                ("opening_hours", models.CharField(blank=True, max_length=120)),
                (
                    "languages",
                    models.CharField(default="Malayalam, English", max_length=120),
                ),
                (
                    "facilities",
                    models.CharField(
                        blank=True,
                        help_text="Comma-separated, e.g. Wheelchair access, Parking",
                        max_length=255,
                    ),
                ),
                ("home_visit", models.BooleanField(default=False)),
                ("online_consult", models.BooleanField(default=False)),
                ("wheelchair_access", models.BooleanField(default=False)),
                (
                    "registration_number",
                    models.CharField(
                        blank=True,
                        help_text="Clinical establishment / council registration",
                        max_length=80,
                    ),
                ),
                ("is_verified", models.BooleanField(default=False)),
                ("verified_at", models.DateTimeField(blank=True, null=True)),
                ("verification_notes", models.TextField(blank=True)),
                (
                    "is_sponsored",
                    models.BooleanField(
                        default=False, help_text="Always shown with a 'Sponsored' label"
                    ),
                ),
                (
                    "commission_percent",
                    models.DecimalField(
                        decimal_places=2, default=Decimal("5"), max_digits=5
                    ),
                ),
                ("free_cancellation_hours", models.PositiveIntegerField(default=24)),
                ("partial_refund_hours", models.PositiveIntegerField(default=12)),
                (
                    "partial_refund_percent",
                    models.PositiveIntegerField(
                        default=50,
                        validators=[django.core.validators.MaxValueValidator(100)],
                    ),
                ),
                ("is_active", models.BooleanField(default=True)),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                (
                    "category",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.PROTECT,
                        related_name="providers",
                        to="providers.category",
                    ),
                ),
                (
                    "owner",
                    models.ForeignKey(
                        blank=True,
                        help_text="User account that manages this provider's dashboard",
                        null=True,
                        on_delete=django.db.models.deletion.SET_NULL,
                        related_name="providers",
                        to=settings.AUTH_USER_MODEL,
                    ),
                ),
            ],
            options={
                "ordering": ["-is_verified", "name"],
            },
        ),
        migrations.CreateModel(
            name="Enquiry",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True,
                        primary_key=True,
                        serialize=False,
                        verbose_name="ID",
                    ),
                ),
                ("name", models.CharField(max_length=120)),
                ("email", models.EmailField(max_length=254)),
                ("phone", models.CharField(blank=True, max_length=20)),
                ("message", models.TextField()),
                ("reply", models.TextField(blank=True)),
                (
                    "status",
                    models.CharField(
                        choices=[
                            ("new", "New"),
                            ("answered", "Answered"),
                            ("closed", "Closed"),
                        ],
                        default="new",
                        max_length=10,
                    ),
                ),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                (
                    "user",
                    models.ForeignKey(
                        blank=True,
                        null=True,
                        on_delete=django.db.models.deletion.SET_NULL,
                        to=settings.AUTH_USER_MODEL,
                    ),
                ),
                (
                    "provider",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="enquiries",
                        to="providers.provider",
                    ),
                ),
            ],
            options={
                "verbose_name_plural": "enquiries",
                "ordering": ["-created_at"],
            },
        ),
        migrations.CreateModel(
            name="ProviderPhoto",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True,
                        primary_key=True,
                        serialize=False,
                        verbose_name="ID",
                    ),
                ),
                (
                    "image",
                    models.FileField(
                        upload_to=providers.models.provider_photo_path,
                        validators=[
                            django.core.validators.FileExtensionValidator(
                                ["jpg", "jpeg", "png", "webp"]
                            )
                        ],
                    ),
                ),
                ("caption", models.CharField(blank=True, max_length=120)),
                ("order", models.PositiveIntegerField(default=0)),
                (
                    "provider",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="photos",
                        to="providers.provider",
                    ),
                ),
            ],
            options={
                "ordering": ["order", "id"],
            },
        ),
        migrations.CreateModel(
            name="Service",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True,
                        primary_key=True,
                        serialize=False,
                        verbose_name="ID",
                    ),
                ),
                ("name", models.CharField(max_length=160)),
                (
                    "description",
                    models.TextField(blank=True, help_text="Inclusions and exclusions"),
                ),
                ("duration_minutes", models.PositiveIntegerField(default=30)),
                (
                    "price",
                    models.DecimalField(
                        decimal_places=2,
                        max_digits=10,
                        validators=[
                            django.core.validators.MinValueValidator(Decimal("0"))
                        ],
                    ),
                ),
                (
                    "mode",
                    models.CharField(
                        choices=[
                            ("centre", "At the centre"),
                            ("home", "Home visit"),
                            ("online", "Online"),
                        ],
                        default="centre",
                        max_length=10,
                    ),
                ),
                (
                    "booking_mode",
                    models.CharField(
                        choices=[
                            ("instant", "Instant confirmation"),
                            ("request", "Request and confirm"),
                            ("enquiry", "Enquiry only"),
                        ],
                        default="instant",
                        max_length=10,
                    ),
                ),
                ("is_package", models.BooleanField(default=False)),
                (
                    "preparation_instructions",
                    models.TextField(
                        blank=True, help_text="Written by the provider, e.g. fasting"
                    ),
                ),
                ("is_active", models.BooleanField(default=True)),
                ("order", models.PositiveIntegerField(default=0)),
                (
                    "provider",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="services",
                        to="providers.provider",
                    ),
                ),
            ],
            options={
                "ordering": ["order", "price"],
            },
        ),
        migrations.CreateModel(
            name="TeamMember",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True,
                        primary_key=True,
                        serialize=False,
                        verbose_name="ID",
                    ),
                ),
                ("name", models.CharField(max_length=120)),
                ("qualification", models.CharField(blank=True, max_length=160)),
                ("speciality", models.CharField(blank=True, max_length=120)),
                (
                    "years_experience",
                    models.PositiveIntegerField(blank=True, null=True),
                ),
                ("registration_number", models.CharField(blank=True, max_length=80)),
                ("languages", models.CharField(blank=True, max_length=120)),
                (
                    "provider",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="team",
                        to="providers.provider",
                    ),
                ),
            ],
        ),
        migrations.CreateModel(
            name="Slot",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True,
                        primary_key=True,
                        serialize=False,
                        verbose_name="ID",
                    ),
                ),
                ("start", models.DateTimeField(db_index=True)),
                ("end", models.DateTimeField()),
                ("is_booked", models.BooleanField(default=False)),
                (
                    "is_blocked",
                    models.BooleanField(
                        default=False, help_text="Provider marked unavailable"
                    ),
                ),
                (
                    "held_until",
                    models.DateTimeField(
                        blank=True,
                        help_text="Held while a payment is in progress",
                        null=True,
                    ),
                ),
                (
                    "provider",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="slots",
                        to="providers.provider",
                    ),
                ),
                (
                    "service",
                    models.ForeignKey(
                        blank=True,
                        help_text="Leave empty if the slot can be used for any service",
                        null=True,
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="slots",
                        to="providers.service",
                    ),
                ),
            ],
            options={
                "ordering": ["start"],
                "constraints": [
                    models.UniqueConstraint(
                        fields=("provider", "service", "start"),
                        name="unique_provider_slot",
                    )
                ],
            },
        ),
    ]
HA_EOF
  cat > "$STAGE/providers/migrations/__init__.py" <<'HA_EOF'
HA_EOF
  cat > "$STAGE/providers/models.py" <<'HA_EOF'
from decimal import Decimal

from django.conf import settings
from django.core.validators import FileExtensionValidator, MaxValueValidator, MinValueValidator
from django.db import models
from django.urls import reverse
from django.utils import timezone
from django.utils.text import slugify


class Category(models.Model):
    name = models.CharField(max_length=80)
    slug = models.SlugField(unique=True)
    tagline = models.CharField(max_length=120, blank=True)
    icon = models.CharField(max_length=40, blank=True, help_text="Icon key used by the templates")
    order = models.PositiveIntegerField(default=0)
    is_active = models.BooleanField(default=True)

    class Meta:
        ordering = ["order", "name"]
        verbose_name_plural = "categories"

    def __str__(self):
        return self.name

    def get_absolute_url(self):
        return reverse("providers:search") + f"?category={self.slug}"


class Provider(models.Model):
    owner = models.ForeignKey(
        settings.AUTH_USER_MODEL, null=True, blank=True, on_delete=models.SET_NULL, related_name="providers",
        help_text="User account that manages this provider's dashboard",
    )
    name = models.CharField(max_length=160)
    slug = models.SlugField(unique=True, max_length=180, blank=True)
    category = models.ForeignKey(Category, on_delete=models.PROTECT, related_name="providers")
    specialities = models.CharField(max_length=255, blank=True, help_text="Comma-separated")
    about = models.TextField(blank=True)
    address = models.CharField(max_length=255, blank=True)
    city = models.CharField(max_length=80, db_index=True)
    district = models.CharField(max_length=80, blank=True)
    pincode = models.CharField(max_length=10, blank=True)
    phone = models.CharField(max_length=20, blank=True)
    email = models.EmailField(blank=True)
    website = models.URLField(blank=True)
    opening_hours = models.CharField(max_length=120, blank=True)
    languages = models.CharField(max_length=120, default="Malayalam, English")
    facilities = models.CharField(max_length=255, blank=True, help_text="Comma-separated, e.g. Wheelchair access, Parking")
    home_visit = models.BooleanField(default=False)
    online_consult = models.BooleanField(default=False)
    wheelchair_access = models.BooleanField(default=False)

    # Trust & verification
    registration_number = models.CharField(max_length=80, blank=True, help_text="Clinical establishment / council registration")
    is_verified = models.BooleanField(default=False)
    verified_at = models.DateTimeField(null=True, blank=True)
    verification_notes = models.TextField(blank=True)

    # Commercial
    is_sponsored = models.BooleanField(default=False, help_text="Always shown with a 'Sponsored' label")
    commission_percent = models.DecimalField(max_digits=5, decimal_places=2, default=settings.DEFAULT_COMMISSION_PERCENT)

    # Cancellation policy (shown before payment)
    free_cancellation_hours = models.PositiveIntegerField(default=24)
    partial_refund_hours = models.PositiveIntegerField(default=12)
    partial_refund_percent = models.PositiveIntegerField(default=50, validators=[MaxValueValidator(100)])

    is_active = models.BooleanField(default=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-is_verified", "name"]

    def __str__(self):
        return self.name

    def save(self, *args, **kwargs):
        if not self.slug:
            base = slugify(f"{self.name}-{self.city}")[:170] or "provider"
            slug, n = base, 2
            while Provider.objects.filter(slug=slug).exclude(pk=self.pk).exists():
                slug, n = f"{base}-{n}", n + 1
            self.slug = slug
        if self.is_verified and not self.verified_at:
            self.verified_at = timezone.now()
        super().save(*args, **kwargs)

    def get_absolute_url(self):
        return reverse("providers:detail", args=[self.slug])

    @property
    def initials(self):
        words = [w for w in self.name.split() if w[:1].isalpha()]
        return "".join(w[0] for w in words[:2]).upper() or "HA"

    @property
    def facility_list(self):
        return [f.strip() for f in self.facilities.split(",") if f.strip()]

    @property
    def speciality_list(self):
        return [f.strip() for f in self.specialities.split(",") if f.strip()]

    @property
    def starting_price(self):
        return self.services.filter(is_active=True).aggregate(m=models.Min("price"))["m"]

    @property
    def rating(self):
        from bookings.models import Review

        agg = Review.objects.filter(booking__provider=self, is_published=True).aggregate(
            avg=models.Avg("rating"), n=models.Count("id")
        )
        return (round(agg["avg"], 1) if agg["avg"] else None), agg["n"]

    def next_available_slots(self, limit=6, service=None):
        qs = self.slots.filter(start__gte=timezone.now(), is_booked=False, is_blocked=False)
        if service is not None:
            qs = qs.filter(models.Q(service=service) | models.Q(service__isnull=True))
        return qs.order_by("start")[:limit]

    def refund_percent(self, hours_before_start):
        """Refund percentage for a consumer cancellation made `hours_before_start` hours ahead."""
        if hours_before_start >= self.free_cancellation_hours:
            return 100
        if hours_before_start >= self.partial_refund_hours:
            return self.partial_refund_percent
        return 0

    @property
    def cancellation_summary(self):
        parts = [f"Free cancellation up to {self.free_cancellation_hours} hours before."]
        if self.partial_refund_percent:
            parts.append(
                f"{self.partial_refund_percent}% refund {self.partial_refund_hours}–{self.free_cancellation_hours} hours before."
            )
        parts.append(f"No refund less than {self.partial_refund_hours} hours before. Full refund if the provider cancels.")
        return " ".join(parts)


def provider_photo_path(instance, filename):
    return f"providers/{instance.provider_id}/{filename}"


class ProviderPhoto(models.Model):
    provider = models.ForeignKey(Provider, on_delete=models.CASCADE, related_name="photos")
    image = models.FileField(
        upload_to=provider_photo_path,
        validators=[FileExtensionValidator(["jpg", "jpeg", "png", "webp"])],
    )
    caption = models.CharField(max_length=120, blank=True)
    order = models.PositiveIntegerField(default=0)

    class Meta:
        ordering = ["order", "id"]


class TeamMember(models.Model):
    provider = models.ForeignKey(Provider, on_delete=models.CASCADE, related_name="team")
    name = models.CharField(max_length=120)
    qualification = models.CharField(max_length=160, blank=True)
    speciality = models.CharField(max_length=120, blank=True)
    years_experience = models.PositiveIntegerField(null=True, blank=True)
    registration_number = models.CharField(max_length=80, blank=True)
    languages = models.CharField(max_length=120, blank=True)

    def __str__(self):
        return self.name


class Service(models.Model):
    class Mode(models.TextChoices):
        CENTRE = "centre", "At the centre"
        HOME = "home", "Home visit"
        ONLINE = "online", "Online"

    class BookingMode(models.TextChoices):
        INSTANT = "instant", "Instant confirmation"
        REQUEST = "request", "Request and confirm"
        ENQUIRY = "enquiry", "Enquiry only"

    provider = models.ForeignKey(Provider, on_delete=models.CASCADE, related_name="services")
    name = models.CharField(max_length=160)
    description = models.TextField(blank=True, help_text="Inclusions and exclusions")
    duration_minutes = models.PositiveIntegerField(default=30)
    price = models.DecimalField(max_digits=10, decimal_places=2, validators=[MinValueValidator(Decimal("0"))])
    mode = models.CharField(max_length=10, choices=Mode.choices, default=Mode.CENTRE)
    booking_mode = models.CharField(max_length=10, choices=BookingMode.choices, default=BookingMode.INSTANT)
    is_package = models.BooleanField(default=False)
    preparation_instructions = models.TextField(blank=True, help_text="Written by the provider, e.g. fasting")
    is_active = models.BooleanField(default=True)
    order = models.PositiveIntegerField(default=0)

    class Meta:
        ordering = ["order", "price"]

    def __str__(self):
        return f"{self.name} — {self.provider.name}"

    @property
    def needs_slot(self):
        return self.booking_mode != self.BookingMode.ENQUIRY


class Slot(models.Model):
    provider = models.ForeignKey(Provider, on_delete=models.CASCADE, related_name="slots")
    service = models.ForeignKey(
        Service, null=True, blank=True, on_delete=models.CASCADE, related_name="slots",
        help_text="Leave empty if the slot can be used for any service",
    )
    start = models.DateTimeField(db_index=True)
    end = models.DateTimeField()
    is_booked = models.BooleanField(default=False)
    is_blocked = models.BooleanField(default=False, help_text="Provider marked unavailable")
    held_until = models.DateTimeField(null=True, blank=True, help_text="Held while a payment is in progress")

    class Meta:
        ordering = ["start"]
        constraints = [models.UniqueConstraint(fields=["provider", "service", "start"], name="unique_provider_slot")]

    def __str__(self):
        return f"{self.provider.name} @ {timezone.localtime(self.start):%d %b %H:%M}"

    @property
    def is_available(self):
        if self.is_booked or self.is_blocked or self.start <= timezone.now():
            return False
        return not (self.held_until and self.held_until > timezone.now())


class Enquiry(models.Model):
    class Status(models.TextChoices):
        NEW = "new", "New"
        ANSWERED = "answered", "Answered"
        CLOSED = "closed", "Closed"

    provider = models.ForeignKey(Provider, on_delete=models.CASCADE, related_name="enquiries")
    user = models.ForeignKey(settings.AUTH_USER_MODEL, null=True, blank=True, on_delete=models.SET_NULL)
    name = models.CharField(max_length=120)
    email = models.EmailField()
    phone = models.CharField(max_length=20, blank=True)
    message = models.TextField()
    reply = models.TextField(blank=True)
    status = models.CharField(max_length=10, choices=Status.choices, default=Status.NEW)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-created_at"]
        verbose_name_plural = "enquiries"

    def __str__(self):
        return f"Enquiry to {self.provider} from {self.name}"
HA_EOF
  cat > "$STAGE/providers/urls.py" <<'HA_EOF'
from django.urls import path

from . import views

app_name = "providers"

urlpatterns = [
    path("search/", views.search, name="search"),
    path("p/<slug:slug>/", views.detail, name="detail"),
    # Provider dashboard
    path("provider/", views.dash, name="dash"),
    path("provider/setup/", views.dash_setup, name="dash_setup"),
    path("provider/bookings/", views.dash_bookings, name="dash_bookings"),
    path("provider/bookings/<str:reference>/", views.dash_booking, name="dash_booking"),
    path("provider/bookings/<str:reference>/<str:action>/", views.dash_booking_action, name="dash_booking_action"),
    path("provider/services/", views.dash_services, name="dash_services"),
    path("provider/services/<int:pk>/", views.dash_services, name="dash_service_edit"),
    path("provider/slots/", views.dash_slots, name="dash_slots"),
    path("provider/slots/<int:pk>/toggle/", views.dash_slot_toggle, name="dash_slot_toggle"),
    path("provider/payments/", views.dash_payments, name="dash_payments"),
    path("provider/reviews/", views.dash_reviews, name="dash_reviews"),
    path("provider/enquiries/", views.dash_enquiries, name="dash_enquiries"),
]
HA_EOF
  cat > "$STAGE/providers/views.py" <<'HA_EOF'
from datetime import timedelta
from functools import wraps

from django.contrib import messages
from django.contrib.auth.decorators import login_required
from django.core.paginator import Paginator
from django.db.models import Min, Q
from django.shortcuts import get_object_or_404, redirect, render
from django.utils import timezone
from django.views.decorators.http import require_POST

from bookings import services as booking_services
from bookings.models import Booking, Review
from core import notify
from core.security import rate_limited

from .forms import (DeclineForm, EnquiryForm, EnquiryReplyForm, ProviderProfileForm, ReviewResponseForm,
                    ServiceForm, SlotGeneratorForm)
from .models import Category, Enquiry, Provider, Service, Slot

LANGUAGES = ["Malayalam", "English", "Hindi", "Tamil", "Arabic"]


def search(request):
    qs = Provider.objects.filter(is_active=True).select_related("category").annotate(min_price=Min("services__price", filter=Q(services__is_active=True) & ~Q(services__booking_mode="enquiry")))
    q = request.GET.get("q", "").strip()
    city = request.GET.get("city", "").strip()
    category = request.GET.get("category", "")
    filters = {k: request.GET.get(k) == "1" for k in ("verified", "home", "online", "wheelchair", "available")}
    lang = request.GET.get("lang", "")
    max_price = request.GET.get("max_price", "")

    if q:
        qs = qs.filter(Q(name__icontains=q) | Q(specialities__icontains=q) | Q(category__name__icontains=q)
                       | Q(services__name__icontains=q) | Q(about__icontains=q)).distinct()
    if city:
        qs = qs.filter(Q(city__icontains=city) | Q(district__icontains=city) | Q(address__icontains=city))
    if category:
        qs = qs.filter(category__slug=category)
    if filters["verified"]:
        qs = qs.filter(is_verified=True)
    if filters["home"]:
        qs = qs.filter(home_visit=True)
    if filters["online"]:
        qs = qs.filter(online_consult=True)
    if filters["wheelchair"]:
        qs = qs.filter(wheelchair_access=True)
    if lang:
        qs = qs.filter(languages__icontains=lang)
    if filters["available"]:
        soon = timezone.now() + timedelta(days=2)
        qs = qs.filter(slots__start__gt=timezone.now(), slots__start__lt=soon, slots__is_booked=False,
                       slots__is_blocked=False).distinct()
    if max_price.isdigit():
        qs = qs.filter(min_price__lte=int(max_price))

    sort = request.GET.get("sort", "relevance")
    if sort == "price":
        qs = qs.order_by("min_price", "name")
    else:  # relevance: verified first, then name. Sponsored listings are shown separately and labelled.
        qs = qs.order_by("-is_verified", "name")

    sponsored = []
    if request.GET.get("page", "1") == "1":
        sponsored = list(qs.filter(is_sponsored=True)[:2])
    page = Paginator(qs.exclude(pk__in=[p.pk for p in sponsored]), 10).get_page(request.GET.get("page"))
    return render(request, "providers/search.html", {
        "page": page, "sponsored": sponsored, "total": page.paginator.count + len(sponsored), "q": q, "city": city, "category": category,
        "categories": Category.objects.filter(is_active=True), "filters": filters, "lang": lang,
        "languages": LANGUAGES, "max_price": max_price, "sort": sort,
        "current_category": Category.objects.filter(slug=category).first() if category else None,
    })


@rate_limited("enquiry", 5, 3600)
def detail(request, slug):
    provider = get_object_or_404(Provider.objects.select_related("category"), slug=slug, is_active=True)
    initial = {}
    if request.user.is_authenticated:
        initial = {"name": request.user.get_full_name(), "email": request.user.email,
                   "phone": request.user.profile.phone}
    form = EnquiryForm(request.POST or None, initial=initial)
    if request.method == "POST" and form.is_valid():
        enquiry = form.save(commit=False)
        enquiry.provider = provider
        enquiry.user = request.user if request.user.is_authenticated else None
        enquiry.save()
        if provider.email:
            notify.send_email(provider.email, f"New enquiry from {enquiry.name}", "emails/provider_enquiry.txt",
                              {"enquiry": enquiry})
        messages.success(request, "Your enquiry has been sent. The provider will reply by email or phone.")
        return redirect(provider.get_absolute_url() + "#enquire")
    rating, review_count = provider.rating
    is_saved = request.user.is_authenticated and request.user.profile.saved_providers.filter(pk=provider.pk).exists()
    return render(request, "providers/detail.html", {
        "provider": provider, "services": provider.services.filter(is_active=True),
        "team": provider.team.all(), "photos": provider.photos.all(),
        "reviews": Review.objects.filter(booking__provider=provider, is_published=True).select_related("booking__patient")[:10],
        "rating": rating, "review_count": review_count, "slots": provider.next_available_slots(6),
        "form": form, "is_saved": is_saved,
    })


# ---------------------------------------------------------------- provider dashboard
def provider_required(view):
    @wraps(view)
    @login_required
    def wrapper(request, *args, **kwargs):
        provider = request.user.providers.first()
        if provider is None:
            if request.user.profile.role == "provider":
                return redirect("providers:dash_setup")
            messages.error(request, "That page is for healthcare providers.")
            return redirect("accounts:dashboard")
        request.provider = provider
        return view(request, *args, **kwargs)

    return wrapper


@login_required
def dash_setup(request):
    provider = request.user.providers.first()
    form = ProviderProfileForm(request.POST or None, instance=provider)
    if request.method == "POST" and form.is_valid():
        obj = form.save(commit=False)
        obj.owner = request.user
        if provider is None:
            obj.is_verified = False  # verification is done by Healthy Angel staff in the admin
        obj.save()
        if request.user.profile.role != "provider":
            request.user.profile.role = "provider"
            request.user.profile.save(update_fields=["role"])
        messages.success(request, "Provider profile saved. Our team will verify your registration before the Verified badge appears.")
        return redirect("providers:dash")
    return render(request, "providers/dash/setup.html", {"form": form, "provider": provider})


@provider_required
def dash(request):
    provider = request.provider
    bookings = provider.bookings.select_related("service", "patient", "booked_by")
    today = timezone.localdate()
    return render(request, "providers/dash/home.html", {
        "provider": provider, "active": "home",
        "summary": booking_services.provider_summary(provider),
        "pending": bookings.filter(status=Booking.Status.PAYMENT_SUCCESSFUL).order_by("scheduled_start"),
        "today": bookings.filter(scheduled_start__date=today).exclude(status__in=[Booking.Status.CREATED,
                 Booking.Status.PAYMENT_PENDING, Booking.Status.EXPIRED]).order_by("scheduled_start"),
        "upcoming": bookings.filter(status__in=[Booking.Status.CONFIRMED, Booking.Status.RESCHEDULED],
                                    scheduled_start__date__gt=today).order_by("scheduled_start")[:20],
        "enquiries": provider.enquiries.filter(status=Enquiry.Status.NEW)[:5],
    })


@provider_required
def dash_bookings(request):
    status = request.GET.get("status", "")
    qs = request.provider.bookings.select_related("service", "patient").exclude(
        status__in=[Booking.Status.CREATED, Booking.Status.PAYMENT_PENDING, Booking.Status.EXPIRED])
    if status:
        qs = qs.filter(status=status)
    page = Paginator(qs.order_by("-scheduled_start", "-created_at"), 25).get_page(request.GET.get("page"))
    return render(request, "providers/dash/bookings.html", {"provider": request.provider, "active": "bookings", "page": page,
                                                            "status": status, "statuses": Booking.Status.choices})


@provider_required
def dash_booking(request, reference):
    booking = get_object_or_404(Booking, reference=reference, provider=request.provider)
    return render(request, "providers/dash/booking.html", {"provider": request.provider, "active": "bookings", "booking": booking,
                                                           "decline_form": DeclineForm()})


@provider_required
@require_POST
def dash_booking_action(request, reference, action):
    booking = get_object_or_404(Booking, reference=reference, provider=request.provider)
    actions = {
        "accept": lambda: booking_services.provider_accept(booking, request.user),
        "decline": lambda: booking_services.provider_decline(booking, request.user, request.POST.get("reason", "")),
        "start": lambda: booking_services.mark_in_progress(booking, request.user),
        "complete": lambda: booking_services.mark_completed(booking, request.user),
        "no_show": lambda: booking_services.mark_no_show(booking, request.user),
        "cancel": lambda: booking_services.cancel_booking(booking, request.user, by_provider=True,
                                                          reason=request.POST.get("reason", "")),
    }
    if action not in actions:
        messages.error(request, "Unknown action.")
    else:
        try:
            actions[action]()
            messages.success(request, f"Booking {booking.reference} updated.")
        except booking_services.BookingError as exc:
            messages.error(request, str(exc))
    return redirect("providers:dash_booking", reference=booking.reference)


@provider_required
def dash_services(request, pk=None):
    service = get_object_or_404(Service, pk=pk, provider=request.provider) if pk else None
    form = ServiceForm(request.POST or None, instance=service)
    if request.method == "POST" and form.is_valid():
        obj = form.save(commit=False)
        obj.provider = request.provider
        obj.save()
        messages.success(request, f"Service “{obj.name}” saved.")
        return redirect("providers:dash_services")
    return render(request, "providers/dash/services.html", {
        "provider": request.provider, "active": "services", "services": request.provider.services.all(), "form": form, "editing": service})


@provider_required
def dash_slots(request):
    provider = request.provider
    form = SlotGeneratorForm(request.POST or None, provider=provider)
    if request.method == "POST" and form.is_valid():
        service = form.cleaned_data["service"]
        existing = set(provider.slots.filter(service=service).values_list("start", flat=True))
        new = [Slot(provider=provider, service=service, start=s, end=e) for s, e in form.iter_slots() if s not in existing]
        Slot.objects.bulk_create(new, ignore_conflicts=True)
        messages.success(request, f"{len(new)} time slots added.")
        return redirect("providers:dash_slots")
    upcoming = provider.slots.filter(start__gte=timezone.now()).select_related("service")[:200]
    return render(request, "providers/dash/slots.html", {"provider": provider, "active": "slots", "form": form, "slots": upcoming})


@provider_required
@require_POST
def dash_slot_toggle(request, pk):
    slot = get_object_or_404(Slot, pk=pk, provider=request.provider)
    if slot.is_booked:
        messages.error(request, "This slot is booked. Cancel or reschedule the booking first.")
    else:
        slot.is_blocked = not slot.is_blocked
        slot.save(update_fields=["is_blocked"])
    return redirect("providers:dash_slots")


@provider_required
def dash_payments(request):
    qs = request.provider.bookings.filter(status__in=[Booking.Status.COMPLETED, Booking.Status.NO_SHOW]).order_by("-completed_at")
    return render(request, "providers/dash/payments.html", {
        "provider": request.provider, "active": "payments", "rows": qs[:200], "summary": booking_services.provider_summary(request.provider)})


@provider_required
def dash_reviews(request):
    reviews = Review.objects.filter(booking__provider=request.provider).select_related("booking__patient")
    if request.method == "POST":
        review = get_object_or_404(reviews, pk=request.POST.get("review_id"))
        form = ReviewResponseForm(request.POST)
        if form.is_valid():
            review.provider_response = form.cleaned_data["response"]
            review.save(update_fields=["provider_response"])
            messages.success(request, "Response published.")
        return redirect("providers:dash_reviews")
    return render(request, "providers/dash/reviews.html", {"provider": request.provider, "active": "reviews", "reviews": reviews,
                                                           "form": ReviewResponseForm()})


@provider_required
def dash_enquiries(request):
    enquiries = request.provider.enquiries.all()
    if request.method == "POST":
        enquiry = get_object_or_404(enquiries, pk=request.POST.get("enquiry_id"))
        form = EnquiryReplyForm(request.POST)
        if form.is_valid():
            enquiry.reply = form.cleaned_data["reply"]
            enquiry.status = Enquiry.Status.ANSWERED
            enquiry.save(update_fields=["reply", "status"])
            notify.send_email(enquiry.email, f"Reply from {request.provider.name}", "emails/enquiry_reply.txt",
                              {"enquiry": enquiry})
            messages.success(request, "Reply sent.")
        return redirect("providers:dash_enquiries")
    return render(request, "providers/dash/enquiries.html", {"provider": request.provider, "active": "enquiries", "enquiries": enquiries,
                                                             "form": EnquiryReplyForm()})
HA_EOF
}

write_bookings() {
  mkdir -p "$STAGE/bookings" "$STAGE/bookings/migrations"
  cat > "$STAGE/bookings/__init__.py" <<'HA_EOF'
HA_EOF
  cat > "$STAGE/bookings/admin.py" <<'HA_EOF'
from django.contrib import admin

from .models import Booking, BookingEvent, Review


class EventInline(admin.TabularInline):
    model = BookingEvent
    extra = 0
    readonly_fields = ("status", "note", "actor", "created_at")
    can_delete = False


@admin.register(Booking)
class BookingAdmin(admin.ModelAdmin):
    list_display = ("reference", "service", "provider", "patient", "scheduled_start", "status", "total_amount",
                    "settlement_status")
    list_filter = ("status", "settlement_status", "provider__category")
    search_fields = ("reference", "patient__name", "booked_by__email", "provider__name")
    date_hierarchy = "created_at"
    readonly_fields = ("reference", "created_at", "confirmed_at", "completed_at", "cancelled_at")
    inlines = [EventInline]
    actions = ["mark_settled"]

    @admin.action(description="Mark provider settlement as paid")
    def mark_settled(self, request, queryset):
        queryset.filter(settlement_status="pending").update(settlement_status="settled")


@admin.register(Review)
class ReviewAdmin(admin.ModelAdmin):
    list_display = ("booking", "rating", "is_published", "created_at")
    list_filter = ("is_published", "rating")
    list_editable = ("is_published",)
HA_EOF
  cat > "$STAGE/bookings/apps.py" <<'HA_EOF'
from django.apps import AppConfig


class BookingsConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "bookings"
HA_EOF
  cat > "$STAGE/bookings/forms.py" <<'HA_EOF'
from django import forms

from .models import Review


class ReviewForm(forms.ModelForm):
    rating = forms.TypedChoiceField(choices=[(i, f"{i} ★") for i in range(5, 0, -1)], coerce=int,
                                    widget=forms.RadioSelect, label="Overall experience")

    class Meta:
        model = Review
        fields = ["rating", "delivered_as_booked", "punctual", "staff_helpful", "facility_clean", "comment"]
        labels = {
            "delivered_as_booked": "Was the service delivered as booked?",
            "punctual": "Was the provider on time?",
            "staff_helpful": "Were the staff helpful?",
            "facility_clean": "Was the facility clean (or the visit tidy)?",
        }
        widgets = {"comment": forms.Textarea(attrs={"rows": 4, "placeholder": "Tell others about the experience. Please don't include medical details."})}
HA_EOF
  cat > "$STAGE/bookings/migrations/0001_initial.py" <<'HA_EOF'
# Generated by Django 5.1.15 on 2026-12-02 08:29

import django.core.validators
import django.db.models.deletion
from django.conf import settings
from django.db import migrations, models


class Migration(migrations.Migration):

    initial = True

    dependencies = [
        ("accounts", "0001_initial"),
        ("providers", "0001_initial"),
        migrations.swappable_dependency(settings.AUTH_USER_MODEL),
    ]

    operations = [
        migrations.CreateModel(
            name="Booking",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True,
                        primary_key=True,
                        serialize=False,
                        verbose_name="ID",
                    ),
                ),
                (
                    "reference",
                    models.CharField(editable=False, max_length=20, unique=True),
                ),
                ("scheduled_start", models.DateTimeField(blank=True, null=True)),
                (
                    "status",
                    models.CharField(
                        choices=[
                            ("created", "Booking created"),
                            ("payment_pending", "Payment pending"),
                            (
                                "payment_successful",
                                "Paid — awaiting provider confirmation",
                            ),
                            ("confirmed", "Booking confirmed"),
                            ("in_progress", "Service in progress"),
                            ("completed", "Service completed"),
                            ("cancelled", "Cancelled"),
                            ("rescheduled", "Rescheduled"),
                            ("refund_pending", "Refund pending"),
                            ("refunded", "Refunded"),
                            ("provider_declined", "Provider declined"),
                            ("no_show", "No-show"),
                            ("expired", "Payment not completed"),
                        ],
                        db_index=True,
                        default="created",
                        max_length=24,
                    ),
                ),
                ("home_address", models.TextField(blank=True)),
                (
                    "notes",
                    models.TextField(blank=True, help_text="Notes for the provider"),
                ),
                ("service_fee", models.DecimalField(decimal_places=2, max_digits=10)),
                (
                    "platform_fee",
                    models.DecimalField(decimal_places=2, default=0, max_digits=10),
                ),
                (
                    "tax_amount",
                    models.DecimalField(decimal_places=2, default=0, max_digits=10),
                ),
                ("total_amount", models.DecimalField(decimal_places=2, max_digits=10)),
                (
                    "commission_amount",
                    models.DecimalField(decimal_places=2, default=0, max_digits=10),
                ),
                (
                    "provider_payable",
                    models.DecimalField(decimal_places=2, default=0, max_digits=10),
                ),
                (
                    "refund_amount",
                    models.DecimalField(decimal_places=2, default=0, max_digits=10),
                ),
                (
                    "settlement_status",
                    models.CharField(
                        choices=[
                            ("not_due", "Not due"),
                            ("pending", "Pending"),
                            ("settled", "Settled"),
                        ],
                        default="not_due",
                        max_length=10,
                    ),
                ),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("confirmed_at", models.DateTimeField(blank=True, null=True)),
                ("completed_at", models.DateTimeField(blank=True, null=True)),
                ("cancelled_at", models.DateTimeField(blank=True, null=True)),
                ("cancel_reason", models.CharField(blank=True, max_length=255)),
                ("reminder_24h_sent", models.BooleanField(default=False)),
                ("reminder_2h_sent", models.BooleanField(default=False)),
                (
                    "booked_by",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.PROTECT,
                        related_name="bookings",
                        to=settings.AUTH_USER_MODEL,
                    ),
                ),
                (
                    "patient",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.PROTECT,
                        related_name="bookings",
                        to="accounts.familymember",
                    ),
                ),
                (
                    "provider",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.PROTECT,
                        related_name="bookings",
                        to="providers.provider",
                    ),
                ),
                (
                    "service",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.PROTECT,
                        related_name="bookings",
                        to="providers.service",
                    ),
                ),
                (
                    "slot",
                    models.ForeignKey(
                        blank=True,
                        null=True,
                        on_delete=django.db.models.deletion.SET_NULL,
                        related_name="bookings",
                        to="providers.slot",
                    ),
                ),
            ],
            options={
                "ordering": ["-created_at"],
            },
        ),
        migrations.CreateModel(
            name="BookingEvent",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True,
                        primary_key=True,
                        serialize=False,
                        verbose_name="ID",
                    ),
                ),
                (
                    "status",
                    models.CharField(
                        choices=[
                            ("created", "Booking created"),
                            ("payment_pending", "Payment pending"),
                            (
                                "payment_successful",
                                "Paid — awaiting provider confirmation",
                            ),
                            ("confirmed", "Booking confirmed"),
                            ("in_progress", "Service in progress"),
                            ("completed", "Service completed"),
                            ("cancelled", "Cancelled"),
                            ("rescheduled", "Rescheduled"),
                            ("refund_pending", "Refund pending"),
                            ("refunded", "Refunded"),
                            ("provider_declined", "Provider declined"),
                            ("no_show", "No-show"),
                            ("expired", "Payment not completed"),
                        ],
                        max_length=24,
                    ),
                ),
                ("note", models.CharField(blank=True, max_length=255)),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                (
                    "actor",
                    models.ForeignKey(
                        blank=True,
                        null=True,
                        on_delete=django.db.models.deletion.SET_NULL,
                        to=settings.AUTH_USER_MODEL,
                    ),
                ),
                (
                    "booking",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="events",
                        to="bookings.booking",
                    ),
                ),
            ],
            options={
                "ordering": ["created_at", "id"],
            },
        ),
        migrations.CreateModel(
            name="Review",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True,
                        primary_key=True,
                        serialize=False,
                        verbose_name="ID",
                    ),
                ),
                (
                    "rating",
                    models.PositiveSmallIntegerField(
                        validators=[
                            django.core.validators.MinValueValidator(1),
                            django.core.validators.MaxValueValidator(5),
                        ]
                    ),
                ),
                ("delivered_as_booked", models.BooleanField(default=True)),
                ("punctual", models.BooleanField(default=True)),
                ("staff_helpful", models.BooleanField(default=True)),
                ("facility_clean", models.BooleanField(default=True)),
                (
                    "comment",
                    models.TextField(
                        blank=True, help_text="Please don't include medical details"
                    ),
                ),
                ("is_published", models.BooleanField(default=True)),
                ("provider_response", models.TextField(blank=True)),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                (
                    "booking",
                    models.OneToOneField(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="review",
                        to="bookings.booking",
                    ),
                ),
            ],
            options={
                "ordering": ["-created_at"],
            },
        ),
    ]
HA_EOF
  cat > "$STAGE/bookings/migrations/__init__.py" <<'HA_EOF'
HA_EOF
  cat > "$STAGE/bookings/models.py" <<'HA_EOF'
import uuid
from decimal import ROUND_HALF_UP, Decimal

from django.conf import settings
from django.core.validators import MaxValueValidator, MinValueValidator
from django.db import models, transaction
from django.urls import reverse
from django.utils import timezone

TWO_PLACES = Decimal("0.01")


def money(value):
    return Decimal(value).quantize(TWO_PLACES, rounding=ROUND_HALF_UP)


class Booking(models.Model):
    """One booked service. Statuses follow the booking lifecycle in the consumer-journey document."""

    class Status(models.TextChoices):
        CREATED = "created", "Booking created"
        PAYMENT_PENDING = "payment_pending", "Payment pending"
        PAYMENT_SUCCESSFUL = "payment_successful", "Paid — awaiting provider confirmation"
        CONFIRMED = "confirmed", "Booking confirmed"
        IN_PROGRESS = "in_progress", "Service in progress"
        COMPLETED = "completed", "Service completed"
        CANCELLED = "cancelled", "Cancelled"
        RESCHEDULED = "rescheduled", "Rescheduled"
        REFUND_PENDING = "refund_pending", "Refund pending"
        REFUNDED = "refunded", "Refunded"
        PROVIDER_DECLINED = "provider_declined", "Provider declined"
        NO_SHOW = "no_show", "No-show"
        EXPIRED = "expired", "Payment not completed"

    ACTIVE_STATUSES = {Status.PAYMENT_SUCCESSFUL, Status.CONFIRMED, Status.IN_PROGRESS, Status.RESCHEDULED}
    CANCELLABLE_STATUSES = {Status.CREATED, Status.PAYMENT_PENDING, Status.PAYMENT_SUCCESSFUL, Status.CONFIRMED, Status.RESCHEDULED}

    class Settlement(models.TextChoices):
        NOT_DUE = "not_due", "Not due"
        PENDING = "pending", "Pending"
        SETTLED = "settled", "Settled"

    reference = models.CharField(max_length=20, unique=True, editable=False)
    booked_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.PROTECT, related_name="bookings")
    patient = models.ForeignKey("accounts.FamilyMember", on_delete=models.PROTECT, related_name="bookings")
    provider = models.ForeignKey("providers.Provider", on_delete=models.PROTECT, related_name="bookings")
    service = models.ForeignKey("providers.Service", on_delete=models.PROTECT, related_name="bookings")
    slot = models.ForeignKey("providers.Slot", null=True, blank=True, on_delete=models.SET_NULL, related_name="bookings")
    scheduled_start = models.DateTimeField(null=True, blank=True)
    status = models.CharField(max_length=24, choices=Status.choices, default=Status.CREATED, db_index=True)

    home_address = models.TextField(blank=True)
    notes = models.TextField(blank=True, help_text="Notes for the provider")

    # Money (INR)
    service_fee = models.DecimalField(max_digits=10, decimal_places=2)
    platform_fee = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    tax_amount = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    total_amount = models.DecimalField(max_digits=10, decimal_places=2)
    commission_amount = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    provider_payable = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    refund_amount = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    settlement_status = models.CharField(max_length=10, choices=Settlement.choices, default=Settlement.NOT_DUE)

    created_at = models.DateTimeField(auto_now_add=True)
    confirmed_at = models.DateTimeField(null=True, blank=True)
    completed_at = models.DateTimeField(null=True, blank=True)
    cancelled_at = models.DateTimeField(null=True, blank=True)
    cancel_reason = models.CharField(max_length=255, blank=True)
    reminder_24h_sent = models.BooleanField(default=False)
    reminder_2h_sent = models.BooleanField(default=False)

    class Meta:
        ordering = ["-created_at"]

    def __str__(self):
        return f"{self.reference} · {self.service.name} for {self.patient.name}"

    def get_absolute_url(self):
        return reverse("bookings:detail", args=[self.reference])

    # ---- creation -------------------------------------------------------
    @staticmethod
    def price_breakdown(service):
        service_fee = money(service.price)
        platform_fee = money(settings.PLATFORM_FEE)
        tax = money(platform_fee * settings.PLATFORM_FEE_TAX_RATE)
        total = service_fee + platform_fee + tax
        commission = money(service_fee * service.provider.commission_percent / Decimal(100))
        return {
            "service_fee": service_fee,
            "platform_fee": platform_fee,
            "tax_amount": tax,
            "total_amount": total,
            "commission_amount": commission,
            "provider_payable": service_fee - commission,
        }

    def save(self, *args, **kwargs):
        creating = self._state.adding and not self.reference
        if creating:
            self.reference = f"TMP-{uuid.uuid4().hex[:14]}"
        super().save(*args, **kwargs)
        if creating:
            year = timezone.localtime(self.created_at).year
            self.reference = f"HA-{year}-{self.pk:06d}"
            super().save(update_fields=["reference"])

    # ---- lifecycle ------------------------------------------------------
    def log(self, status=None, note="", actor=None):
        BookingEvent.objects.create(booking=self, status=status or self.status, note=note, actor=actor)

    def set_status(self, status, note="", actor=None, **extra_fields):
        self.status = status
        fields = ["status"]
        for k, v in extra_fields.items():
            setattr(self, k, v)
            fields.append(k)
        self.save(update_fields=fields)
        self.log(status, note, actor)

    @property
    def is_active(self):
        return self.status in self.ACTIVE_STATUSES

    @property
    def is_upcoming(self):
        return self.is_active and (self.scheduled_start is None or self.scheduled_start >= timezone.now())

    @property
    def can_cancel(self):
        if self.status not in self.CANCELLABLE_STATUSES:
            return False
        return self.scheduled_start is None or self.scheduled_start > timezone.now()

    @property
    def is_paid(self):
        return self.payments.filter(status="paid").exists()

    def hours_until_start(self, now=None):
        if not self.scheduled_start:
            return 10_000
        now = now or timezone.now()
        return (self.scheduled_start - now).total_seconds() / 3600

    def cancellation_refund(self, by_provider=False, now=None):
        """Amount refunded if cancelled now. Provider cancellations always refund in full."""
        if not self.is_paid:
            return Decimal("0.00")
        if by_provider:
            return self.total_amount
        pct = self.provider.refund_percent(self.hours_until_start(now))
        if pct == 100:
            return self.total_amount
        # Partial refunds apply to the service fee; platform fee and its tax are not refunded.
        return money(self.service_fee * Decimal(pct) / Decimal(100))

    def release_slot(self):
        if self.slot_id:
            from providers.models import Slot

            with transaction.atomic():
                slot = Slot.objects.select_for_update().get(pk=self.slot_id)
                slot.is_booked = False
                slot.held_until = None
                slot.save(update_fields=["is_booked", "held_until"])


class BookingEvent(models.Model):
    booking = models.ForeignKey(Booking, on_delete=models.CASCADE, related_name="events")
    status = models.CharField(max_length=24, choices=Booking.Status.choices)
    note = models.CharField(max_length=255, blank=True)
    actor = models.ForeignKey(settings.AUTH_USER_MODEL, null=True, blank=True, on_delete=models.SET_NULL)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["created_at", "id"]


class Review(models.Model):
    booking = models.OneToOneField(Booking, on_delete=models.CASCADE, related_name="review")
    rating = models.PositiveSmallIntegerField(validators=[MinValueValidator(1), MaxValueValidator(5)])
    delivered_as_booked = models.BooleanField(default=True)
    punctual = models.BooleanField(default=True)
    staff_helpful = models.BooleanField(default=True)
    facility_clean = models.BooleanField(default=True)
    comment = models.TextField(blank=True, help_text="Please don't include medical details")
    is_published = models.BooleanField(default=True)
    provider_response = models.TextField(blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-created_at"]

    def __str__(self):
        return f"{self.rating}★ for {self.booking.provider}"

    @property
    def reviewer_label(self):
        relation = self.booking.patient.relation
        if relation == "self":
            return "Verified patient"
        return f"Booked for {self.booking.patient.get_relation_display().lower()}"
HA_EOF
  cat > "$STAGE/bookings/services.py" <<'HA_EOF'
"""Booking lifecycle: create, pay, confirm, cancel, reschedule, complete."""
import logging
from datetime import timedelta
from decimal import Decimal

from django.conf import settings
from django.db import transaction
from django.utils import timezone

from core import notify
from providers.models import Service, Slot

from .models import Booking

logger = logging.getLogger(__name__)
S = Booking.Status


class BookingError(Exception):
    pass


def _lock_available_slot(slot_id, provider, service, ignore_hold_for=None):
    slot = Slot.objects.select_for_update().get(pk=slot_id)
    now = timezone.now()
    if slot.provider_id != provider.id or (slot.service_id and slot.service_id != service.id):
        raise BookingError("That time slot doesn't belong to this service.")
    if slot.is_booked or slot.is_blocked or slot.start <= now:
        raise BookingError("Sorry, that time slot is no longer available. Please choose another.")
    if slot.held_until and slot.held_until > now:
        holder = slot.bookings.filter(status__in=[S.CREATED, S.PAYMENT_PENDING]).order_by("-created_at").first()
        if not holder or holder.pk != ignore_hold_for:
            raise BookingError("Someone is completing a booking for that slot. Please choose another time.")
    return slot


@transaction.atomic
def create_booking(user, patient, service, slot_id=None, home_address="", notes=""):
    if patient.owner_id != user.id:
        raise BookingError("You can only book for people in your own family list.")
    if not service.is_active or not service.provider.is_active:
        raise BookingError("This service isn't available for booking right now.")
    if service.booking_mode == Service.BookingMode.ENQUIRY:
        raise BookingError("This service is enquiry-only. Please send an enquiry to the provider.")
    if service.mode == Service.Mode.HOME and not (home_address or patient.address):
        raise BookingError("Please give the address for the home visit.")

    slot = None
    if slot_id:
        slot = _lock_available_slot(slot_id, service.provider, service)
    elif service.booking_mode == Service.BookingMode.INSTANT:
        raise BookingError("Please choose a date and time.")

    booking = Booking.objects.create(
        booked_by=user,
        patient=patient,
        provider=service.provider,
        service=service,
        slot=slot,
        scheduled_start=slot.start if slot else None,
        home_address=home_address or (patient.address if service.mode == Service.Mode.HOME else ""),
        notes=notes,
        **Booking.price_breakdown(service),
    )
    if slot:
        slot.held_until = timezone.now() + timedelta(minutes=settings.SLOT_HOLD_MINUTES)
        slot.save(update_fields=["held_until"])
    booking.log(S.CREATED, "Booking created", user)
    return booking


def on_payment_success(booking):
    """Called once a payment for this booking is verified server-side."""
    with transaction.atomic():
        booking = Booking.objects.select_for_update().get(pk=booking.pk)
        if booking.status not in (S.CREATED, S.PAYMENT_PENDING, S.EXPIRED):
            return booking  # already processed (idempotent)
        slot_ok = True
        if booking.slot_id:
            slot = Slot.objects.select_for_update().get(pk=booking.slot_id)
            taken_by_other = slot.is_booked or slot.bookings.exclude(pk=booking.pk).filter(status__in=Booking.ACTIVE_STATUSES).exists()
            if taken_by_other or slot.is_blocked:
                slot_ok = False
            else:
                slot.is_booked, slot.held_until = True, None
                slot.save(update_fields=["is_booked", "held_until"])
        if slot_ok:
            booking.set_status(S.PAYMENT_SUCCESSFUL, "Payment verified")
            if booking.service.booking_mode == Service.BookingMode.INSTANT:
                booking.set_status(S.CONFIRMED, "Slot confirmed", confirmed_at=timezone.now())
    if not slot_ok:
        # Payment received but the booking failed -> full refund.
        from payments.services import refund_booking

        booking.set_status(S.CANCELLED, "Slot was no longer available after payment", cancelled_at=timezone.now(),
                           cancel_reason="Slot unavailable after payment")
        refund_booking(booking, booking.total_amount, "Slot unavailable after payment")
        notify.booking_status_changed(booking, "We couldn't confirm your slot — full refund started")
        return booking
    if booking.status == S.CONFIRMED:
        notify.booking_confirmed(booking)
    else:
        notify.booking_requested(booking)
    return booking


def on_payment_failed(booking, reason=""):
    if booking.status in (S.CREATED, S.PAYMENT_PENDING):
        booking.log(S.PAYMENT_PENDING, f"Payment failed: {reason}"[:255])


def cancel_booking(booking, actor, by_provider=False, reason=""):
    if not booking.can_cancel and not by_provider:
        raise BookingError("This booking can no longer be cancelled online. Please contact support.")
    refund = booking.cancellation_refund(by_provider=by_provider)
    was_paid = booking.is_paid
    booking.release_slot()
    label = "Cancelled by provider" if by_provider else "Cancelled by customer"
    booking.set_status(S.CANCELLED, f"{label}. {reason}".strip(), actor, cancelled_at=timezone.now(),
                       cancel_reason=reason[:255])
    if was_paid and refund > 0:
        from payments.services import refund_booking

        refund_booking(booking, refund, label)
    notify.booking_status_changed(booking, "Your booking has been cancelled")
    return refund


def provider_accept(booking, actor):
    if booking.status != S.PAYMENT_SUCCESSFUL:
        raise BookingError("Only paid requests waiting for confirmation can be accepted.")
    booking.set_status(S.CONFIRMED, "Accepted by provider", actor, confirmed_at=timezone.now())
    notify.booking_confirmed(booking)


def provider_decline(booking, actor, reason=""):
    if booking.status not in (S.PAYMENT_SUCCESSFUL, S.CONFIRMED):
        raise BookingError("This booking can't be declined.")
    booking.release_slot()
    booking.set_status(S.PROVIDER_DECLINED, reason or "Declined by provider", actor)
    from payments.services import refund_booking

    refund_booking(booking, booking.total_amount, "Provider declined")
    notify.booking_status_changed(booking, "The provider couldn't take this booking — full refund started")


def mark_in_progress(booking, actor):
    if booking.status != S.CONFIRMED:
        raise BookingError("Only confirmed bookings can be started.")
    booking.set_status(S.IN_PROGRESS, "Service started", actor)


def mark_completed(booking, actor):
    if booking.status not in (S.CONFIRMED, S.IN_PROGRESS):
        raise BookingError("Only confirmed bookings can be completed.")
    booking.set_status(S.COMPLETED, "Service completed", actor, completed_at=timezone.now(),
                       settlement_status=Booking.Settlement.PENDING)
    notify.booking_status_changed(booking, "Service completed — how did it go?")


def mark_no_show(booking, actor):
    if booking.status != S.CONFIRMED:
        raise BookingError("Only confirmed bookings can be marked as no-show.")
    if booking.scheduled_start and booking.scheduled_start > timezone.now():
        raise BookingError("You can mark a no-show only after the appointment time.")
    booking.set_status(S.NO_SHOW, "Patient did not attend", actor, settlement_status=Booking.Settlement.PENDING)


@transaction.atomic
def reschedule(booking, new_slot_id, actor):
    if booking.status not in (S.CONFIRMED, S.PAYMENT_SUCCESSFUL, S.RESCHEDULED):
        raise BookingError("Only confirmed bookings can be rescheduled.")
    if not booking.can_cancel:
        raise BookingError("This booking can no longer be rescheduled online.")
    new_slot = _lock_available_slot(new_slot_id, booking.provider, booking.service)
    if booking.slot_id:
        old = Slot.objects.select_for_update().get(pk=booking.slot_id)
        old.is_booked, old.held_until = False, None
        old.save(update_fields=["is_booked", "held_until"])
    new_slot.is_booked, new_slot.held_until = True, None
    new_slot.save(update_fields=["is_booked", "held_until"])
    old_when = booking.scheduled_start
    booking.slot, booking.scheduled_start = new_slot, new_slot.start
    booking.reminder_24h_sent = booking.reminder_2h_sent = False
    booking.save(update_fields=["slot", "scheduled_start", "reminder_24h_sent", "reminder_2h_sent"])
    old_label = timezone.localtime(old_when).strftime("%d %b %H:%M") if old_when else "unscheduled"
    booking.log(S.RESCHEDULED, f"Moved from {old_label}", actor)
    transaction.on_commit(lambda: notify.booking_status_changed(booking, "Your booking has been rescheduled"))
    return booking


def expire_unpaid_holds():
    """Release slots held by bookings whose payment was never completed."""
    now = timezone.now()
    count = 0
    stale = Booking.objects.filter(status__in=[S.CREATED, S.PAYMENT_PENDING], slot__held_until__lt=now)
    for booking in stale.select_related("slot"):
        if booking.payments.filter(status="paid").exists():
            continue
        with transaction.atomic():
            slot = Slot.objects.select_for_update().get(pk=booking.slot_id)
            if not slot.is_booked:
                slot.held_until = None
                slot.save(update_fields=["held_until"])
            booking.set_status(S.EXPIRED, "Payment not completed in time; slot released")
            count += 1
    return count


def provider_summary(provider):
    from django.db.models import Count, Q, Sum

    today = timezone.localdate()
    qs = provider.bookings.all()
    return qs.aggregate(
        today=Count("id", filter=Q(scheduled_start__date=today, status__in=list(Booking.ACTIVE_STATUSES) + [S.COMPLETED])),
        pending=Count("id", filter=Q(status=S.PAYMENT_SUCCESSFUL)),
        completed=Count("id", filter=Q(status=S.COMPLETED)),
        value=Sum("service_fee", filter=Q(status__in=list(Booking.ACTIVE_STATUSES) + [S.COMPLETED])),
        payable=Sum("provider_payable", filter=Q(settlement_status=Booking.Settlement.PENDING)),
    )


@transaction.atomic
def refresh_hold(booking):
    """Before (re)starting payment, make sure the slot is still held for this booking."""
    if not booking.slot_id:
        return booking
    slot = _lock_available_slot(booking.slot_id, booking.provider, booking.service, ignore_hold_for=booking.pk)
    slot.held_until = timezone.now() + timedelta(minutes=settings.SLOT_HOLD_MINUTES)
    slot.save(update_fields=["held_until"])
    return booking
HA_EOF
  cat > "$STAGE/bookings/tests.py" <<'HA_EOF'
import hashlib
import hmac
import json
from datetime import timedelta
from decimal import Decimal

from django.contrib.auth import get_user_model
from django.test import TestCase, override_settings
from django.urls import reverse
from django.utils import timezone

from accounts.models import FamilyMember
from care.models import CarePlan, CareSubscription
from core.templatetags.ha import inr
from payments.gateways import DummyGateway
from payments.models import Payment
from payments.services import PaymentError, confirm_payment, start_payment
from providers.models import Category, Provider, Service, Slot

from . import services
from .models import Booking

User = get_user_model()
S = Booking.Status


class Base(TestCase):
    def setUp(self):
        self.user = User.objects.create_user("nri@example.com", "nri@example.com", "pw-12345-abc")
        self.other = User.objects.create_user("other@example.com", "other@example.com", "pw-12345-abc")
        self.mother = FamilyMember.objects.create(owner=self.user, name="Amma", relation="mother", address="Home", city="Thiruvalla")
        self.other_patient = FamilyMember.objects.create(owner=self.other, name="Other", relation="self")
        cat = Category.objects.create(name="Physiotherapy", slug="physiotherapy", icon="physio")
        self.owner = User.objects.create_user("clinic@example.com", "clinic@example.com", "pw-12345-abc")
        self.provider = Provider.objects.create(name="Physio Centre A", category=cat, city="Thiruvalla", is_verified=True,
                                                owner=self.owner, email="clinic@example.com")
        self.service = Service.objects.create(provider=self.provider, name="Assessment", price=Decimal("800"), duration_minutes=45)
        self.request_service = Service.objects.create(provider=self.provider, name="Home visit", price=Decimal("900"),
                                                      mode="home", booking_mode="request")
        self.slot = self.make_slot(hours=48)

    def make_slot(self, hours):
        start = timezone.now() + timedelta(hours=hours)
        return Slot.objects.create(provider=self.provider, start=start, end=start + timedelta(minutes=45))

    def pay(self, booking):
        payment = start_payment(booking=booking)
        gw = DummyGateway()
        pid = f"pay_{payment.pk}"
        confirm_payment(payment.gateway_order_id, pid, gw.sign(payment.gateway_order_id, pid))
        booking.refresh_from_db()
        return booking


class PricingTests(Base):
    def test_breakdown_and_reference(self):
        b = services.create_booking(self.user, self.mother, self.service, self.slot.pk)
        self.assertTrue(b.reference.startswith(f"HA-{timezone.localdate().year}-"))
        self.assertEqual(b.service_fee, Decimal("800.00"))
        self.assertEqual(b.platform_fee, Decimal("25.00"))
        self.assertEqual(b.tax_amount, Decimal("4.50"))
        self.assertEqual(b.total_amount, Decimal("829.50"))
        self.assertEqual(b.commission_amount, Decimal("40.00"))
        self.assertEqual(b.provider_payable, Decimal("760.00"))

    def test_inr_filter(self):
        self.assertEqual(inr(1499), "₹1,499")
        self.assertEqual(inr(Decimal("1234567.5")), "₹12,34,567.50")


class SlotTests(Base):
    def test_held_slot_cannot_be_double_booked(self):
        services.create_booking(self.user, self.mother, self.service, self.slot.pk)
        with self.assertRaises(services.BookingError):
            services.create_booking(self.other, self.other_patient, self.service, self.slot.pk)

    def test_cannot_book_for_someone_elses_family(self):
        with self.assertRaises(services.BookingError):
            services.create_booking(self.user, self.other_patient, self.service, self.slot.pk)

    def test_expired_hold_is_released(self):
        b = services.create_booking(self.user, self.mother, self.service, self.slot.pk)
        Slot.objects.filter(pk=self.slot.pk).update(held_until=timezone.now() - timedelta(minutes=1))
        self.assertEqual(services.expire_unpaid_holds(), 1)
        b.refresh_from_db()
        self.assertEqual(b.status, S.EXPIRED)
        services.create_booking(self.other, self.other_patient, self.service, self.slot.pk)  # now free


class PaymentFlowTests(Base):
    def test_instant_booking_confirmed_after_verified_payment(self):
        b = self.pay(services.create_booking(self.user, self.mother, self.service, self.slot.pk))
        self.assertEqual(b.status, S.CONFIRMED)
        self.slot.refresh_from_db()
        self.assertTrue(self.slot.is_booked)
        self.assertEqual(list(b.events.values_list("status", flat=True)),
                         [S.CREATED, S.PAYMENT_PENDING, S.PAYMENT_SUCCESSFUL, S.CONFIRMED])

    def test_bad_signature_rejected(self):
        b = services.create_booking(self.user, self.mother, self.service, self.slot.pk)
        payment = start_payment(booking=b)
        with self.assertRaises(PaymentError):
            confirm_payment(payment.gateway_order_id, "pay_x", "forged")
        payment.refresh_from_db()
        b.refresh_from_db()
        self.assertEqual(payment.status, Payment.Status.FAILED)
        self.assertEqual(b.status, S.PAYMENT_PENDING)

    def test_confirm_is_idempotent(self):
        b = services.create_booking(self.user, self.mother, self.service, self.slot.pk)
        payment = start_payment(booking=b)
        sig = DummyGateway().sign(payment.gateway_order_id, "pay_1")
        _, first = confirm_payment(payment.gateway_order_id, "pay_1", sig)
        _, second = confirm_payment(payment.gateway_order_id, "pay_1", sig)
        self.assertTrue(first)
        self.assertFalse(second)
        self.assertEqual(b.events.filter(status=S.CONFIRMED).count(), 1)

    def test_request_mode_accept_and_decline(self):
        b = self.pay(services.create_booking(self.user, self.mother, self.request_service, self.slot.pk))
        self.assertEqual(b.status, S.PAYMENT_SUCCESSFUL)
        services.provider_accept(b, self.owner)
        self.assertEqual(b.status, S.CONFIRMED)

        slot2 = self.make_slot(72)
        b2 = self.pay(services.create_booking(self.user, self.mother, self.request_service, slot2.pk))
        services.provider_decline(b2, self.owner, "Fully booked")
        b2.refresh_from_db()
        self.assertEqual(b2.status, S.REFUNDED)
        self.assertEqual(b2.refund_amount, b2.total_amount)
        slot2.refresh_from_db()
        self.assertFalse(slot2.is_booked)

    def test_payment_after_slot_taken_is_refunded(self):
        b = services.create_booking(self.user, self.mother, self.service, self.slot.pk)
        Slot.objects.filter(pk=self.slot.pk).update(is_booked=True)  # someone else got it
        b = self.pay(b)
        self.assertIn(b.status, (S.REFUNDED, S.REFUND_PENDING))
        self.assertEqual(b.refund_amount, b.total_amount)


class CancellationTests(Base):
    def test_full_refund_more_than_24h(self):
        b = self.pay(services.create_booking(self.user, self.mother, self.service, self.slot.pk))
        refund = services.cancel_booking(b, self.user)
        self.assertEqual(refund, b.total_amount)
        self.slot.refresh_from_db()
        self.assertFalse(self.slot.is_booked)

    def test_partial_refund_between_12_and_24h(self):
        slot = self.make_slot(18)
        b = self.pay(services.create_booking(self.user, self.mother, self.service, slot.pk))
        self.assertEqual(b.cancellation_refund(), Decimal("400.00"))

    def test_no_refund_under_12h(self):
        slot = self.make_slot(5)
        b = self.pay(services.create_booking(self.user, self.mother, self.service, slot.pk))
        self.assertEqual(b.cancellation_refund(), Decimal("0.00"))

    def test_reschedule(self):
        b = self.pay(services.create_booking(self.user, self.mother, self.service, self.slot.pk))
        new = self.make_slot(96)
        services.reschedule(b, new.pk, self.user)
        b.refresh_from_db()
        self.slot.refresh_from_db()
        new.refresh_from_db()
        self.assertEqual(b.slot_id, new.pk)
        self.assertFalse(self.slot.is_booked)
        self.assertTrue(new.is_booked)


@override_settings(PAYMENT_GATEWAY="razorpay", RAZORPAY_KEY_ID="rzp_test", RAZORPAY_KEY_SECRET="secret",
                   RAZORPAY_WEBHOOK_SECRET="whsec")
class WebhookTests(Base):
    def test_webhook_signature_and_capture(self):
        b = services.create_booking(self.user, self.mother, self.service, self.slot.pk)
        Payment.objects.create(booking=b, gateway="razorpay", gateway_order_id="order_ABC", amount=b.total_amount, status="pending")
        body = json.dumps({"event": "payment.captured", "payload": {"payment": {"entity": {
            "id": "pay_ABC", "order_id": "order_ABC", "method": "upi"}}}}).encode()
        url = reverse("payments:razorpay_webhook")
        bad = self.client.post(url, body, content_type="application/json", HTTP_X_RAZORPAY_SIGNATURE="nope")
        self.assertEqual(bad.status_code, 400)
        sig = hmac.new(b"whsec", body, hashlib.sha256).hexdigest()
        ok = self.client.post(url, body, content_type="application/json", HTTP_X_RAZORPAY_SIGNATURE=sig)
        self.assertEqual(ok.status_code, 200)
        b.refresh_from_db()
        self.assertEqual(b.status, S.CONFIRMED)


class PageTests(Base):
    def test_public_pages(self):
        for url in [reverse("core:home"), reverse("providers:search") + "?q=physio&city=Thiruvalla",
                    self.provider.get_absolute_url(), reverse("care:plans"), reverse("core:emergency"),
                    reverse("core:how"), reverse("core:for_providers"), reverse("core:policies"), reverse("login"),
                    reverse("accounts:signup")]:
            self.assertEqual(self.client.get(url).status_code, 200, url)

    def test_full_booking_flow_through_views(self):
        self.client.force_login(self.user)
        r = self.client.post(reverse("bookings:book", args=[self.service.pk]), {"patient": self.mother.pk, "slot": self.slot.pk})
        b = Booking.objects.get()
        self.assertRedirects(r, reverse("bookings:review", args=[b.reference]))
        self.assertContains(self.client.get(r.url), "₹829.50")
        r = self.client.post(reverse("payments:pay_booking", args=[b.reference]))
        self.assertContains(r, "Simulate successful payment")
        order = Payment.objects.get().gateway_order_id
        r = self.client.post(reverse("payments:dummy_complete", args=[order]), {"outcome": "success", "method": "upi"})
        b.refresh_from_db()
        self.assertEqual(b.status, S.CONFIRMED)
        self.assertContains(self.client.get(b.get_absolute_url()), "Booking confirmed")
        self.assertContains(self.client.get(reverse("accounts:dashboard")), b.reference)

    def test_provider_dashboard_access(self):
        self.client.force_login(self.owner)
        self.assertEqual(self.client.get(reverse("providers:dash")).status_code, 200)
        self.client.force_login(self.user)
        self.assertRedirects(self.client.get(reverse("providers:dash")), reverse("accounts:dashboard"),
                             fetch_redirect_response=False)

    def test_signup_creates_self_profile(self):
        r = self.client.post(reverse("accounts:signup"), {
            "full_name": "Anu Thomas", "email": "anu@example.com", "phone": "+44 7000 000000", "country": "UK",
            "account_type": "consumer", "password1": "Strong-pass-123", "password2": "Strong-pass-123"})
        self.assertEqual(r.status_code, 302)
        u = User.objects.get(email="anu@example.com")
        self.assertTrue(u.family_members.filter(relation="self").exists())


class CareTests(Base):
    def test_subscription_payment_activates(self):
        plan = CarePlan.objects.create(name="Care", slug="care", price_monthly=Decimal("9999"), features="x")
        sub = CareSubscription.objects.create(subscriber=self.user, parent=self.mother, plan=plan)
        payment = start_payment(subscription=sub)
        confirm_payment(payment.gateway_order_id, "pay_c", DummyGateway().sign(payment.gateway_order_id, "pay_c"))
        sub.refresh_from_db()
        self.assertEqual(sub.status, "active")
        self.assertEqual(sub.paid_until, timezone.localdate() + timedelta(days=30))

    def test_emergency_alert(self):
        plan = CarePlan.objects.create(name="Care", slug="care", price_monthly=Decimal("9999"), features="x")
        sub = CareSubscription.objects.create(subscriber=self.user, parent=self.mother, plan=plan, status="active")
        self.client.force_login(self.user)
        self.client.post(reverse("care:raise_alert", args=[sub.pk]), {"description": "Fell at home"})
        self.assertEqual(sub.alerts.count(), 1)
HA_EOF
  cat > "$STAGE/bookings/urls.py" <<'HA_EOF'
from django.urls import path

from . import views

app_name = "bookings"

urlpatterns = [
    path("new/<int:service_id>/", views.book, name="book"),
    path("<str:reference>/", views.detail, name="detail"),
    path("<str:reference>/review-and-pay/", views.review, name="review"),
    path("<str:reference>/cancel/", views.cancel, name="cancel"),
    path("<str:reference>/reschedule/", views.reschedule, name="reschedule"),
    path("<str:reference>/feedback/", views.write_review, name="feedback"),
]
HA_EOF
  cat > "$STAGE/bookings/views.py" <<'HA_EOF'
from collections import OrderedDict
from datetime import timedelta

from django.contrib import messages
from django.contrib.auth.decorators import login_required
from django.shortcuts import get_object_or_404, redirect, render
from django.utils import timezone

from accounts.models import FamilyMember
from providers.models import Service

from . import services
from .forms import ReviewForm
from .models import Booking


def _slots_by_day(provider, service, days=14):
    slots = provider.slots.filter(start__gt=timezone.now(), start__lt=timezone.now() + timedelta(days=days),
                                  is_booked=False, is_blocked=False)
    slots = slots.filter(service__isnull=True) | slots.filter(service=service)
    grouped = OrderedDict()
    for slot in slots.order_by("start"):
        if not slot.is_available:
            continue
        day = timezone.localtime(slot.start).date()
        grouped.setdefault(day, []).append(slot)
    return grouped


@login_required
def book(request, service_id):
    service = get_object_or_404(Service.objects.select_related("provider"), pk=service_id, is_active=True,
                                provider__is_active=True)
    family = request.user.family_members.all()
    if not family.exists():
        messages.info(request, "First, add the person this booking is for.")
        return redirect(f"{redirect('accounts:family_add').url}?next={request.path}")
    if service.booking_mode == Service.BookingMode.ENQUIRY:
        messages.info(request, "This service is arranged by enquiry. Send the provider a message below.")
        return redirect(service.provider.get_absolute_url() + "#enquire")

    selected_patient = request.POST.get("patient") or request.GET.get("for")
    if request.method == "POST":
        patient = get_object_or_404(FamilyMember, pk=request.POST.get("patient"), owner=request.user)
        try:
            booking = services.create_booking(
                request.user, patient, service, slot_id=request.POST.get("slot") or None,
                home_address=request.POST.get("home_address", "").strip(), notes=request.POST.get("notes", "").strip(),
            )
            return redirect("bookings:review", reference=booking.reference)
        except services.BookingError as exc:
            messages.error(request, str(exc))
    return render(request, "bookings/book.html", {
        "service": service, "provider": service.provider, "family": family,
        "selected_patient": str(selected_patient or family.first().pk),
        "days": _slots_by_day(service.provider, service), "selected_slot": request.POST.get("slot", ""),
        "is_home": service.mode == Service.Mode.HOME,
    })


@login_required
def review(request, reference):
    booking = get_object_or_404(Booking, reference=reference, booked_by=request.user)
    if booking.status not in (Booking.Status.CREATED, Booking.Status.PAYMENT_PENDING):
        return redirect(booking)
    return render(request, "bookings/review.html", {"booking": booking})


@login_required
def detail(request, reference):
    booking = get_object_or_404(Booking.objects.select_related("provider", "service", "patient"),
                                reference=reference, booked_by=request.user)
    return render(request, "bookings/detail.html", {
        "booking": booking, "events": booking.events.all(),
        "refunds": [r for p in booking.payments.all() for r in p.refunds.all()],
        "can_review": booking.status == Booking.Status.COMPLETED and not hasattr(booking, "review"),
        "just_paid": request.GET.get("paid") == "1",
    })


@login_required
def cancel(request, reference):
    booking = get_object_or_404(Booking, reference=reference, booked_by=request.user)
    if not booking.can_cancel:
        messages.error(request, "This booking can no longer be cancelled online. Please contact support.")
        return redirect(booking)
    refund = booking.cancellation_refund()
    if request.method == "POST":
        try:
            services.cancel_booking(booking, request.user, reason=request.POST.get("reason", ""))
            messages.success(request, "Booking cancelled." + (f" Refund of ₹{refund} started." if refund else ""))
        except services.BookingError as exc:
            messages.error(request, str(exc))
        return redirect(booking)
    return render(request, "bookings/cancel.html", {"booking": booking, "refund": refund})


@login_required
def reschedule(request, reference):
    booking = get_object_or_404(Booking, reference=reference, booked_by=request.user)
    if request.method == "POST":
        try:
            services.reschedule(booking, request.POST.get("slot"), request.user)
            messages.success(request, "Booking rescheduled. No extra payment needed.")
            return redirect(booking)
        except services.BookingError as exc:
            messages.error(request, str(exc))
    return render(request, "bookings/reschedule.html", {
        "booking": booking, "days": _slots_by_day(booking.provider, booking.service)})


@login_required
def write_review(request, reference):
    booking = get_object_or_404(Booking, reference=reference, booked_by=request.user, status=Booking.Status.COMPLETED)
    if hasattr(booking, "review"):
        messages.info(request, "You've already reviewed this booking.")
        return redirect(booking)
    form = ReviewForm(request.POST or None)
    if request.method == "POST" and form.is_valid():
        r = form.save(commit=False)
        r.booking = booking
        r.save()
        messages.success(request, "Thank you — your review is published.")
        return redirect(booking)
    return render(request, "bookings/review_form.html", {"booking": booking, "form": form})
HA_EOF
}

write_payments() {
  mkdir -p "$STAGE/payments" "$STAGE/payments/migrations"
  cat > "$STAGE/payments/__init__.py" <<'HA_EOF'
HA_EOF
  cat > "$STAGE/payments/admin.py" <<'HA_EOF'
from django.contrib import admin

from .models import Payment, Refund


class RefundInline(admin.TabularInline):
    model = Refund
    extra = 0


@admin.register(Payment)
class PaymentAdmin(admin.ModelAdmin):
    list_display = ("gateway_order_id", "purpose", "amount", "status", "gateway", "created_at", "verified_at")
    list_filter = ("status", "gateway")
    search_fields = ("gateway_order_id", "gateway_payment_id", "booking__reference")
    readonly_fields = ("raw_response", "created_at", "verified_at")
    inlines = [RefundInline]


@admin.register(Refund)
class RefundAdmin(admin.ModelAdmin):
    list_display = ("payment", "amount", "status", "gateway_refund_id", "created_at")
    list_filter = ("status",)
HA_EOF
  cat > "$STAGE/payments/apps.py" <<'HA_EOF'
from django.apps import AppConfig


class PaymentsConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "payments"
HA_EOF
  cat > "$STAGE/payments/gateways.py" <<'HA_EOF'
"""
Payment gateway adapters.

Both gateways share one interface so the rest of the platform never talks to a
provider SDK directly:

    create_order(amount, currency, receipt, notes) -> {"order_id": ..., ...}
    verify_signature(order_id, payment_id, signature) -> bool
    verify_webhook(raw_body: bytes, signature: str) -> bool
    refund(payment_id, amount, notes) -> {"refund_id": ..., "status": ...}

The *dummy* gateway is for development and demos: it signs payments with an
HMAC exactly as Razorpay does, so the server-side verification path is the same
code that runs in production.
"""
import hashlib
import hmac
import logging
import uuid
from decimal import Decimal

from django.conf import settings

logger = logging.getLogger(__name__)


class GatewayError(Exception):
    pass


def _hmac_sha256(secret: str, message: str) -> str:
    return hmac.new(secret.encode(), message.encode(), hashlib.sha256).hexdigest()


def to_subunits(amount: Decimal) -> int:
    """Rupees -> paise."""
    return int((Decimal(amount) * 100).quantize(Decimal("1")))


class BaseGateway:
    name = "base"
    supports_hosted_checkout = False

    def create_order(self, amount, currency="INR", receipt="", notes=None):
        raise NotImplementedError

    def verify_signature(self, order_id, payment_id, signature):
        raise NotImplementedError

    def verify_webhook(self, raw_body, signature):
        raise NotImplementedError

    def refund(self, payment_id, amount, notes=None):
        raise NotImplementedError


class DummyGateway(BaseGateway):
    name = "dummy"

    @property
    def secret(self):
        return settings.DUMMY_GATEWAY_SECRET

    def create_order(self, amount, currency="INR", receipt="", notes=None):
        return {"order_id": f"order_dummy_{uuid.uuid4().hex[:16]}", "amount": to_subunits(amount), "currency": currency}

    def sign(self, order_id, payment_id):
        return _hmac_sha256(self.secret, f"{order_id}|{payment_id}")

    def verify_signature(self, order_id, payment_id, signature):
        if not (order_id and payment_id and signature):
            return False
        return hmac.compare_digest(self.sign(order_id, payment_id), signature)

    def verify_webhook(self, raw_body, signature):
        expected = hmac.new(self.secret.encode(), raw_body, hashlib.sha256).hexdigest()
        return bool(signature) and hmac.compare_digest(expected, signature)

    def refund(self, payment_id, amount, notes=None):
        return {"refund_id": f"rfnd_dummy_{uuid.uuid4().hex[:12]}", "status": "processed"}


class RazorpayGateway(BaseGateway):
    """Razorpay Orders API + Checkout. Supports UPI, cards (incl. international), net banking, wallets."""

    name = "razorpay"
    api_base = "https://api.razorpay.com/v1"

    def __init__(self):
        if not (settings.RAZORPAY_KEY_ID and settings.RAZORPAY_KEY_SECRET):
            raise GatewayError("Razorpay keys are not configured (RAZORPAY_KEY_ID / RAZORPAY_KEY_SECRET).")
        self.key_id = settings.RAZORPAY_KEY_ID
        self.key_secret = settings.RAZORPAY_KEY_SECRET

    def _post(self, path, payload):
        import requests

        try:
            resp = requests.post(f"{self.api_base}{path}", json=payload, auth=(self.key_id, self.key_secret), timeout=20)
        except requests.RequestException as exc:  # network failure
            raise GatewayError(f"Could not reach Razorpay: {exc}") from exc
        if resp.status_code >= 400:
            logger.error("Razorpay error %s: %s", resp.status_code, resp.text[:500])
            raise GatewayError(f"Razorpay returned {resp.status_code}")
        return resp.json()

    def _get(self, path):
        import requests

        resp = requests.get(f"{self.api_base}{path}", auth=(self.key_id, self.key_secret), timeout=20)
        resp.raise_for_status()
        return resp.json()

    def create_order(self, amount, currency="INR", receipt="", notes=None):
        data = self._post("/orders", {"amount": to_subunits(amount), "currency": currency,
                                      "receipt": receipt[:40], "notes": notes or {}})
        return {"order_id": data["id"], "amount": data["amount"], "currency": data["currency"], "raw": data}

    def verify_signature(self, order_id, payment_id, signature):
        if not (order_id and payment_id and signature):
            return False
        expected = _hmac_sha256(self.key_secret, f"{order_id}|{payment_id}")
        return hmac.compare_digest(expected, signature)

    def verify_webhook(self, raw_body, signature):
        secret = settings.RAZORPAY_WEBHOOK_SECRET
        if not (secret and signature):
            return False
        expected = hmac.new(secret.encode(), raw_body, hashlib.sha256).hexdigest()
        return hmac.compare_digest(expected, signature)

    def fetch_payment(self, payment_id):
        return self._get(f"/payments/{payment_id}")

    def refund(self, payment_id, amount, notes=None):
        data = self._post(f"/payments/{payment_id}/refund", {"amount": to_subunits(amount), "notes": notes or {}})
        return {"refund_id": data.get("id", ""), "status": data.get("status", "pending"), "raw": data}


def test_payments_allowed():
    return settings.DEBUG or settings.ALLOW_TEST_PAYMENTS


def get_gateway(name=None):
    name = (name or settings.PAYMENT_GATEWAY).lower()
    if name == "razorpay":
        return RazorpayGateway()
    if not test_payments_allowed():
        raise GatewayError("Online payment is not available yet. Please contact Healthy Angel.")
    return DummyGateway()
HA_EOF
  cat > "$STAGE/payments/migrations/0001_initial.py" <<'HA_EOF'
# Generated by Django 5.1.15 on 2026-12-02 08:29

import django.db.models.deletion
from django.db import migrations, models


class Migration(migrations.Migration):

    initial = True

    dependencies = [
        ("bookings", "0001_initial"),
        ("care", "0001_initial"),
    ]

    operations = [
        migrations.CreateModel(
            name="Payment",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True,
                        primary_key=True,
                        serialize=False,
                        verbose_name="ID",
                    ),
                ),
                ("gateway", models.CharField(max_length=20)),
                ("gateway_order_id", models.CharField(max_length=80, unique=True)),
                (
                    "gateway_payment_id",
                    models.CharField(blank=True, max_length=80, null=True, unique=True),
                ),
                ("amount", models.DecimalField(decimal_places=2, max_digits=10)),
                ("currency", models.CharField(default="INR", max_length=3)),
                (
                    "status",
                    models.CharField(
                        choices=[
                            ("created", "Created"),
                            ("pending", "Pending"),
                            ("paid", "Paid"),
                            ("failed", "Failed"),
                            ("refunded", "Refunded"),
                            ("partially_refunded", "Partially refunded"),
                        ],
                        db_index=True,
                        default="created",
                        max_length=20,
                    ),
                ),
                ("method", models.CharField(blank=True, max_length=30)),
                (
                    "gateway_fee",
                    models.DecimalField(decimal_places=2, default=0, max_digits=10),
                ),
                ("raw_response", models.JSONField(blank=True, default=dict)),
                ("error_message", models.CharField(blank=True, max_length=255)),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("verified_at", models.DateTimeField(blank=True, null=True)),
                (
                    "booking",
                    models.ForeignKey(
                        blank=True,
                        null=True,
                        on_delete=django.db.models.deletion.PROTECT,
                        related_name="payments",
                        to="bookings.booking",
                    ),
                ),
                (
                    "subscription",
                    models.ForeignKey(
                        blank=True,
                        null=True,
                        on_delete=django.db.models.deletion.PROTECT,
                        related_name="payments",
                        to="care.caresubscription",
                    ),
                ),
            ],
            options={
                "ordering": ["-created_at"],
            },
        ),
        migrations.CreateModel(
            name="Refund",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True,
                        primary_key=True,
                        serialize=False,
                        verbose_name="ID",
                    ),
                ),
                ("amount", models.DecimalField(decimal_places=2, max_digits=10)),
                (
                    "status",
                    models.CharField(
                        choices=[
                            ("initiated", "Refund initiated"),
                            ("processing", "Processing"),
                            ("completed", "Completed"),
                            ("failed", "Failed"),
                        ],
                        default="initiated",
                        max_length=12,
                    ),
                ),
                ("gateway_refund_id", models.CharField(blank=True, max_length=80)),
                ("reason", models.CharField(blank=True, max_length=255)),
                ("expected_by", models.DateField(blank=True, null=True)),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                (
                    "payment",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.PROTECT,
                        related_name="refunds",
                        to="payments.payment",
                    ),
                ),
            ],
            options={
                "ordering": ["-created_at"],
            },
        ),
    ]
HA_EOF
  cat > "$STAGE/payments/migrations/__init__.py" <<'HA_EOF'
HA_EOF
  cat > "$STAGE/payments/models.py" <<'HA_EOF'
from django.db import models


class Payment(models.Model):
    class Status(models.TextChoices):
        CREATED = "created", "Created"
        PENDING = "pending", "Pending"
        PAID = "paid", "Paid"
        FAILED = "failed", "Failed"
        REFUNDED = "refunded", "Refunded"
        PARTIALLY_REFUNDED = "partially_refunded", "Partially refunded"

    booking = models.ForeignKey("bookings.Booking", null=True, blank=True, on_delete=models.PROTECT, related_name="payments")
    subscription = models.ForeignKey("care.CareSubscription", null=True, blank=True, on_delete=models.PROTECT, related_name="payments")
    gateway = models.CharField(max_length=20)
    gateway_order_id = models.CharField(max_length=80, unique=True)
    gateway_payment_id = models.CharField(max_length=80, unique=True, null=True, blank=True)
    amount = models.DecimalField(max_digits=10, decimal_places=2)
    currency = models.CharField(max_length=3, default="INR")
    status = models.CharField(max_length=20, choices=Status.choices, default=Status.CREATED, db_index=True)
    method = models.CharField(max_length=30, blank=True)
    gateway_fee = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    raw_response = models.JSONField(default=dict, blank=True)
    error_message = models.CharField(max_length=255, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    verified_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ["-created_at"]

    def __str__(self):
        return f"{self.gateway_order_id} · ₹{self.amount} · {self.status}"

    @property
    def purpose(self):
        if self.booking_id:
            return f"Booking {self.booking.reference}"
        if self.subscription_id:
            return f"Care plan · {self.subscription.plan.name}"
        return "Payment"


class Refund(models.Model):
    class Status(models.TextChoices):
        INITIATED = "initiated", "Refund initiated"
        PROCESSING = "processing", "Processing"
        COMPLETED = "completed", "Completed"
        FAILED = "failed", "Failed"

    payment = models.ForeignKey(Payment, on_delete=models.PROTECT, related_name="refunds")
    amount = models.DecimalField(max_digits=10, decimal_places=2)
    status = models.CharField(max_length=12, choices=Status.choices, default=Status.INITIATED)
    gateway_refund_id = models.CharField(max_length=80, blank=True)
    reason = models.CharField(max_length=255, blank=True)
    expected_by = models.DateField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ["-created_at"]

    def __str__(self):
        return f"Refund ₹{self.amount} on {self.payment.gateway_order_id}"
HA_EOF
  cat > "$STAGE/payments/services.py" <<'HA_EOF'
"""Payment orchestration. Payment status is only trusted after server-side verification."""
import logging
from datetime import timedelta

from django.db import IntegrityError, transaction
from django.utils import timezone

from .gateways import GatewayError, get_gateway
from .models import Payment, Refund

logger = logging.getLogger(__name__)


class PaymentError(Exception):
    pass


def start_payment(*, booking=None, subscription=None):
    """Create a gateway order and a local Payment record (status: pending)."""
    if booking is not None:
        amount, receipt = booking.total_amount, booking.reference
        notes = {"booking": booking.reference}
    elif subscription is not None:
        amount, receipt = subscription.plan.price_monthly, f"CARE-{subscription.pk}"
        notes = {"care_subscription": str(subscription.pk)}
    else:  # pragma: no cover
        raise ValueError("booking or subscription required")

    try:
        gateway = get_gateway()
        order = gateway.create_order(amount, "INR", receipt, notes)
    except GatewayError as exc:
        raise PaymentError(str(exc)) from exc
    payment = Payment.objects.create(
        booking=booking, subscription=subscription, gateway=gateway.name, gateway_order_id=order["order_id"],
        amount=amount, currency="INR", status=Payment.Status.PENDING, raw_response=order.get("raw", {}),
    )
    if booking is not None and booking.status == booking.Status.CREATED:
        booking.set_status(booking.Status.PAYMENT_PENDING, f"Payment started ({gateway.name})")
    return payment


def confirm_payment(order_id, payment_id, signature=None, *, trusted=False, method=""):
    """
    Verify and record a successful payment, then fulfil the booking/subscription.
    `trusted=True` is used only for webhooks whose body signature was already verified.
    Safe to call more than once for the same payment (idempotent).
    """
    with transaction.atomic():
        try:
            payment = Payment.objects.select_for_update().get(gateway_order_id=order_id)
        except Payment.DoesNotExist as exc:
            raise PaymentError("Unknown payment order.") from exc
        if payment.status in (Payment.Status.PAID, Payment.Status.REFUNDED, Payment.Status.PARTIALLY_REFUNDED):
            return payment, False
        try:
            gateway = get_gateway(payment.gateway)
        except GatewayError as exc:
            raise PaymentError(str(exc)) from exc
        if not trusted and not gateway.verify_signature(order_id, payment_id, signature):
            payment.status = Payment.Status.FAILED
            payment.error_message = "Signature verification failed"
            payment.save(update_fields=["status", "error_message"])
            verified = False
        else:
            verified = True
    if not verified:
        raise PaymentError("We could not verify this payment. If money was deducted it will be refunded automatically.")

    with transaction.atomic():
        payment = Payment.objects.select_for_update().get(pk=payment.pk)
        if payment.status == Payment.Status.PAID:  # a concurrent callback/webhook won the race
            return payment, False
        payment.gateway_payment_id = payment_id
        payment.status = Payment.Status.PAID
        payment.method = method[:30]
        payment.verified_at = timezone.now()
        try:
            with transaction.atomic():
                payment.save(update_fields=["gateway_payment_id", "status", "method", "verified_at"])
        except IntegrityError as exc:
            # Same gateway payment id already recorded against another order: duplicate.
            logger.warning("Duplicate gateway payment %s for order %s", payment_id, order_id)
            raise PaymentError("This payment was already recorded.") from exc

    _fulfil(payment)
    return payment, True


def _fulfil(payment):
    if payment.booking_id:
        from bookings.services import on_payment_success

        on_payment_success(payment.booking)
    elif payment.subscription_id:
        sub = payment.subscription
        sub.activate_period(30)
        from core import notify

        notify.send_email(sub.subscriber.email, f"Care plan active for {sub.parent.name}", "emails/care_activated.txt",
                          {"subscription": sub})


def mark_failed(order_id, reason=""):
    payment = Payment.objects.filter(gateway_order_id=order_id).first()
    if not payment or payment.status == Payment.Status.PAID:
        return payment
    payment.status = Payment.Status.FAILED
    payment.error_message = reason[:255]
    payment.save(update_fields=["status", "error_message"])
    if payment.booking_id:
        from bookings.services import on_payment_failed

        on_payment_failed(payment.booking, reason)
    return payment


def refund_booking(booking, amount, reason=""):
    """Refund `amount` (INR) of a booking's paid payment; updates booking status."""
    payment = booking.payments.filter(status=Payment.Status.PAID).first()
    if not payment or amount <= 0:
        return None
    refund = issue_refund(payment, amount, reason)
    booking.refund_amount = amount
    if refund.status == Refund.Status.COMPLETED:
        booking.set_status(booking.Status.REFUNDED, f"Refund ₹{amount} completed", refund_amount=amount)
    else:
        booking.set_status(booking.Status.REFUND_PENDING, f"Refund ₹{amount} initiated", refund_amount=amount)
    return refund


def issue_refund(payment, amount, reason=""):
    refund = Refund.objects.create(payment=payment, amount=amount, reason=reason[:255],
                                   expected_by=timezone.localdate() + timedelta(days=7))
    try:
        gateway = get_gateway(payment.gateway)
        result = gateway.refund(payment.gateway_payment_id, amount, {"reason": reason[:200]})
        refund.gateway_refund_id = result.get("refund_id", "")
        refund.status = Refund.Status.COMPLETED if result.get("status") == "processed" else Refund.Status.PROCESSING
    except GatewayError as exc:
        logger.error("Refund failed for %s: %s", payment.gateway_order_id, exc)
        refund.status = Refund.Status.FAILED
    refund.save()
    payment.status = Payment.Status.REFUNDED if amount >= payment.amount else Payment.Status.PARTIALLY_REFUNDED
    payment.save(update_fields=["status"])
    return refund


def handle_webhook_event(event):
    """Process a verified Razorpay webhook payload (dict)."""
    kind = event.get("event", "")
    entity = (event.get("payload", {}).get("payment", {}) or {}).get("entity", {})
    if kind in ("payment.captured", "order.paid") and entity.get("order_id"):
        confirm_payment(entity["order_id"], entity.get("id"), trusted=True, method=entity.get("method", ""))
    elif kind == "payment.failed" and entity.get("order_id"):
        mark_failed(entity["order_id"], entity.get("error_description", "Payment failed"))
    elif kind == "refund.processed":
        refund_entity = event.get("payload", {}).get("refund", {}).get("entity", {})
        Refund.objects.filter(gateway_refund_id=refund_entity.get("id")).update(status=Refund.Status.COMPLETED)
        for refund in Refund.objects.filter(gateway_refund_id=refund_entity.get("id")).select_related("payment__booking"):
            booking = refund.payment.booking
            if booking and booking.status == booking.Status.REFUND_PENDING:
                booking.set_status(booking.Status.REFUNDED, "Refund completed")
    return kind
HA_EOF
  cat > "$STAGE/payments/urls.py" <<'HA_EOF'
from django.urls import path

from . import views

app_name = "payments"

urlpatterns = [
    path("booking/<str:reference>/", views.pay_booking, name="pay_booking"),
    path("care/<int:pk>/", views.pay_subscription, name="pay_subscription"),
    path("verify/", views.verify, name="verify"),
    path("failed/", views.failed, name="failed"),
    path("test-gateway/<str:order_id>/", views.dummy_complete, name="dummy_complete"),
    path("webhook/razorpay/", views.razorpay_webhook, name="razorpay_webhook"),
]
HA_EOF
  cat > "$STAGE/payments/views.py" <<'HA_EOF'
import json
import logging
import uuid

from django.conf import settings
from django.contrib import messages
from django.contrib.auth.decorators import login_required
from django.http import Http404, HttpResponse, HttpResponseBadRequest
from django.shortcuts import get_object_or_404, redirect, render
from django.views.decorators.csrf import csrf_exempt
from django.views.decorators.http import require_POST

from bookings.models import Booking
from bookings.services import BookingError, refresh_hold
from care.models import CareSubscription

from .gateways import DummyGateway, get_gateway, test_payments_allowed
from .models import Payment
from .services import PaymentError, confirm_payment, handle_webhook_event, mark_failed, start_payment

logger = logging.getLogger(__name__)


def _render_checkout(request, payment, title, return_url):
    user = request.user
    ctx = {"payment": payment, "title": title, "return_url": return_url, "amount_paise": int(payment.amount * 100),
           "user_name": user.get_full_name() or user.email, "user_email": user.email,
           "user_phone": getattr(user.profile, "phone", "")}
    if payment.gateway == "razorpay":
        ctx["rzp_config"] = {"key": settings.RAZORPAY_KEY_ID, "amount": ctx["amount_paise"], "currency": payment.currency,
                             "description": title, "order_id": payment.gateway_order_id, "name": ctx["user_name"],
                             "email": ctx["user_email"], "contact": ctx["user_phone"]}
        return render(request, "payments/checkout_razorpay.html", ctx)
    return render(request, "payments/checkout_dummy.html", ctx)


@login_required
@require_POST
def pay_booking(request, reference):
    booking = get_object_or_404(Booking, reference=reference, booked_by=request.user)
    if booking.status not in (Booking.Status.CREATED, Booking.Status.PAYMENT_PENDING):
        messages.info(request, "This booking doesn't need a payment.")
        return redirect(booking)
    try:
        refresh_hold(booking)
    except BookingError as exc:
        messages.error(request, f"{exc} Your earlier choice is no longer held.")
        return redirect("bookings:book", service_id=booking.service_id)
    try:
        payment = start_payment(booking=booking)
    except PaymentError as exc:
        messages.error(request, f"Payment could not be started: {exc}")
        return redirect("bookings:review", reference=reference)
    return _render_checkout(request, payment, f"{booking.service.name} · {booking.provider.name}", booking.get_absolute_url())


@login_required
@require_POST
def pay_subscription(request, pk):
    sub = get_object_or_404(CareSubscription, pk=pk, subscriber=request.user)
    try:
        payment = start_payment(subscription=sub)
    except PaymentError as exc:
        messages.error(request, f"Payment could not be started: {exc}")
        return redirect(sub)
    return _render_checkout(request, payment, f"{sub.plan.name} plan for {sub.parent.name} (1 month)", sub.get_absolute_url())


def _owned_payment(request, order_id):
    payment = get_object_or_404(Payment, gateway_order_id=order_id)
    owner = payment.booking.booked_by_id if payment.booking_id else payment.subscription.subscriber_id
    if owner != request.user.id:
        raise Http404
    return payment


def _after_url(payment, success):
    if payment.booking_id:
        url = payment.booking.get_absolute_url()
        return url + ("?paid=1" if success else "")
    return payment.subscription.get_absolute_url()


@login_required
@require_POST
def verify(request):
    """Browser callback after checkout. Never trusted on its own: the signature is verified server-side."""
    order_id = request.POST.get("razorpay_order_id", "")
    payment = _owned_payment(request, order_id)
    try:
        confirm_payment(order_id, request.POST.get("razorpay_payment_id", ""), request.POST.get("razorpay_signature", ""))
        messages.success(request, "Payment received.")
        return redirect(_after_url(payment, True))
    except PaymentError as exc:
        messages.error(request, str(exc))
        return redirect(_after_url(payment, False))


@login_required
@require_POST
def failed(request):
    order_id = request.POST.get("order_id", "")
    payment = _owned_payment(request, order_id)
    mark_failed(order_id, request.POST.get("reason", "Payment cancelled or failed")[:200])
    messages.error(request, "The payment didn't go through. No money was taken — you can try again.")
    if payment.booking_id:
        return redirect("bookings:review", reference=payment.booking.reference)
    return redirect(payment.subscription)


@login_required
@require_POST
def dummy_complete(request, order_id):
    """Test gateway only: simulates the customer paying, then posts to the same verify endpoint."""
    if settings.PAYMENT_GATEWAY != "dummy" or not test_payments_allowed():
        raise Http404
    payment = _owned_payment(request, order_id)
    if request.POST.get("outcome") == "fail":
        request.POST = request.POST.copy()
        request.POST["order_id"] = order_id
        return failed(request)
    gw = DummyGateway()
    payment_id = f"pay_dummy_{uuid.uuid4().hex[:14]}"
    try:
        confirm_payment(order_id, payment_id, gw.sign(order_id, payment_id), method=request.POST.get("method", "upi"))
        messages.success(request, "Payment received (test mode).")
        return redirect(_after_url(payment, True))
    except PaymentError as exc:
        messages.error(request, str(exc))
        return redirect(_after_url(payment, False))


@csrf_exempt
@require_POST
def razorpay_webhook(request):
    """Configure in Razorpay Dashboard → Webhooks: https://YOUR-DOMAIN/pay/webhook/razorpay/"""
    signature = request.headers.get("X-Razorpay-Signature", "")
    gateway = get_gateway("razorpay") if settings.PAYMENT_GATEWAY == "razorpay" else None
    if gateway is None or not gateway.verify_webhook(request.body, signature):
        logger.warning("Rejected webhook with bad signature")
        return HttpResponseBadRequest("invalid signature")
    try:
        event = json.loads(request.body.decode())
        handle_webhook_event(event)
    except PaymentError as exc:
        logger.info("Webhook ignored: %s", exc)
    except (ValueError, KeyError):
        return HttpResponseBadRequest("bad payload")
    return HttpResponse("ok")
HA_EOF
}

write_care() {
  mkdir -p "$STAGE/care" "$STAGE/care/migrations"
  cat > "$STAGE/care/__init__.py" <<'HA_EOF'
HA_EOF
  cat > "$STAGE/care/admin.py" <<'HA_EOF'
from django.contrib import admin

from .models import AlertUpdate, CarePlan, CareSubscription, CareVisit, EmergencyAlert


@admin.register(CarePlan)
class CarePlanAdmin(admin.ModelAdmin):
    list_display = ("name", "price_monthly", "nurse_visits_per_month", "is_popular", "is_active", "order")
    prepopulated_fields = {"slug": ("name",)}


class VisitInline(admin.TabularInline):
    model = CareVisit
    extra = 0
    fields = ("kind", "scheduled_for", "staff_name", "status", "blood_pressure", "pulse", "notes")


@admin.register(CareSubscription)
class CareSubscriptionAdmin(admin.ModelAdmin):
    list_display = ("parent", "plan", "subscriber", "status", "care_manager", "paid_until")
    list_filter = ("status", "plan")
    search_fields = ("parent__name", "subscriber__email")
    inlines = [VisitInline]


class UpdateInline(admin.TabularInline):
    model = AlertUpdate
    extra = 0


@admin.register(EmergencyAlert)
class EmergencyAlertAdmin(admin.ModelAdmin):
    list_display = ("subscription", "status", "created_at", "acknowledged_at", "resolved_at")
    list_filter = ("status",)
    inlines = [UpdateInline]
HA_EOF
  cat > "$STAGE/care/apps.py" <<'HA_EOF'
from django.apps import AppConfig


class CareConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "care"
HA_EOF
  cat > "$STAGE/care/forms.py" <<'HA_EOF'
from django import forms

from .models import AlertUpdate, CareSubscription, CareVisit, EmergencyAlert


class SubscribeForm(forms.ModelForm):
    parent_choice = forms.ChoiceField(label="Who is this plan for?")
    new_parent_name = forms.CharField(max_length=120, required=False, label="Parent's name")
    new_parent_relation = forms.ChoiceField(choices=[("mother", "Mother"), ("father", "Father"),
                                                     ("grandparent", "Grandparent"), ("other", "Other")],
                                            required=False, label="Relation")
    new_parent_phone = forms.CharField(max_length=20, required=False, label="Parent's phone")
    new_parent_address = forms.CharField(widget=forms.Textarea(attrs={"rows": 2}), required=False,
                                         label="Home address in Kerala")
    new_parent_city = forms.CharField(max_length=80, required=False, label="Town / city")
    agree = forms.BooleanField(label="My parent agrees to receive visits, and that visit reports may be shared with me.")

    class Meta:
        model = CareSubscription
        fields = ["preferred_hospital", "ambulance_contact", "local_contact_name", "local_contact_phone",
                  "emergency_deposit_authorised"]
        labels = {"emergency_deposit_authorised": "I authorise Healthy Angel to arrange a hospital admission deposit in an emergency (charged to me afterwards)."}

    def __init__(self, *args, family=None, **kwargs):
        super().__init__(*args, **kwargs)
        choices = [(str(m.pk), str(m)) for m in (family or []) if m.relation != "self"]
        choices.append(("new", "Add a new parent"))
        self.fields["parent_choice"].choices = choices

    def clean(self):
        data = super().clean()
        if data.get("parent_choice") == "new":
            for f in ("new_parent_name", "new_parent_address", "new_parent_city"):
                if not data.get(f):
                    self.add_error(f, "Required for a new parent.")
        return data


class AlertForm(forms.ModelForm):
    class Meta:
        model = EmergencyAlert
        fields = ["description"]
        labels = {"description": "What's happening?"}
        widgets = {"description": forms.Textarea(attrs={"rows": 3, "placeholder": "e.g. Amma fell in the bathroom and can't stand up"})}


class VisitForm(forms.ModelForm):
    class Meta:
        model = CareVisit
        fields = ["kind", "scheduled_for", "staff_name", "status", "blood_pressure", "pulse", "blood_sugar", "spo2",
                  "weight_kg", "medicines_checked", "notes"]
        widgets = {"scheduled_for": forms.DateTimeInput(attrs={"type": "datetime-local"}),
                   "notes": forms.Textarea(attrs={"rows": 3})}


class AlertUpdateForm(forms.ModelForm):
    status = forms.ChoiceField(choices=EmergencyAlert.Status.choices)
    hospital = forms.CharField(max_length=160, required=False)

    class Meta:
        model = AlertUpdate
        fields = ["message"]
        widgets = {"message": forms.Textarea(attrs={"rows": 2, "placeholder": "Update for the family"})}
HA_EOF
  cat > "$STAGE/care/migrations/0001_initial.py" <<'HA_EOF'
# Generated by Django 5.1.15 on 2026-12-02 08:29

import django.db.models.deletion
from django.conf import settings
from django.db import migrations, models


class Migration(migrations.Migration):

    initial = True

    dependencies = [
        ("accounts", "0001_initial"),
        migrations.swappable_dependency(settings.AUTH_USER_MODEL),
    ]

    operations = [
        migrations.CreateModel(
            name="CarePlan",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True,
                        primary_key=True,
                        serialize=False,
                        verbose_name="ID",
                    ),
                ),
                ("name", models.CharField(max_length=60)),
                ("slug", models.SlugField(unique=True)),
                ("tagline", models.CharField(blank=True, max_length=160)),
                ("price_monthly", models.DecimalField(decimal_places=2, max_digits=10)),
                ("nurse_visits_per_month", models.PositiveIntegerField(default=1)),
                ("doctor_consults_per_month", models.PositiveIntegerField(default=0)),
                ("features", models.TextField(help_text="One feature per line")),
                ("is_popular", models.BooleanField(default=False)),
                ("is_active", models.BooleanField(default=True)),
                ("order", models.PositiveIntegerField(default=0)),
            ],
            options={
                "ordering": ["order", "price_monthly"],
            },
        ),
        migrations.CreateModel(
            name="CareSubscription",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True,
                        primary_key=True,
                        serialize=False,
                        verbose_name="ID",
                    ),
                ),
                (
                    "status",
                    models.CharField(
                        choices=[
                            ("pending_payment", "Awaiting first payment"),
                            ("active", "Active"),
                            ("paused", "Paused"),
                            ("cancelled", "Cancelled"),
                        ],
                        default="pending_payment",
                        max_length=20,
                    ),
                ),
                ("preferred_hospital", models.CharField(blank=True, max_length=160)),
                (
                    "hospital_patient_id",
                    models.CharField(
                        blank=True,
                        help_text="Pre-registration number at preferred hospital",
                        max_length=60,
                    ),
                ),
                ("ambulance_contact", models.CharField(blank=True, max_length=120)),
                (
                    "local_contact_name",
                    models.CharField(
                        blank=True,
                        help_text="Neighbour or relative nearby",
                        max_length=120,
                    ),
                ),
                ("local_contact_phone", models.CharField(blank=True, max_length=20)),
                (
                    "emergency_deposit_authorised",
                    models.BooleanField(
                        default=False,
                        help_text="Family has pre-authorised a hospital admission deposit",
                    ),
                ),
                ("start_date", models.DateField(blank=True, null=True)),
                ("paid_until", models.DateField(blank=True, null=True)),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                (
                    "care_manager",
                    models.ForeignKey(
                        blank=True,
                        null=True,
                        on_delete=django.db.models.deletion.SET_NULL,
                        related_name="managed_subscriptions",
                        to=settings.AUTH_USER_MODEL,
                    ),
                ),
                (
                    "parent",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.PROTECT,
                        related_name="care_subscriptions",
                        to="accounts.familymember",
                    ),
                ),
                (
                    "plan",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.PROTECT,
                        related_name="subscriptions",
                        to="care.careplan",
                    ),
                ),
                (
                    "subscriber",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.PROTECT,
                        related_name="care_subscriptions",
                        to=settings.AUTH_USER_MODEL,
                    ),
                ),
            ],
            options={
                "ordering": ["-created_at"],
            },
        ),
        migrations.CreateModel(
            name="CareVisit",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True,
                        primary_key=True,
                        serialize=False,
                        verbose_name="ID",
                    ),
                ),
                (
                    "kind",
                    models.CharField(
                        choices=[
                            ("nurse", "Nurse home visit"),
                            ("doctor", "Doctor teleconsult"),
                            ("escort", "Hospital escort"),
                            ("lab", "Lab test at home"),
                            ("call", "Check-in call"),
                        ],
                        default="nurse",
                        max_length=10,
                    ),
                ),
                ("scheduled_for", models.DateTimeField()),
                ("staff_name", models.CharField(blank=True, max_length=120)),
                (
                    "status",
                    models.CharField(
                        choices=[
                            ("scheduled", "Scheduled"),
                            ("done", "Completed"),
                            ("missed", "Missed"),
                        ],
                        default="scheduled",
                        max_length=10,
                    ),
                ),
                ("blood_pressure", models.CharField(blank=True, max_length=15)),
                ("pulse", models.PositiveIntegerField(blank=True, null=True)),
                ("blood_sugar", models.CharField(blank=True, max_length=20)),
                (
                    "spo2",
                    models.PositiveIntegerField(
                        blank=True, null=True, verbose_name="SpO₂ %"
                    ),
                ),
                (
                    "weight_kg",
                    models.DecimalField(
                        blank=True, decimal_places=1, max_digits=5, null=True
                    ),
                ),
                ("medicines_checked", models.BooleanField(default=False)),
                (
                    "notes",
                    models.TextField(blank=True, help_text="Shared with the family"),
                ),
                ("report_sent_at", models.DateTimeField(blank=True, null=True)),
                (
                    "subscription",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="visits",
                        to="care.caresubscription",
                    ),
                ),
            ],
            options={
                "ordering": ["-scheduled_for"],
            },
        ),
        migrations.CreateModel(
            name="EmergencyAlert",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True,
                        primary_key=True,
                        serialize=False,
                        verbose_name="ID",
                    ),
                ),
                ("description", models.TextField()),
                (
                    "status",
                    models.CharField(
                        choices=[
                            ("open", "Raised"),
                            ("acknowledged", "Care team responding"),
                            ("at_hospital", "At hospital"),
                            ("resolved", "Resolved"),
                        ],
                        db_index=True,
                        default="open",
                        max_length=15,
                    ),
                ),
                ("hospital", models.CharField(blank=True, max_length=160)),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("acknowledged_at", models.DateTimeField(blank=True, null=True)),
                ("resolved_at", models.DateTimeField(blank=True, null=True)),
                (
                    "raised_by",
                    models.ForeignKey(
                        null=True,
                        on_delete=django.db.models.deletion.SET_NULL,
                        related_name="raised_alerts",
                        to=settings.AUTH_USER_MODEL,
                    ),
                ),
                (
                    "subscription",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="alerts",
                        to="care.caresubscription",
                    ),
                ),
            ],
            options={
                "ordering": ["-created_at"],
            },
        ),
        migrations.CreateModel(
            name="AlertUpdate",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True,
                        primary_key=True,
                        serialize=False,
                        verbose_name="ID",
                    ),
                ),
                ("message", models.TextField()),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                (
                    "author",
                    models.ForeignKey(
                        null=True,
                        on_delete=django.db.models.deletion.SET_NULL,
                        to=settings.AUTH_USER_MODEL,
                    ),
                ),
                (
                    "alert",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="updates",
                        to="care.emergencyalert",
                    ),
                ),
            ],
            options={
                "ordering": ["created_at"],
            },
        ),
    ]
HA_EOF
  cat > "$STAGE/care/migrations/__init__.py" <<'HA_EOF'
HA_EOF
  cat > "$STAGE/care/models.py" <<'HA_EOF'
from datetime import timedelta

from django.conf import settings
from django.db import models
from django.urls import reverse
from django.utils import timezone


class CarePlan(models.Model):
    name = models.CharField(max_length=60)
    slug = models.SlugField(unique=True)
    tagline = models.CharField(max_length=160, blank=True)
    price_monthly = models.DecimalField(max_digits=10, decimal_places=2)
    nurse_visits_per_month = models.PositiveIntegerField(default=1)
    doctor_consults_per_month = models.PositiveIntegerField(default=0)
    features = models.TextField(help_text="One feature per line")
    is_popular = models.BooleanField(default=False)
    is_active = models.BooleanField(default=True)
    order = models.PositiveIntegerField(default=0)

    class Meta:
        ordering = ["order", "price_monthly"]

    def __str__(self):
        return self.name

    @property
    def feature_list(self):
        return [line.strip() for line in self.features.splitlines() if line.strip()]


class CareSubscription(models.Model):
    class Status(models.TextChoices):
        PENDING_PAYMENT = "pending_payment", "Awaiting first payment"
        ACTIVE = "active", "Active"
        PAUSED = "paused", "Paused"
        CANCELLED = "cancelled", "Cancelled"

    subscriber = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.PROTECT, related_name="care_subscriptions")
    parent = models.ForeignKey("accounts.FamilyMember", on_delete=models.PROTECT, related_name="care_subscriptions")
    plan = models.ForeignKey(CarePlan, on_delete=models.PROTECT, related_name="subscriptions")
    status = models.CharField(max_length=20, choices=Status.choices, default=Status.PENDING_PAYMENT)
    care_manager = models.ForeignKey(
        settings.AUTH_USER_MODEL, null=True, blank=True, on_delete=models.SET_NULL, related_name="managed_subscriptions"
    )
    # Emergency protocol, prepared at onboarding
    preferred_hospital = models.CharField(max_length=160, blank=True)
    hospital_patient_id = models.CharField(max_length=60, blank=True, help_text="Pre-registration number at preferred hospital")
    ambulance_contact = models.CharField(max_length=120, blank=True)
    local_contact_name = models.CharField(max_length=120, blank=True, help_text="Neighbour or relative nearby")
    local_contact_phone = models.CharField(max_length=20, blank=True)
    emergency_deposit_authorised = models.BooleanField(
        default=False, help_text="Family has pre-authorised a hospital admission deposit"
    )
    start_date = models.DateField(null=True, blank=True)
    paid_until = models.DateField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-created_at"]

    def __str__(self):
        return f"{self.plan.name} for {self.parent.name}"

    def get_absolute_url(self):
        return reverse("care:detail", args=[self.pk])

    def activate_period(self, days=30):
        today = timezone.localdate()
        base = self.paid_until if self.paid_until and self.paid_until >= today else today
        self.paid_until = base + timedelta(days=days)
        if not self.start_date:
            self.start_date = today
        self.status = self.Status.ACTIVE
        self.save(update_fields=["paid_until", "start_date", "status"])

    @property
    def is_active(self):
        return self.status == self.Status.ACTIVE


class CareVisit(models.Model):
    class Kind(models.TextChoices):
        NURSE = "nurse", "Nurse home visit"
        DOCTOR = "doctor", "Doctor teleconsult"
        ESCORT = "escort", "Hospital escort"
        LAB = "lab", "Lab test at home"
        CALL = "call", "Check-in call"

    class Status(models.TextChoices):
        SCHEDULED = "scheduled", "Scheduled"
        DONE = "done", "Completed"
        MISSED = "missed", "Missed"

    subscription = models.ForeignKey(CareSubscription, on_delete=models.CASCADE, related_name="visits")
    kind = models.CharField(max_length=10, choices=Kind.choices, default=Kind.NURSE)
    scheduled_for = models.DateTimeField()
    staff_name = models.CharField(max_length=120, blank=True)
    status = models.CharField(max_length=10, choices=Status.choices, default=Status.SCHEDULED)
    blood_pressure = models.CharField(max_length=15, blank=True)
    pulse = models.PositiveIntegerField(null=True, blank=True)
    blood_sugar = models.CharField(max_length=20, blank=True)
    spo2 = models.PositiveIntegerField(null=True, blank=True, verbose_name="SpO₂ %")
    weight_kg = models.DecimalField(max_digits=5, decimal_places=1, null=True, blank=True)
    medicines_checked = models.BooleanField(default=False)
    notes = models.TextField(blank=True, help_text="Shared with the family")
    report_sent_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ["-scheduled_for"]

    def __str__(self):
        return f"{self.get_kind_display()} · {self.subscription.parent.name}"


class EmergencyAlert(models.Model):
    class Status(models.TextChoices):
        OPEN = "open", "Raised"
        ACKNOWLEDGED = "acknowledged", "Care team responding"
        AT_HOSPITAL = "at_hospital", "At hospital"
        RESOLVED = "resolved", "Resolved"

    subscription = models.ForeignKey(CareSubscription, on_delete=models.CASCADE, related_name="alerts")
    raised_by = models.ForeignKey(settings.AUTH_USER_MODEL, null=True, on_delete=models.SET_NULL, related_name="raised_alerts")
    description = models.TextField()
    status = models.CharField(max_length=15, choices=Status.choices, default=Status.OPEN, db_index=True)
    hospital = models.CharField(max_length=160, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    acknowledged_at = models.DateTimeField(null=True, blank=True)
    resolved_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ["-created_at"]

    def __str__(self):
        return f"Alert for {self.subscription.parent.name} ({self.get_status_display()})"

    @property
    def response_minutes(self):
        if not self.acknowledged_at:
            return None
        return int((self.acknowledged_at - self.created_at).total_seconds() // 60)


class AlertUpdate(models.Model):
    alert = models.ForeignKey(EmergencyAlert, on_delete=models.CASCADE, related_name="updates")
    author = models.ForeignKey(settings.AUTH_USER_MODEL, null=True, on_delete=models.SET_NULL)
    message = models.TextField()
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["created_at"]
HA_EOF
  cat > "$STAGE/care/urls.py" <<'HA_EOF'
from django.urls import path

from . import views

app_name = "care"

urlpatterns = [
    path("", views.plans, name="plans"),
    path("join/<slug:slug>/", views.subscribe, name="subscribe"),
    path("plan/<int:pk>/", views.detail, name="detail"),
    path("plan/<int:pk>/emergency/", views.raise_alert, name="raise_alert"),
    path("team/", views.console, name="console"),
    path("team/family/<int:pk>/", views.console_subscription, name="console_subscription"),
    path("team/alert/<int:pk>/", views.console_alert, name="console_alert"),
]
HA_EOF
  cat > "$STAGE/care/views.py" <<'HA_EOF'
from functools import wraps

from django.contrib import messages
from django.contrib.auth import get_user_model
from django.contrib.auth.decorators import login_required
from django.shortcuts import get_object_or_404, redirect, render
from django.utils import timezone
from django.views.decorators.http import require_POST

from accounts.models import FamilyMember
from core import notify
from core.security import rate_limited

from .forms import AlertForm, AlertUpdateForm, SubscribeForm, VisitForm
from .models import AlertUpdate, CarePlan, CareSubscription, EmergencyAlert


def plans(request):
    return render(request, "care/plans.html", {"plans": CarePlan.objects.filter(is_active=True)})


@login_required
def subscribe(request, slug):
    plan = get_object_or_404(CarePlan, slug=slug, is_active=True)
    family = list(request.user.family_members.all())
    form = SubscribeForm(request.POST or None, family=family)
    if request.method == "POST" and form.is_valid():
        d = form.cleaned_data
        if d["parent_choice"] == "new":
            parent = FamilyMember.objects.create(
                owner=request.user, name=d["new_parent_name"], relation=d["new_parent_relation"] or "other",
                phone=d["new_parent_phone"], address=d["new_parent_address"], city=d["new_parent_city"],
                consent_share_updates=True)
        else:
            parent = get_object_or_404(FamilyMember, pk=d["parent_choice"], owner=request.user)
        sub = form.save(commit=False)
        sub.subscriber, sub.parent, sub.plan = request.user, parent, plan
        sub.save()
        messages.success(request, "Almost done — pay the first month to activate the plan.")
        return redirect(sub)
    return render(request, "care/subscribe.html", {"plan": plan, "form": form})


@login_required
def detail(request, pk):
    sub = get_object_or_404(CareSubscription.objects.select_related("plan", "parent", "care_manager"), pk=pk)
    if sub.subscriber_id != request.user.id and not request.user.profile.is_care_manager:
        return redirect("accounts:dashboard")
    return render(request, "care/detail.html", {
        "sub": sub, "visits": sub.visits.all()[:20], "alerts": sub.alerts.prefetch_related("updates")[:10],
        "alert_form": AlertForm(), "payments": sub.payments.all()[:12],
    })


@login_required
@require_POST
@rate_limited("alert", 5, 600)
def raise_alert(request, pk):
    sub = get_object_or_404(CareSubscription, pk=pk, subscriber=request.user)
    if not sub.is_active:
        messages.error(request, "Emergency alerts are for active plans. Call 108 or 112 now.")
        return redirect(sub)
    form = AlertForm(request.POST)
    if form.is_valid():
        alert = form.save(commit=False)
        alert.subscription, alert.raised_by = sub, request.user
        alert.save()
        notify.emergency_raised(alert)
        messages.warning(request, "Your care team has been alerted. If this is life-threatening, also call 108 or 112 now.")
    return redirect(sub)


# ------------------------------------------------------------ care team console
def manager_required(view):
    @wraps(view)
    @login_required
    def wrapper(request, *args, **kwargs):
        if not request.user.profile.is_care_manager:
            messages.error(request, "That page is for the Healthy Angel care team.")
            return redirect("accounts:dashboard")
        return view(request, *args, **kwargs)

    return wrapper


@manager_required
def console(request):
    subs = CareSubscription.objects.select_related("plan", "parent", "subscriber", "care_manager")
    if request.GET.get("mine") == "1":
        subs = subs.filter(care_manager=request.user)
    return render(request, "care/console.html", {
        "alerts": EmergencyAlert.objects.exclude(status=EmergencyAlert.Status.RESOLVED)
                  .select_related("subscription__parent", "subscription__subscriber"),
        "subs": subs.exclude(status=CareSubscription.Status.CANCELLED),
        "mine": request.GET.get("mine") == "1",
    })


@manager_required
def console_subscription(request, pk):
    sub = get_object_or_404(CareSubscription, pk=pk)
    form = VisitForm(request.POST or None, initial={"scheduled_for": timezone.localtime().strftime("%Y-%m-%dT%H:%M"),
                                                    "staff_name": request.user.get_full_name()})
    if request.method == "POST":
        if "assign" in request.POST:
            sub.care_manager = request.user
            sub.save(update_fields=["care_manager"])
            messages.success(request, "You are now the care manager for this family.")
            return redirect("care:console_subscription", pk=pk)
        if form.is_valid():
            visit = form.save(commit=False)
            visit.subscription = sub
            visit.save()
            if visit.status == visit.Status.DONE:
                notify.care_visit_report(visit)
                visit.report_sent_at = timezone.now()
                visit.save(update_fields=["report_sent_at"])
            messages.success(request, "Visit saved" + (" and report sent to the family." if visit.report_sent_at else "."))
            return redirect("care:console_subscription", pk=pk)
    return render(request, "care/console_subscription.html", {"sub": sub, "form": form, "visits": sub.visits.all()})


@manager_required
def console_alert(request, pk):
    alert = get_object_or_404(EmergencyAlert.objects.select_related("subscription__parent"), pk=pk)
    form = AlertUpdateForm(request.POST or None, initial={"status": alert.status, "hospital": alert.hospital})
    if request.method == "POST" and form.is_valid():
        new_status = form.cleaned_data["status"]
        if new_status != EmergencyAlert.Status.OPEN and not alert.acknowledged_at:
            alert.acknowledged_at = timezone.now()
        if new_status == EmergencyAlert.Status.RESOLVED and not alert.resolved_at:
            alert.resolved_at = timezone.now()
        alert.status = new_status
        alert.hospital = form.cleaned_data["hospital"] or alert.hospital
        alert.save()
        AlertUpdate.objects.create(alert=alert, author=request.user, message=form.cleaned_data["message"])
        notify.send_email(alert.subscription.subscriber.email, f"Update: {alert.subscription.parent.name}",
                          "emails/alert_update.txt", {"alert": alert, "message": form.cleaned_data["message"]})
        messages.success(request, "Update sent to the family.")
        return redirect("care:console_alert", pk=pk)
    return render(request, "care/console_alert.html", {"alert": alert, "form": form})
HA_EOF
}

write_templates_accounts() {
  mkdir -p "$STAGE/templates/accounts"
  cat > "$STAGE/templates/accounts/dashboard.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block title %}My Healthcare · Healthy Angel{% endblock %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container section" style="padding-top:28px">
  <div class="row between" style="margin-bottom:18px">
    <div><h1 style="margin:0">My Healthcare</h1><p class="muted" style="margin:4px 0 0">Hello {{ user.first_name|default:user.email }} — manage care for yourself and your family.</p></div>
    <div class="row"><a class="btn btn-outline" href="{% url 'accounts:profile' %}">Profile</a><a class="btn btn-primary" href="{% url 'providers:search' %}">Book a service</a></div>
  </div>

  <nav class="dash-tabs" aria-label="Sections">
    <a href="?tab=bookings" class="{% if tab == 'bookings' %}active{% endif %}">My bookings</a>
    <a href="?tab=family" class="{% if tab == 'family' %}active{% endif %}">My family</a>
    <a href="?tab=care" class="{% if tab == 'care' %}active{% endif %}">Care for Parents</a>
    <a href="?tab=payments" class="{% if tab == 'payments' %}active{% endif %}">Payments &amp; refunds</a>
    <a href="?tab=enquiries" class="{% if tab == 'enquiries' %}active{% endif %}">Enquiries</a>
    <a href="?tab=saved" class="{% if tab == 'saved' %}active{% endif %}">Saved providers</a>
  </nav>

  {% if tab == "bookings" %}
    {% if pending_payment %}
    <div class="card" style="margin-bottom:16px;border-color:#F2D58C">
      <h2 style="font-size:20px">Waiting for payment</h2>
      {% for b in pending_payment %}
      <div class="list-item"><div><strong style="color:var(--navy)">{{ b.service.name }}</strong> · {{ b.provider.name }}<div class="small muted">For {{ b.patient.name }} · {% if b.scheduled_start %}{{ b.scheduled_start|date:"D d M, h:i A" }}{% endif %}</div></div><a class="btn btn-primary btn-sm" href="{% url 'bookings:review' b.reference %}">Complete payment</a></div>
      {% endfor %}
    </div>
    {% endif %}
    <div class="card" style="margin-bottom:16px">
      <h2 style="font-size:20px">Upcoming</h2>
      {% for b in upcoming %}
      <div class="list-item">
        <div style="flex:1 1 300px"><strong style="color:var(--navy)">{{ b.service.name }}</strong> · {{ b.provider.name }}
          <div class="small muted">For {{ b.patient.name }} · {% if b.scheduled_start %}{{ b.scheduled_start|date:"D d M, h:i A" }}{% else %}Time to be confirmed{% endif %} · {{ b.reference }}</div></div>
        <span class="{{ b.status|status_class }}">{{ b.get_status_display }}</span>
        <a class="btn btn-outline btn-sm" href="{{ b.get_absolute_url }}">View</a>
      </div>
      {% empty %}<p class="empty">No upcoming bookings. <a href="{% url 'providers:search' %}">Find a service</a></p>{% endfor %}
    </div>
    <div class="card">
      <h2 style="font-size:20px">Past &amp; cancelled</h2>
      {% for b in past %}
      <div class="list-item">
        <div style="flex:1 1 300px"><strong style="color:var(--navy)">{{ b.service.name }}</strong> · {{ b.provider.name }}<div class="small muted">For {{ b.patient.name }} · {{ b.scheduled_start|date:"d M Y" }} · {{ b.reference }}</div></div>
        <span class="{{ b.status|status_class }}">{{ b.get_status_display }}</span>
        {% if b.status == "completed" %}<a class="btn btn-soft btn-sm" href="{% url 'bookings:book' b.service_id %}?for={{ b.patient_id }}">Rebook</a>{% endif %}
        <a class="btn btn-outline btn-sm" href="{{ b.get_absolute_url }}">View</a>
      </div>
      {% empty %}<p class="empty">Nothing here yet.</p>{% endfor %}
    </div>

  {% elif tab == "family" %}
    <div class="row between" style="margin-bottom:12px"><p class="muted" style="margin:0">Book for anyone on this list. Parents in Kerala get local confirmations on their own phone.</p><a class="btn btn-primary" href="{% url 'accounts:family_add' %}">Add family member</a></div>
    <div class="grid grid-3">
      {% for m in family %}
      <div class="card"><div class="row"><div class="avatar" style="width:52px;height:52px;font-size:18px;border-radius:50%">{{ m.name|slice:":1" }}</div><div><strong style="color:var(--navy)">{{ m.name }}</strong><div class="small muted">{{ m.get_relation_display }}{% if m.city %} · {{ m.city }}{% endif %}</div></div></div>
        <div class="row" style="margin-top:14px"><a class="btn btn-outline btn-sm" href="{% url 'accounts:family_edit' m.pk %}">Edit</a><a class="btn btn-soft btn-sm" href="{% url 'providers:search' %}{% if m.city %}?city={{ m.city|urlencode }}{% endif %}">Book for {{ m.name|truncatewords:1 }}</a></div></div>
      {% empty %}<p class="empty">Add yourself and your family to start booking.</p>{% endfor %}
    </div>

  {% elif tab == "care" %}
    {% for s in subscriptions %}
    <div class="card" style="margin-bottom:12px"><div class="list-item"><div><strong style="color:var(--navy)">{{ s.plan.name }} plan for {{ s.parent.name }}</strong><div class="small muted">{% if s.paid_until %}Paid until {{ s.paid_until|date:"d M Y" }}{% endif %}{% if s.care_manager %} · Care manager: {{ s.care_manager.get_full_name }}{% endif %}</div></div><span class="{{ s.status|status_class }}">{{ s.get_status_display }}</span><a class="btn btn-outline btn-sm" href="{{ s.get_absolute_url }}">Open</a></div></div>
    {% empty %}<div class="card empty">No Care for Parents plan yet. <a href="{% url 'care:plans' %}">Compare plans</a></div>{% endfor %}

  {% elif tab == "payments" %}
    <div class="card table-wrap"><table>
      <thead><tr><th>Date</th><th>For</th><th>Amount</th><th>Status</th><th>Reference</th></tr></thead>
      <tbody>{% for p in payments %}<tr><td>{{ p.created_at|date:"d M Y" }}</td><td>{{ p.purpose }}</td><td>{{ p.amount|inr }}</td><td><span class="{{ p.status|status_class }}">{{ p.get_status_display }}</span></td><td class="tiny">{{ p.gateway_payment_id|default:p.gateway_order_id }}</td></tr>
      {% empty %}<tr><td colspan="5" class="empty">No payments yet.</td></tr>{% endfor %}</tbody></table></div>
    {% if refunds %}<div class="card table-wrap" style="margin-top:16px"><h2 style="font-size:20px">Refunds</h2><table><thead><tr><th>Booking</th><th>Amount</th><th>Status</th><th>Expected by</th><th>Reference</th></tr></thead><tbody>
      {% for r in refunds %}<tr><td>{{ r.payment.booking.reference }}</td><td>{{ r.amount|inr }}</td><td><span class="status">{{ r.get_status_display }}</span></td><td>{{ r.expected_by|date:"d M Y" }}</td><td class="tiny">{{ r.gateway_refund_id }}</td></tr>{% endfor %}</tbody></table></div>{% endif %}

  {% elif tab == "enquiries" %}
    <div class="card">{% for e in enquiries %}<div class="list-item"><div><strong style="color:var(--navy)">{{ e.provider.name }}</strong><div class="small">{{ e.message|truncatechars:120 }}</div>{% if e.reply %}<div class="small" style="margin-top:6px;background:var(--sky);padding:8px 10px;border-radius:8px"><strong>Reply:</strong> {{ e.reply }}</div>{% endif %}</div><span class="status">{{ e.get_status_display }}</span></div>{% empty %}<p class="empty">No enquiries yet.</p>{% endfor %}</div>

  {% elif tab == "saved" %}
    <div class="grid grid-3">{% for p in saved %}<a class="card" href="{{ p.get_absolute_url }}"><strong style="color:var(--navy)">{{ p.name }}</strong><div class="small muted">{{ p.category.name }} · {{ p.city }}</div></a>{% empty %}<p class="empty">Tap “Save” on a provider's page to keep it here.</p>{% endfor %}</div>
  {% endif %}
</section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/accounts/family_form.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block title %}Family member · Healthy Angel{% endblock %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container section"><div class="card card-lg form-card" style="margin:0 auto">
  <h1 style="font-size:28px">{% if member %}Edit {{ member.name }}{% else %}Add a family member{% endif %}</h1>
  <p class="muted small">We only ask for what providers need to deliver care. Medical notes are shared only with providers you book.</p>
  <form method="post">{% csrf_token %}
    <div class="form-grid">{% field form.name %}{% field form.relation %}{% field form.date_of_birth %}{% field form.gender %}{% field form.phone %}{% field form.city %}</div>
    {% field form.address %}
    <div class="form-grid">{% field form.emergency_contact_name %}{% field form.emergency_contact_phone %}</div>
    {% field form.medical_notes %}{% field form.consent_share_updates %}
    <button class="btn btn-primary" type="submit">Save</button> <a class="btn btn-outline" href="{% url 'accounts:dashboard' %}?tab=family">Cancel</a>
  </form>
</div></section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/accounts/login.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block title %}Sign in · Healthy Angel{% endblock %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container section"><div class="card card-lg form-card" style="margin:0 auto;max-width:460px">
  <h1 style="font-size:28px">Sign in</h1>
  <form method="post">{% csrf_token %}
    {% if form.non_field_errors %}<ul class="errorlist">{% for e in form.non_field_errors %}<li>{{ e }}</li>{% endfor %}<li style="font-weight:500">After {{ 5 }} failed attempts, sign-in is paused for 15 minutes to protect your account.</li></ul>{% endif %}
    <div class="field"><label for="id_username">Email</label><input type="email" name="username" id="id_username" autocomplete="email" required value="{{ form.username.value|default:'' }}"></div>
    <div class="field"><label for="id_password">Password</label><input type="password" name="password" id="id_password" autocomplete="current-password" required></div>
    <input type="hidden" name="next" value="{{ next }}">
    <button class="btn btn-primary btn-block" type="submit">Sign in</button>
  </form>
  <p class="small" style="margin-top:16px"><a href="{% url 'password_reset' %}">Forgot password?</a> · New here? <a href="{% url 'accounts:signup' %}{% if request.GET.next %}?next={{ request.GET.next|urlencode }}{% endif %}">Create an account</a></p>
</div></section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/accounts/password_reset.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container section"><div class="card card-lg" style="margin:0 auto;max-width:460px">
  <h1 style="font-size:26px">Reset your password</h1>
  <form method="post">{% csrf_token %}{% field form.email %}<button class="btn btn-primary btn-block">Send reset link</button></form>
</div></section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/accounts/password_reset_confirm.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container section"><div class="card card-lg" style="margin:0 auto;max-width:460px">
  <h1 style="font-size:26px">Choose a new password</h1>
  {% if validlink %}<form method="post">{% csrf_token %}{% field form.new_password1 %}{% field form.new_password2 %}<button class="btn btn-primary btn-block">Save password</button></form>
  {% else %}<p>This reset link has expired. <a href="{% url 'password_reset' %}">Request a new one</a>.</p>{% endif %}
</div></section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/accounts/profile_form.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container section"><div class="card card-lg form-card" style="margin:0 auto">
  <h1 style="font-size:28px">Your profile</h1>
  <form method="post">{% csrf_token %}<div class="form-grid">{% field form.first_name %}{% field form.last_name %}{% field form.phone %}{% field form.country %}{% field form.city %}</div>{% field form.whatsapp_opt_in %}{% field form.sms_opt_in %}<button class="btn btn-primary">Save</button></form>
</div></section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/accounts/signup.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block title %}Create account · Healthy Angel{% endblock %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container section"><div class="card card-lg form-card" style="margin:0 auto">
  <h1 style="font-size:28px">Create your account</h1>
  <p class="muted">Book for yourself, your parents or your family — from Kerala or abroad.</p>
  <form method="post">{% csrf_token %}
    {{ form.non_field_errors }}
    <div class="field"><span class="label">Account type</span>{{ form.account_type }}{{ form.account_type.errors }}</div>
    <div class="form-grid">{% field form.full_name %}{% field form.email %}{% field form.phone %}{% field form.country %}{% field form.password1 %}{% field form.password2 %}</div>
    {% field form.whatsapp_opt_in %}
    <button class="btn btn-primary btn-block" type="submit">Create account</button>
  </form>
  <p class="small" style="margin-top:16px">Already registered? <a href="{% url 'login' %}">Sign in</a></p>
</div></section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/accounts/simple_message.html" <<'HA_EOF'
{% extends "base.html" %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container section"><div class="card card-lg" style="margin:0 auto;max-width:520px"><h1 style="font-size:26px">{{ title }}</h1><p>{{ message }}</p><a class="btn btn-navy" href="{% url 'login' %}">Sign in</a></div></section>
{% endblock %}
HA_EOF
}

write_templates_base() {
  mkdir -p "$STAGE/templates"
  cat > "$STAGE/templates/base.html" <<'HA_EOF'
{% load static ha %}<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>{% block title %}Healthy Angel — Healthcare, made easier{% endblock %}</title>
  <meta name="description" content="{% block description %}Find trusted healthcare providers in Kerala, compare services and prices, book for yourself or your family, and pay securely online.{% endblock %}">
  <link rel="icon" href="{% static 'img/favicon.png' %}">
  <link rel="preconnect" href="https://fonts.googleapis.com">
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
  <link href="https://fonts.googleapis.com/css2?family=Plus+Jakarta+Sans:wght@400;500;600;700;800&display=swap" rel="stylesheet">
  <link rel="stylesheet" href="{% static 'css/site.css' %}">
  {% block head %}{% endblock %}
</head>
<body class="{% block body_class %}{% endblock %}">
<a class="sr-only" href="#main">Skip to content</a>
{% if PAYMENT_GATEWAY == "dummy" %}<div class="test-banner">Test mode — online payments are simulated{% if not TEST_PAYMENTS_ALLOWED %} and switched off{% endif %}. Please don't enter real patient details.</div>{% endif %}
<div class="emergency-strip"><strong>Medical emergency? Call {{ EMERGENCY_NUMBERS }} now.</strong> Care for Parents members can also <a href="{% url 'core:emergency' %}" style="color:#8E1B1B;text-decoration:underline">alert their care team</a>.</div>
<header class="site-header">
  <div class="container">
    <a class="logo" href="{% url 'core:home' %}" aria-label="Healthy Angel home"><img src="{% static 'img/logo-lockup.png' %}" alt="Healthy Angel"><span class="logo-tag">Your Complete Healthcare Ecosystem</span></a>
    <nav class="nav" aria-label="Main">
      <a href="{% url 'core:home' %}"{% if request.resolver_match.view_name == 'core:home' %} class="active" aria-current="page"{% endif %}>Home</a>
      <div class="dd"><a href="{% url 'providers:search' %}"{% if request.resolver_match.view_name == 'providers:search' and request.GET.category != 'health-tourism' %} class="active"{% endif %}>Find Care</a>
        <div class="dd-menu">
          <a href="{% url 'providers:search' %}?category=doctors-clinics">Doctors &amp; Clinics</a>
          <a href="{% url 'providers:search' %}?category=hospitals">Hospitals</a>
          <a href="{% url 'providers:search' %}?category=diagnostics">Diagnostics &amp; Labs</a>
          <a href="{% url 'providers:search' %}?category=pharmacy">Pharmacy</a>
          <a href="{% url 'providers:search' %}?category=home-nursing">Home Care</a>
          <a href="{% url 'providers:search' %}">All services</a>
        </div></div>
      <div class="dd"><a href="{% url 'care:plans' %}"{% if request.resolver_match.app_name == 'care' %} class="active"{% endif %}>For Families</a>
        <div class="dd-menu">
          <a href="{% url 'care:plans' %}">Care for Parents plans</a>
          <a href="{% url 'providers:search' %}?category=elderly-care">Senior &amp; elderly care</a>
          <a href="{% url 'providers:search' %}?category=preventive-health">Health check-ups</a>
          <a href="{% url 'accounts:dashboard' %}">My family &amp; bookings</a>
        </div></div>
      <a href="{% url 'core:how' %}"{% if request.resolver_match.view_name == 'core:how' %} class="active"{% endif %}>How it works</a>
      <a href="{% url 'providers:search' %}?category=health-tourism"{% if request.GET.category == 'health-tourism' %} class="active"{% endif %}>Health Tourism</a>
      <div class="dd"><a href="{% url 'core:for_providers' %}"{% if request.resolver_match.view_name == 'core:for_providers' %} class="active"{% endif %}>Providers</a>
        <div class="dd-menu">
          <a href="{% url 'core:for_providers' %}">List your service</a>
          <a href="{% url 'providers:dash' %}">Provider dashboard</a>
        </div></div>
    </nav>
    <details class="mobile-menu"><summary>Menu</summary><nav aria-label="Main (mobile)">
      <a href="{% url 'core:home' %}">Home</a>
      <a href="{% url 'providers:search' %}">Find Care</a>
      <a href="{% url 'care:plans' %}">For Families</a>
      <a href="{% url 'core:how' %}">How it works</a>
      <a href="{% url 'providers:search' %}?category=health-tourism">Health Tourism</a>
      <a href="{% url 'core:for_providers' %}">Providers</a>
      <a href="{% url 'core:emergency' %}" style="color:#8E1B1B">Emergency</a>
      {% if not user.is_authenticated %}<a href="{% url 'accounts:signup' %}">Create account</a>{% endif %}
    </nav></details>
    <div class="header-actions">
      <span class="loc-pill" title="Healthy Angel currently serves Kerala">{% icon "pin" 15 "#2E7D16" %} Kerala</span>
      {% if user.is_authenticated %}
        {% if nav_is_manager %}<a class="btn btn-outline btn-pill" href="{% url 'care:console' %}">Care team</a>{% endif %}
        {% if nav_is_provider %}<a class="btn btn-outline btn-pill" href="{% url 'providers:dash' %}">Dashboard</a>{% endif %}
        <a class="btn btn-navy btn-pill" href="{% url 'accounts:dashboard' %}{% if nav_is_provider %}?personal=1{% endif %}">My Healthcare</a>
        <form method="post" action="{% url 'logout' %}">{% csrf_token %}<button class="linkish small" type="submit">Sign out</button></form>
      {% else %}
        <a class="btn btn-outline btn-pill btn-login" href="{% url 'login' %}">{% icon "user" 16 "#0E2F6E" %} Login / Sign up</a>
      {% endif %}
    </div>
  </div>
</header>
<main id="main">
  {% if messages %}<div class="container"><ul class="messages">{% for m in messages %}<li class="{{ m.tags }}">{{ m }}</li>{% endfor %}</ul></div>{% endif %}
  {% block content %}{% endblock %}
</main>
<footer class="site-footer">
  <div class="container">
    <div style="flex:1 1 300px">
      <span class="footer-logo"><img src="{% static 'img/logo-lockup.png' %}" alt="Healthy Angel"></span>
      <p class="small" style="margin-top:16px;max-width:380px">Healthy Angel helps you find, book and coordinate care in Kerala. It does not replace advice from your doctor. In an emergency call {{ EMERGENCY_NUMBERS }}.</p>
    </div>
    <div class="footer-cols">
      <div><strong>Patients &amp; families</strong><a href="{% url 'providers:search' %}">Find care</a><a href="{% url 'care:plans' %}">Care for Parents</a><a href="{% url 'accounts:dashboard' %}">My bookings</a><a href="{% url 'core:how' %}">How it works</a></div>
      <div><strong>Providers</strong><a href="{% url 'core:for_providers' %}">List your service</a><a href="{% url 'providers:dash' %}">Provider dashboard</a></div>
      <div><strong>Company</strong><a href="{% url 'core:policies' %}">Cancellation &amp; refunds</a><a href="{% url 'core:policies' %}#privacy">Privacy</a><a href="{% url 'core:policies' %}#terms">Terms</a></div>
    </div>
  </div>
  <div class="container tiny" style="padding-bottom:24px;padding-top:0;opacity:.8">© {% now "Y" %} Healthy Angel. All rights reserved.</div>
</footer>
<script src="{% static 'js/site.js' %}" defer></script>
{% block scripts %}{% endblock %}
</body>
</html>
HA_EOF
}

write_templates_bookings() {
  mkdir -p "$STAGE/templates/bookings"
  cat > "$STAGE/templates/bookings/_steps.html" <<'HA_EOF'
<ol class="row small" style="list-style:none;padding:0;margin:0 0 18px;gap:8px 18px;font-weight:700">
  <li style="color:{% if step >= 1 %}var(--green-dark){% else %}var(--muted){% endif %}">1 · Patient &amp; time</li>
  <li style="color:{% if step >= 2 %}var(--green-dark){% else %}var(--muted){% endif %}">2 · Review</li>
  <li style="color:{% if step >= 3 %}var(--green-dark){% else %}var(--muted){% endif %}">3 · Pay</li>
  <li style="color:{% if step >= 4 %}var(--green-dark){% else %}var(--muted){% endif %}">4 · Confirmed</li>
</ol>
HA_EOF
  cat > "$STAGE/templates/bookings/book.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block title %}Book {{ service.name }} · Healthy Angel{% endblock %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container" style="padding-top:24px;padding-bottom:40px">
  {% include "bookings/_steps.html" with step=1 %}
  <div class="layout">
    <form method="post" class="main stack" style="margin-top:0">{% csrf_token %}
      <div class="card">
        <h2 style="font-size:21px">Who is this booking for?</h2>
        <div class="patient-opts">
          {% for m in family %}
          <label class="patient-opt"><input type="radio" name="patient" value="{{ m.pk }}" {% if selected_patient == m.pk|stringformat:"s" %}checked{% endif %} required><span><strong>{{ m.name }}</strong><span class="small muted">{{ m.get_relation_display }}{% if m.city %} · {{ m.city }}{% endif %}</span></span></label>
          {% endfor %}
          <a class="patient-opt" href="{% url 'accounts:family_add' %}?next={{ request.path|urlencode }}"><span style="border-style:dashed;text-align:center;height:100%"><strong>+ Add family member</strong><span class="small muted">Parent, child, spouse…</span></span></a>
        </div>
      </div>

      <div class="card">
        <h2 style="font-size:21px;margin-bottom:4px">Choose a date and time</h2>
        <p class="small muted" style="margin:0">{% if service.booking_mode == "request" %}The provider confirms your request, usually within a few hours. You're only charged once — if they decline, you get a full refund.{% else %}Instant confirmation after payment.{% endif %}</p>
        {% for day, slots in days.items %}
          <div class="day-label">{{ day|date:"l, d F" }}</div>
          <div class="slot-grid">{% for s in slots %}<label class="slot"><input type="radio" name="slot" value="{{ s.pk }}" {% if selected_slot == s.pk|stringformat:"s" %}checked{% endif %} {% if service.booking_mode == "instant" %}required{% endif %}><span>{{ s.start|date:"h:i A" }}</span></label>{% endfor %}</div>
        {% empty %}
          <div class="empty">No online slots in the next two weeks.{% if service.booking_mode == "request" %} Send your preferred time in the notes and the provider will confirm.{% else %} <a href="{{ provider.get_absolute_url }}#enquire">Send an enquiry</a>.{% endif %}</div>
        {% endfor %}
      </div>

      <div class="card">
        {% if is_home %}<div class="field"><label for="home_address">Address for the home visit</label><textarea id="home_address" name="home_address" rows="2" placeholder="Leave blank to use the address saved for this family member"></textarea></div>{% endif %}
        <div class="field" style="margin:0"><label for="notes">Notes for the provider <span class="muted tiny">(optional)</span></label><textarea id="notes" name="notes" rows="2" placeholder="e.g. uses a walker; please call my mother 30 minutes before"></textarea></div>
      </div>
      <button class="btn btn-primary" type="submit" style="align-self:flex-start;padding:14px 28px">Continue to review</button>
    </form>

    <aside class="side">
      <div class="card raised">
        <div class="tiny muted">You're booking</div>
        <h3 style="margin:4px 0">{{ service.name }}</h3>
        <div class="small"><a href="{{ provider.get_absolute_url }}">{{ provider.name }}</a>{% if provider.is_verified %} <span class="badge badge-verified">Verified</span>{% endif %}</div>
        <div class="small muted" style="margin-top:6px">{{ service.duration_minutes }} min · {{ service.get_mode_display }}</div>
        {% if service.description %}<p class="small" style="margin:10px 0 0">{{ service.description }}</p>{% endif %}
        <div class="price" style="margin-top:12px">{{ service.price|inr }}</div>
        {% if service.preparation_instructions %}<div class="small" style="margin-top:12px;background:var(--sky);padding:10px;border-radius:10px"><strong>From the provider:</strong> {{ service.preparation_instructions }}</div>{% endif %}
      </div>
    </aside>
  </div>
</section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/bookings/cancel.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container narrow" style="padding-top:24px;padding-bottom:40px"><div class="card card-lg">
  <h1 style="font-size:26px">Cancel booking {{ booking.reference }}?</h1>
  <p>{{ booking.service.name }} with {{ booking.provider.name }} for {{ booking.patient.name }}{% if booking.scheduled_start %} on {{ booking.scheduled_start|date:"D d M, h:i A" }}{% endif %}.</p>
  <div class="small" style="background:var(--bg);padding:12px;border-radius:10px;margin-bottom:16px"><strong>Policy:</strong> {{ booking.provider.cancellation_summary }}<br><strong>If you cancel now, your refund is {{ refund|inr }}.</strong></div>
  <form method="post">{% csrf_token %}
    <div class="field"><label for="reason">Reason <span class="muted tiny">(optional)</span></label><input type="text" id="reason" name="reason" maxlength="200"></div>
    <div class="row"><button class="btn btn-danger-solid" type="submit">Yes, cancel booking</button><a class="btn btn-outline" href="{{ booking.get_absolute_url }}">Keep booking</a>{% if booking.status == "confirmed" %}<a class="btn btn-soft" href="{% url 'bookings:reschedule' booking.reference %}">Reschedule instead</a>{% endif %}</div>
  </form>
</div></section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/bookings/detail.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block title %}Booking {{ booking.reference }} · Healthy Angel{% endblock %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container" style="padding-top:24px;padding-bottom:40px">
  {% if booking.status == "confirmed" or booking.status == "payment_successful" %}{% include "bookings/_steps.html" with step=4 %}{% endif %}
  <div class="layout">
    <div class="main stack" style="margin-top:0">
      <div class="card card-lg raised">
        {% if booking.status == "confirmed" %}
          <div class="row">{% icon "check" 30 "#2E7D16" %}<h1 style="margin:0;font-size:28px">Booking confirmed</h1></div>
          <p class="muted" style="margin-top:8px">A confirmation has been sent to you{% if booking.patient.phone %}, and to {{ booking.patient.name }} by SMS{% endif %}.</p>
        {% elif booking.status == "payment_successful" %}
          <h1 style="font-size:28px">Paid — waiting for the provider to confirm</h1>
          <p class="muted">We'll let you know as soon as {{ booking.provider.name }} confirms. If they can't, you'll get a full refund automatically.</p>
        {% else %}
          <h1 style="font-size:28px">Booking {{ booking.reference }}</h1>
        {% endif %}
        <div class="row" style="gap:10px;margin-bottom:12px"><span class="{{ booking.status|status_class }}">{{ booking.get_status_display }}</span><span class="tiny muted">Booking ID {{ booking.reference }}</span></div>
        <table class="summary">
          <tr><th>Service</th><td>{{ booking.service.name }}</td></tr>
          <tr><th>Provider</th><td><a href="{{ booking.provider.get_absolute_url }}">{{ booking.provider.name }}</a></td></tr>
          <tr><th>Patient</th><td>{{ booking.patient.name }}</td></tr>
          <tr><th>Date &amp; time</th><td>{% if booking.scheduled_start %}{{ booking.scheduled_start|date:"l d M Y, h:i A" }}{% else %}To be confirmed{% endif %}</td></tr>
          <tr><th>Where</th><td>{% if booking.service.mode == "home" %}Home visit · {{ booking.home_address }}{% elif booking.service.mode == "online" %}Online — link will be shared by the provider{% else %}{{ booking.provider.address }}, {{ booking.provider.city }}{% endif %}</td></tr>
          <tr class="total"><td>{% if booking.is_paid %}Amount paid{% else %}Amount due{% endif %}</td><td>{{ booking.total_amount|inr }}</td></tr>
          {% if booking.refund_amount %}<tr><th>Refund</th><td>{{ booking.refund_amount|inr }}</td></tr>{% endif %}
        </table>
        {% if booking.service.preparation_instructions %}<div class="small" style="margin-top:14px;background:var(--sky);padding:12px;border-radius:10px"><strong>Preparation (from the provider):</strong> {{ booking.service.preparation_instructions }}</div>{% endif %}
        <div class="row" style="margin-top:18px">
          {% if booking.status == "created" or booking.status == "payment_pending" %}<a class="btn btn-primary" href="{% url 'bookings:review' booking.reference %}">Complete payment</a>{% endif %}
          {% if booking.status == "confirmed" or booking.status == "rescheduled" %}<a class="btn btn-outline" href="{% url 'bookings:reschedule' booking.reference %}">Reschedule</a>{% endif %}
          {% if booking.can_cancel %}<a class="btn btn-outline" href="{% url 'bookings:cancel' booking.reference %}">Cancel booking</a>{% endif %}
          {% if can_review %}<a class="btn btn-primary" href="{% url 'bookings:feedback' booking.reference %}">Leave a review</a>{% endif %}
          {% if booking.status == "completed" %}<a class="btn btn-soft" href="{% url 'bookings:book' booking.service_id %}?for={{ booking.patient_id }}">Book again</a>{% endif %}
          {% if booking.provider.phone %}<a class="btn btn-outline" href="tel:{{ booking.provider.phone }}">Call provider</a>{% endif %}
        </div>
      </div>
      {% if refunds %}<div class="card"><h2 style="font-size:20px">Refund tracking</h2>{% for r in refunds %}<div class="list-item"><div><strong>{{ r.amount|inr }}</strong> · {{ r.reason }}<div class="tiny muted">Started {{ r.created_at|date:"d M Y" }} · expected by {{ r.expected_by|date:"d M Y" }}{% if r.gateway_refund_id %} · Ref {{ r.gateway_refund_id }}{% endif %}</div></div><span class="status">{{ r.get_status_display }}</span></div>{% endfor %}</div>{% endif %}
    </div>
    <aside class="side"><div class="card"><h3>Booking history</h3><ul class="timeline">{% for e in events %}<li><strong style="color:var(--navy)">{{ e.get_status_display }}</strong>{% if e.note %} — {{ e.note }}{% endif %}<div class="tiny muted">{{ e.created_at|date:"d M Y, h:i A" }}</div></li>{% endfor %}</ul></div></aside>
  </div>
</section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/bookings/reschedule.html" <<'HA_EOF'
{% extends "base.html" %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container narrow" style="padding-top:24px;padding-bottom:40px"><form method="post" class="card card-lg">{% csrf_token %}
  <h1 style="font-size:26px">Reschedule {{ booking.reference }}</h1>
  <p class="muted">Currently: {{ booking.scheduled_start|date:"l d M, h:i A" }}. Choose a new time — no extra payment needed.</p>
  {% for day, slots in days.items %}<div class="day-label">{{ day|date:"l, d F" }}</div><div class="slot-grid">{% for s in slots %}<label class="slot"><input type="radio" name="slot" value="{{ s.pk }}" required><span>{{ s.start|date:"h:i A" }}</span></label>{% endfor %}</div>
  {% empty %}<p class="empty">No other times are available online. Please call the provider.</p>{% endfor %}
  <div class="row" style="margin-top:18px"><button class="btn btn-primary" type="submit">Confirm new time</button><a class="btn btn-outline" href="{{ booking.get_absolute_url }}">Back</a></div>
</form></section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/bookings/review.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block title %}Review &amp; pay · {{ booking.reference }}{% endblock %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container narrow" style="padding-top:24px;padding-bottom:40px">
  {% include "bookings/_steps.html" with step=2 %}
  <div class="card card-lg raised">
    <h1 style="font-size:26px">Review your booking</h1>
    <table class="summary">
      <tr><th>Service</th><td>{{ booking.service.name }}</td></tr>
      <tr><th>Provider</th><td>{{ booking.provider.name }}</td></tr>
      <tr><th>Patient</th><td>{{ booking.patient.name }} ({{ booking.patient.get_relation_display }})</td></tr>
      <tr><th>Date &amp; time</th><td>{% if booking.scheduled_start %}{{ booking.scheduled_start|date:"l d M Y, h:i A" }}{% else %}To be confirmed by provider{% endif %}</td></tr>
      <tr><th>Duration</th><td>{{ booking.service.duration_minutes }} minutes · {{ booking.service.get_mode_display }}</td></tr>
      {% if booking.home_address %}<tr><th>Address</th><td>{{ booking.home_address }}</td></tr>{% endif %}
      <tr><th>Service fee</th><td>{{ booking.service_fee|inr }}</td></tr>
      <tr><th>Platform fee</th><td>{{ booking.platform_fee|inr }}</td></tr>
      <tr><th>Taxes (GST on platform fee)</th><td>{{ booking.tax_amount|inr }}</td></tr>
      <tr class="total"><td>Total payable</td><td>{{ booking.total_amount|inr }}</td></tr>
    </table>
    <div class="small" style="margin-top:16px;background:var(--bg);padding:12px;border-radius:10px"><strong style="color:var(--navy)">Cancellation &amp; refunds:</strong> {{ booking.provider.cancellation_summary }} Nothing is added after you approve this total.</div>
    <form method="post" action="{% url 'payments:pay_booking' booking.reference %}" style="margin-top:18px">{% csrf_token %}
      <button class="btn btn-primary btn-block" type="submit" style="padding:16px">Pay {{ booking.total_amount|inr }} securely</button>
    </form>
    <p class="tiny muted" style="margin:10px 0 0;text-align:center">UPI · Debit &amp; credit cards (incl. international) · Net banking · Wallets. Your slot is held for a few minutes while you pay.</p>
  </div>
  <p class="small" style="margin-top:14px"><a href="{% url 'bookings:book' booking.service_id %}">← Change patient or time</a></p>
</section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/bookings/review_form.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container narrow" style="padding-top:24px;padding-bottom:40px"><div class="card card-lg">
  <h1 style="font-size:26px">How was {{ booking.service.name }} with {{ booking.provider.name }}?</h1>
  <form method="post">{% csrf_token %}
    <div class="field"><span class="label">{{ form.rating.label }}</span><div class="row">{% for r in form.rating %}<label class="check">{{ r.tag }} {{ r.choice_label }}</label>{% endfor %}</div>{{ form.rating.errors }}</div>
    {% field form.delivered_as_booked %}{% field form.punctual %}{% field form.staff_helpful %}{% field form.facility_clean %}{% field form.comment %}
    <button class="btn btn-primary" type="submit">Publish review</button>
  </form>
</div></section>
{% endblock %}
HA_EOF
}

write_templates_care() {
  mkdir -p "$STAGE/templates/care"
  cat > "$STAGE/templates/care/console.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block title %}Care team console · Healthy Angel{% endblock %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container" style="padding-top:24px;padding-bottom:40px">
  <h1 style="font-size:28px">Care team console</h1>
  <div class="card" style="border:2px solid var(--red);margin-bottom:16px"><h2 style="font-size:20px;color:#8E1B1B">Open emergency alerts</h2>
    {% for a in alerts %}<div class="list-item"><div><strong style="color:var(--navy)">{{ a.subscription.parent.name }}</strong> · {{ a.created_at|timesince }} ago<div class="small">{{ a.description|truncatechars:120 }}</div><div class="tiny muted">Family: {{ a.subscription.subscriber.email }}</div></div><span class="{{ a.status|status_class }}">{{ a.get_status_display }}</span><a class="btn btn-danger-solid btn-sm" href="{% url 'care:console_alert' a.pk %}">Respond</a></div>
    {% empty %}<p class="empty">No open alerts.</p>{% endfor %}</div>
  <div class="card"><div class="row between"><h2 style="font-size:20px;margin:0">Families</h2><a href="?mine={% if mine %}0{% else %}1{% endif %}" class="small">{% if mine %}Show all{% else %}Show only mine{% endif %}</a></div>
    <div class="table-wrap"><table><thead><tr><th>Parent</th><th>Plan</th><th>Town</th><th>Status</th><th>Paid until</th><th>Care manager</th><th></th></tr></thead><tbody>
    {% for s in subs %}<tr><td>{{ s.parent.name }}</td><td>{{ s.plan.name }}</td><td>{{ s.parent.city }}</td><td><span class="{{ s.status|status_class }}">{{ s.get_status_display }}</span></td><td>{{ s.paid_until|date:"d M"|default:"—" }}</td><td>{{ s.care_manager.get_full_name|default:"Unassigned" }}</td><td><a class="btn btn-outline btn-sm" href="{% url 'care:console_subscription' s.pk %}">Open</a></td></tr>
    {% empty %}<tr><td colspan="7" class="empty">No families yet.</td></tr>{% endfor %}</tbody></table></div></div>
</section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/care/console_alert.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container narrow" style="padding-top:24px;padding-bottom:40px">
  <p class="small"><a href="{% url 'care:console' %}">← Console</a></p>
  <div class="card card-lg" style="border:2px solid var(--red)">
    <h1 style="font-size:26px">Emergency: {{ alert.subscription.parent.name }}</h1>
    <p>{{ alert.description }}</p>
    <p class="small">Raised {{ alert.created_at|date:"d M, h:i A" }} · Preferred hospital: {{ alert.subscription.preferred_hospital|default:"—" }} (ID {{ alert.subscription.hospital_patient_id|default:"—" }}) · Local contact: {{ alert.subscription.local_contact_name }} {{ alert.subscription.local_contact_phone }} · Parent phone: {{ alert.subscription.parent.phone }} · Family: {{ alert.subscription.subscriber.profile.phone }} · Deposit pre-authorised: {{ alert.subscription.emergency_deposit_authorised|yesno:"Yes,No" }}</p>
    <ul class="timeline">{% for u in alert.updates.all %}<li>{{ u.message }}<div class="tiny muted">{{ u.created_at|date:"d M, h:i A" }} · {{ u.author.get_full_name }}</div></li>{% endfor %}</ul>
    <form method="post">{% csrf_token %}<div class="form-grid">{% field form.status %}{% field form.hospital %}</div>{% field form.message %}<button class="btn btn-danger-solid">Send update to family</button></form>
  </div>
</section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/care/console_subscription.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container" style="padding-top:24px;padding-bottom:40px">
  <p class="small"><a href="{% url 'care:console' %}">← Console</a></p>
  <div class="layout">
    <div class="main stack" style="margin-top:0">
      <div class="card"><h1 style="font-size:26px">{{ sub.parent.name }}</h1><p class="small" style="margin:0">{{ sub.parent.get_relation_display }} of {{ sub.subscriber.get_full_name|default:sub.subscriber.email }} ({{ sub.subscriber.profile.country }}) · {{ sub.plan.name }}<br>{{ sub.parent.address }}, {{ sub.parent.city }} · {{ sub.parent.phone }}<br>Medical notes: {{ sub.parent.medical_notes|default:"—" }}</p>
        {% if not sub.care_manager %}<form method="post" style="margin-top:12px">{% csrf_token %}<button class="btn btn-navy btn-sm" name="assign" value="1">Assign to me</button></form>{% endif %}</div>
      <div class="card"><h2 style="font-size:20px">Visits</h2>{% for v in visits %}<div class="list-item"><div><strong style="color:var(--navy)">{{ v.get_kind_display }}</strong> · {{ v.scheduled_for|date:"d M, h:i A" }}<div class="small muted">{{ v.staff_name }}{% if v.blood_pressure %} · BP {{ v.blood_pressure }}{% endif %}{% if v.report_sent_at %} · report sent{% endif %}</div></div><span class="status">{{ v.get_status_display }}</span></div>{% empty %}<p class="empty">No visits logged.</p>{% endfor %}</div>
    </div>
    <form method="post" class="side card">{% csrf_token %}<h2 style="font-size:20px">Log a visit</h2>
      {% field form.kind %}{% field form.scheduled_for %}{% field form.staff_name %}{% field form.status %}
      <div class="form-grid">{% field form.blood_pressure %}{% field form.pulse %}{% field form.blood_sugar %}{% field form.spo2 %}{% field form.weight_kg %}</div>{% field form.medicines_checked %}{% field form.notes %}
      <p class="tiny muted">Saving a completed visit emails the report to the family (if the parent consented).</p>
      <button class="btn btn-primary btn-block">Save visit</button></form>
  </div>
</section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/care/detail.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block title %}{{ sub.plan.name }} for {{ sub.parent.name }} · Healthy Angel{% endblock %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container" style="padding-top:24px;padding-bottom:40px">
  <div class="row between" style="margin-bottom:16px">
    <div><div class="tiny muted">Care for Parents</div><h1 style="margin:0;font-size:28px">{{ sub.parent.name }} · {{ sub.plan.name }} plan</h1>
      <div class="row small" style="gap:8px;margin-top:6px"><span class="{{ sub.status|status_class }}">{{ sub.get_status_display }}</span>{% if sub.paid_until %}<span class="muted">Paid until {{ sub.paid_until|date:"d M Y" }}</span>{% endif %}</div></div>
    <form method="post" action="{% url 'payments:pay_subscription' sub.pk %}">{% csrf_token %}<button class="btn btn-primary">{% if sub.status == "pending_payment" %}Pay first month · {{ sub.plan.price_monthly|inr }}{% else %}Pay next month · {{ sub.plan.price_monthly|inr }}{% endif %}</button></form>
  </div>
  <div class="layout">
    <div class="main stack" style="margin-top:0">
      {% if sub.is_active %}
      <div class="card" style="border:2px solid var(--red)">
        <h2 style="font-size:20px;color:#8E1B1B">Emergency?</h2>
        <p class="small">If it's life-threatening, call {{ EMERGENCY_NUMBERS }} first. Then alert your care team — they'll go to the hospital and keep you updated.</p>
        <form method="post" action="{% url 'care:raise_alert' sub.pk %}">{% csrf_token %}{% field alert_form.description %}<button class="btn btn-danger-solid">Alert care team now</button></form>
      </div>
      {% endif %}
      {% for a in alerts %}
      <div class="card"><div class="row between"><strong style="color:var(--navy)">Alert · {{ a.created_at|date:"d M, h:i A" }}</strong><span class="{{ a.status|status_class }}">{{ a.get_status_display }}</span></div><p class="small" style="margin:6px 0">{{ a.description }}</p>{% if a.response_minutes is not None %}<div class="tiny muted">Care team responded in {{ a.response_minutes }} min{% if a.hospital %} · {{ a.hospital }}{% endif %}</div>{% endif %}
        <ul class="timeline" style="margin-top:10px">{% for u in a.updates.all %}<li>{{ u.message }}<div class="tiny muted">{{ u.created_at|date:"d M, h:i A" }}</div></li>{% endfor %}</ul></div>
      {% endfor %}
      <div class="card"><h2 style="font-size:20px">Visit reports</h2>
        {% for v in visits %}<div class="list-item" style="display:block"><div class="row between"><strong style="color:var(--navy)">{{ v.get_kind_display }} · {{ v.scheduled_for|date:"d M Y, h:i A" }}</strong><span class="status {% if v.status == 'done' %}status-completed{% endif %}">{{ v.get_status_display }}</span></div>
          {% if v.status == "done" %}<div class="row small" style="gap:8px;margin-top:6px">{% if v.blood_pressure %}<span class="chip">BP {{ v.blood_pressure }}</span>{% endif %}{% if v.pulse %}<span class="chip">Pulse {{ v.pulse }}</span>{% endif %}{% if v.blood_sugar %}<span class="chip">Sugar {{ v.blood_sugar }}</span>{% endif %}{% if v.spo2 %}<span class="chip">SpO₂ {{ v.spo2 }}%</span>{% endif %}{% if v.weight_kg %}<span class="chip">{{ v.weight_kg }} kg</span>{% endif %}{% if v.medicines_checked %}<span class="chip chip-green">Medicines checked</span>{% endif %}</div>{% endif %}
          {% if v.notes %}<p class="small" style="margin:6px 0 0">{{ v.notes }}</p>{% endif %}<div class="tiny muted">{{ v.staff_name }}</div></div>
        {% empty %}<p class="empty">Visit reports will appear here after the first visit.</p>{% endfor %}
      </div>
    </div>
    <aside class="side stack" style="margin-top:0">
      <div class="card"><h3>Care team</h3><p class="small" style="margin:0">{% if sub.care_manager %}Care manager: <strong>{{ sub.care_manager.get_full_name|default:sub.care_manager.email }}</strong>{% else %}A care manager will be assigned within one working day of activation.{% endif %}</p></div>
      <div class="card small"><h3>Emergency protocol on file</h3>
        <p style="margin:0">Preferred hospital: {{ sub.preferred_hospital|default:"—" }}<br>Ambulance: {{ sub.ambulance_contact|default:"108" }}<br>Local contact: {{ sub.local_contact_name|default:"—" }} {{ sub.local_contact_phone }}<br>Admission deposit pre-authorised: {{ sub.emergency_deposit_authorised|yesno:"Yes,No" }}</p></div>
      <div class="card small"><h3>Payments</h3>{% for p in payments %}<div class="row between"><span>{{ p.created_at|date:"d M Y" }}</span><span>{{ p.amount|inr }} · {{ p.get_status_display }}</span></div>{% empty %}<p class="muted" style="margin:0">No payments yet.</p>{% endfor %}</div>
    </aside>
  </div>
</section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/care/plans.html" <<'HA_EOF'
{% extends "base.html" %}{% load static ha %}
{% block title %}Care for Parents · Healthy Angel{% endblock %}
{% block content %}
<section class="hero"><div class="container">
  <div class="hero-copy">
    <span class="pill-note">For families abroad · Kerala-side care team</span>
    <h1>Care for your loved ones back home.</h1>
    <p class="lead">Regular nurse visits, doctor consultations, someone to go with them to hospital, and an emergency protocol that starts the moment something goes wrong — with a report sent to you after every visit.</p>
    <a class="btn btn-primary" href="#plans">Choose a plan</a>
  </div>
  <div class="parents-card card card-lg raised"><img src="{% static 'img/logo-mark.png' %}" alt="">
    <h3>Our emergency protocol</h3>
    <ul class="small" style="padding-left:18px;margin:0">
      <li>Preferred hospital chosen and records ready at onboarding</li>
      <li>Ambulance contact and a local contact on file</li>
      <li>Care manager goes to the hospital</li>
      <li>Updates sent to you throughout</li>
      <li>Optional pre-authorised admission deposit, so care isn't delayed</li>
    </ul></div>
</div></section>
<section class="container section" id="plans">
  <h2>Plans</h2><p class="muted">Per parent, per month. Cancel any time. Medicines, tests and hospital bills are paid separately.</p>
  <div class="grid grid-3" style="margin-top:20px">
    {% for p in plans %}
    <div class="plan{% if p.is_popular %} popular{% endif %}">
      {% if p.is_popular %}<span class="ribbon">Most popular</span>{% endif %}
      <h3 style="margin:0;font-size:22px">{{ p.name }}</h3>
      <div class="price" style="font-size:32px">{{ p.price_monthly|inr }}<span class="small muted" style="font-weight:600"> /month</span></div>
      <p class="small" style="margin:0">{{ p.tagline }}</p>
      <ul>{% for f in p.feature_list %}<li>{{ f }}</li>{% endfor %}</ul>
      <a class="btn {% if p.is_popular %}btn-primary{% else %}btn-outline-green{% endif %} btn-block" style="margin-top:auto" href="{% url 'care:subscribe' p.slug %}">Choose {{ p.name }}</a>
    </div>
    {% empty %}<p class="muted">Plans will appear here once added in the admin (or run <code>seed_demo</code>).</p>{% endfor %}
  </div>
</section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/care/subscribe.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block title %}{{ plan.name }} plan · Healthy Angel{% endblock %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container section"><div class="layout">
  <form method="post" class="main card card-lg">{% csrf_token %}
    <h1 style="font-size:28px">Set up {{ plan.name }} for your parent</h1>
    {{ form.non_field_errors }}
    {% field form.parent_choice %}
    <fieldset class="card" style="background:var(--bg);border:0;margin-bottom:16px"><legend class="label">New parent (if adding)</legend>
      <div class="form-grid">{% field form.new_parent_name %}{% field form.new_parent_relation %}{% field form.new_parent_phone %}{% field form.new_parent_city %}</div>{% field form.new_parent_address %}</fieldset>
    <h3>Emergency protocol</h3>
    <div class="form-grid">{% field form.preferred_hospital %}{% field form.ambulance_contact %}{% field form.local_contact_name %}{% field form.local_contact_phone %}</div>
    {% field form.emergency_deposit_authorised %}{% field form.agree %}
    <button class="btn btn-primary" type="submit">Continue to payment</button>
  </form>
  <aside class="side"><div class="plan popular"><h3 style="margin:0">{{ plan.name }}</h3><div class="price">{{ plan.price_monthly|inr }}<span class="small muted"> /month</span></div><ul>{% for f in plan.feature_list %}<li>{{ f }}</li>{% endfor %}</ul></div></aside>
</div></section>
{% endblock %}
HA_EOF
}

write_templates_core() {
  mkdir -p "$STAGE/templates/core"
  cat > "$STAGE/templates/core/emergency.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block title %}Emergency · Healthy Angel{% endblock %}
{% block content %}
<section class="container section narrow stack">
  <div class="card card-lg" style="border:2px solid var(--red)">
    <div class="row">{% icon "alert" 32 "#C62828" %}<h1 style="margin:0;color:#8E1B1B">In a medical emergency, call {{ EMERGENCY_NUMBERS }} first.</h1></div>
    <p style="margin-top:12px">Ambulance and emergency services respond fastest. Healthy Angel is not an emergency service, but Care for Parents members can alert their care team, who will go to the hospital, coordinate with doctors and keep the family updated.</p>
    <a class="btn btn-danger-solid" href="tel:108">{% icon "phone" 18 "#fff" %} Call 108</a>
  </div>
  {% if user.is_authenticated %}
    {% for s in subscriptions %}
    <div class="card">
      <h2 style="font-size:22px">Alert the care team for {{ s.parent.name }}</h2>
      <p class="small muted">Plan: {{ s.plan.name }} · Preferred hospital: {{ s.preferred_hospital|default:"not set" }}</p>
      <form method="post" action="{% url 'care:raise_alert' s.pk %}">{% csrf_token %}
        <div class="field"><label for="d{{ s.pk }}">What's happening?</label><textarea id="d{{ s.pk }}" name="description" rows="3" required></textarea></div>
        <button class="btn btn-danger-solid" type="submit">Send emergency alert</button>
      </form>
    </div>
    {% empty %}
    <div class="card"><p style="margin:0">You don't have an active Care for Parents plan. <a href="{% url 'care:plans' %}">See how the emergency protocol works</a>.</p></div>
    {% endfor %}
  {% else %}
    <div class="card"><p style="margin:0">Care for Parents members: <a href="{% url 'login' %}?next={% url 'core:emergency' %}">sign in</a> to alert your care team.</p></div>
  {% endif %}
</section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/core/for_providers.html" <<'HA_EOF'
{% extends "base.html" %}
{% block title %}For providers · Healthy Angel{% endblock %}
{% block content %}
<section class="hero"><div class="container">
  <div class="hero-copy">
    <span class="pill-note">For hospitals, clinics, labs, nursing and care services</span>
    <h1>Reach families in Kerala and abroad who are looking for you.</h1>
    <p class="lead">List your services with published prices, accept online bookings and payments, manage your calendar and get settlement reports — in one simple dashboard.</p>
    <div class="row">
      {% if user.is_authenticated %}<a class="btn btn-primary" href="{% url 'providers:dash_setup' %}">Set up your provider profile</a>
      {% else %}<a class="btn btn-primary" href="{% url 'accounts:signup' %}">Create a provider account</a>{% endif %}
      <a class="btn btn-outline" href="{% url 'core:policies' %}">Read our policies</a>
    </div>
  </div>
</div></section>
<section class="container section grid grid-3">
  <div class="card"><h3>Verified listing</h3><p class="small">We check your registration and qualifications. Verified providers get a badge that families trust.</p></div>
  <div class="card"><h3>Bookings & payments</h3><p class="small">Instant or request-and-confirm bookings, online payment, reminders to patients and fewer no-shows.</p></div>
  <div class="card"><h3>Fair and transparent</h3><p class="small">A small commission on completed online bookings. Sponsored placement is optional and always labelled.</p></div>
</section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/core/home.html" <<'HA_EOF'
{% extends "base.html" %}{% load static ha %}
{% block content %}
<section class="hero2">
  <div class="hero2-art">
    <img class="hero-photo baked" src="{% static 'img/hero-default.jpg' %}" alt="A smiling three-generation family">
    <p class="hv-tag">A Health Partner<br>for Every Stage of Life</p>
  </div>
  <div class="hero2-copy">
    <div class="hero2-in">
      <h1>Healthcare for You<br>and Your Loved Ones</h1>
      <p class="sub">Discover, Compare, Book and Manage<br>All Your Healthcare Needs — In One Place.</p>
      <form class="sbar" action="{% url 'providers:search' %}" method="get" role="search">
        <label class="sb-cat"><span class="sr-only">Type of service</span>
          <select name="category"><option value="">All Services</option>{% for c in categories %}<option value="{{ c.slug }}">{{ c.name }}</option>{% endfor %}</select></label>
        <label class="sb-q">{% icon "search" 17 "#2E7D16" %}<span class="sr-only">Search</span><input name="q" placeholder="Search doctors, hospitals, tests..."></label>
        <label class="sb-city">{% icon "pin" 17 "#1B6FC2" %}<span class="sr-only">Location</span><input name="city" placeholder="Thiruvalla, Kerala"></label>
        <button class="btn btn-primary sb-go" type="submit">Search</button>
      </form>
      <div class="pills">
        <a href="{% url 'providers:search' %}?category=doctors-clinics">{% icon "calendar" 15 "#1B6FC2" %} Book Doctor</a>
        <a href="{% url 'providers:search' %}?category=diagnostics">{% icon "diagnostics" 15 "#1B6FC2" %} Lab Tests</a>
        <a href="{% url 'providers:search' %}?category=pharmacy">{% icon "pharmacy" 15 "#1B6FC2" %} Buy Medicines</a>
        <a href="{% url 'providers:search' %}?category=home-nursing">{% icon "home" 15 "#1B6FC2" %} Home Care</a>
        <a href="{% url 'providers:search' %}?category=elderly-care">{% icon "family" 15 "#1B6FC2" %} Senior Care</a>
      </div>
    </div>
  </div>
</section>

<section class="container svc-wrap" aria-label="Services">
  <div class="svc-tiles">
    <a class="tile" href="{% url 'providers:search' %}?category=doctors-clinics"><span class="ti"><svg viewBox="0 0 48 48" width="46" height="46" aria-hidden="true"><path d="M13 6v13a8 8 0 0 0 16 0V6" fill="none" stroke="#1B4F9C" stroke-width="3" stroke-linecap="round"/><path d="M21 27v4a8 8 0 0 0 16 0v-4" fill="none" stroke="#1B4F9C" stroke-width="3" stroke-linecap="round"/><circle cx="37" cy="22" r="5" fill="#2BB3B3" stroke="#1B4F9C" stroke-width="2.5"/><circle cx="13" cy="6" r="2.4" fill="#1B4F9C"/><circle cx="29" cy="6" r="2.4" fill="#1B4F9C"/></svg></span><strong>Doctors &amp; Consultations</strong><span>Book Appointments</span></a>
    <a class="tile" href="{% url 'providers:search' %}?category=hospitals"><span class="ti"><svg viewBox="0 0 48 48" width="46" height="46" aria-hidden="true"><rect x="8" y="16" width="32" height="27" rx="2" fill="#3A86E0"/><rect x="8" y="16" width="32" height="6" fill="#1B4F9C"/><rect x="17" y="3" width="14" height="13" rx="2.5" fill="#fff" stroke="#E53935" stroke-width="2"/><path d="M24 6v7M20.5 9.5h7" stroke="#E53935" stroke-width="3" stroke-linecap="round"/><g fill="#fff"><rect x="12" y="26" width="5" height="5" rx="1"/><rect x="21.5" y="26" width="5" height="5" rx="1"/><rect x="31" y="26" width="5" height="5" rx="1"/><rect x="20" y="34" width="8" height="9" rx="1"/></g></svg></span><strong>Hospitals</strong><span>Find &amp; Book Treatments</span></a>
    <a class="tile" href="{% url 'providers:search' %}?category=diagnostics"><span class="ti"><svg viewBox="0 0 48 48" width="46" height="46" aria-hidden="true"><path d="M14 31h20l5 9a3.5 3.5 0 0 1-3 5.2H12A3.5 3.5 0 0 1 9 40z" fill="#2FA6E0"/><path d="M18 5h12M20.5 5v13L8.5 38.5A4.5 4.5 0 0 0 12.4 45h23.2a4.5 4.5 0 0 0 3.9-6.5L27.5 18V5" fill="none" stroke="#1B4F9C" stroke-width="3" stroke-linejoin="round" stroke-linecap="round"/><circle cx="20" cy="37" r="2" fill="#fff"/><circle cx="28" cy="34" r="1.6" fill="#fff"/></svg></span><strong>Diagnostics</strong><span>Book Lab &amp; Imaging Tests</span></a>
    <a class="tile" href="{% url 'providers:search' %}?category=pharmacy"><span class="ti"><svg viewBox="0 0 48 48" width="46" height="46" aria-hidden="true"><g transform="rotate(-45 24 24)"><rect x="5" y="14" width="38" height="20" rx="10" fill="#2FA6E0"/><path d="M24 14h9a10 10 0 0 1 0 20h-9z" fill="#3DBE6B"/><rect x="11" y="18" width="12" height="3.5" rx="1.7" fill="#fff" opacity=".55"/></g></svg></span><strong>Pharmacy</strong><span>Order Medicines Online</span></a>
    <a class="tile" href="{% url 'providers:search' %}?category=home-nursing"><span class="ti"><svg viewBox="0 0 48 48" width="46" height="46" aria-hidden="true"><rect x="9" y="22" width="30" height="21" rx="2" fill="#E3F5DA" stroke="#2E7D16" stroke-width="2.5"/><path d="M3.5 25L24 6l20.5 19" fill="none" stroke="#2E9E3F" stroke-width="4" stroke-linecap="round" stroke-linejoin="round"/><path d="M24 26v11M18.5 31.5h11" stroke="#2E9E3F" stroke-width="4" stroke-linecap="round"/></svg></span><strong>Home Care</strong><span>Nursing, Rehab &amp; Post-Surgery Care</span></a>
    <a class="tile" href="{% url 'providers:search' %}?category=elderly-care"><span class="ti"><svg viewBox="0 0 48 48" width="46" height="46" aria-hidden="true"><circle cx="15" cy="14" r="6.5" fill="#F0C39C"/><path d="M8.5 13c0-5 3-7.5 6.5-7.5s6.5 2.5 6.5 7.5c-1.5-3-3.5-4-6.5-4s-5 1-6.5 4z" fill="#E6E6E6"/><path d="M3 43c0-9 4-15 12-15s12 6 12 15z" fill="#F2A23A"/><circle cx="33" cy="16" r="6" fill="#F0C39C"/><path d="M27 15c0-5 2.5-7.5 6-7.5s6 2.5 6 7.5c-1.5-3-3-4-6-4s-4.5 1-6 4z" fill="#D8D8D8"/><path d="M22 43c0-8 4-13 11-13s11 5 11 13z" fill="#2F7BD8"/></svg></span><strong>Senior Care</strong><span>Assisted Living, Old Age Homes</span></a>
    <a class="tile" href="{% url 'providers:search' %}?category=palliative-care"><span class="ti"><svg viewBox="0 0 48 48" width="46" height="46" aria-hidden="true"><path d="M24 31s-10-6-10-13.5a5.5 5.5 0 0 1 10-3.2 5.5 5.5 0 0 1 10 3.2C34 25 24 31 24 31z" fill="#F5A623"/><path d="M3 34c6-2.5 11-2.5 15 0h12c4-2.5 9-2.5 15 0l-6 9H9z" fill="#2F7BD8"/></svg></span><strong>Palliative Care</strong><span>Compassionate End-of-Life Care</span></a>
    <a class="tile" href="{% url 'providers:search' %}?category=preventive-health"><span class="ti"><svg viewBox="0 0 48 48" width="46" height="46" aria-hidden="true"><path d="M24 6c6.5 6 8.5 14 0 28-8.500-14-6.500-22 0-28z" fill="#4CBF5B"/><path d="M7 18c10 1 15.500 7 17 16-10 0-16-6-17-16z" fill="#2E9E3F"/><path d="M41 18c-10 1-15.500 7-17 16 10 0 16-6 17-16z" fill="#2E9E3F"/><path d="M5 37c8.500 0 14 3 19 8 5-5 10.500-8 19-8" fill="none" stroke="#2E7D16" stroke-width="3" stroke-linecap="round"/></svg></span><strong>Wellness &amp; Prevention</strong><span>Gyms, Yoga, Check-ups &amp; Programs</span></a>
    <a class="tile" href="{% url 'providers:search' %}?category=health-tourism"><span class="ti"><svg viewBox="0 0 48 48" width="46" height="46" aria-hidden="true"><path d="M44 5L4 21l14 5.500L23.500 41l6.500-9.500 9 6.500z" fill="#2F7BD8"/><path d="M18 26.500L44 5 24 29z" fill="#1B4F9C" opacity=".5"/><circle cx="38" cy="36" r="8.500" fill="#3DBE6B"/><path d="M38 31.500v9M33.500 36h9" stroke="#fff" stroke-width="2.800" stroke-linecap="round"/></svg></span><strong>Health Tourism</strong><span>Medical Travel, Treatment Packages</span></a>
  </div>
  {% if categories %}<div class="more-cats"><span class="tiny muted">All services:</span>{% for c in categories %}<a href="{{ c.get_absolute_url }}">{{ c.name }}</a>{% endfor %}</div>{% endif %}
</section>

<section class="container trio">
  <div class="panel panel-steps">
    <h2>Book in 4 Simple Steps</h2>
    <ol class="steps4">
      <li><span class="sn">1</span><span class="si">{% icon "search" 26 "#1B6FC2" %}</span><div><strong>Find a Service</strong><span>Doctor, Hospital, Test or Care</span></div></li>
      <li><span class="sn">2</span><span class="si">{% icon "calendar" 26 "#1B6FC2" %}</span><div><strong>Choose &amp; Book</strong><span>Select provider, check availability</span></div></li>
      <li><span class="sn">3</span><span class="si">{% icon "card" 26 "#1B6FC2" %}</span><div><strong>Pay Online</strong><span>Secure &amp; multiple payment options</span></div></li>
      <li><span class="sn">4</span><span class="si">{% icon "checkcircle" 26 "#2E7D16" %}</span><div><strong>Get Care</strong><span>Consult, visit or receive service</span></div></li>
    </ol>
  </div>
  <div class="panel panel-family">
    <div class="pf-text">
      <h2>{% icon "family" 24 "#2E7D16" %} Family Health Dashboard</h2>
      <p>Manage the healthcare needs of your entire family in one place.</p>
      <a class="btn btn-outline-green btn-pill" href="{% if user.is_authenticated %}{% url 'accounts:dashboard' %}{% else %}{% url 'accounts:signup' %}{% endif %}">Create Family Profile {% icon "arrow" 15 "#2E7D16" %}</a>
    </div>
    <svg class="pf-art" viewBox="0 0 150 90" aria-hidden="true"><g><path d="M2 90V68a14 14 0 0 1 14-14h6a14 14 0 0 1 14 14v22z" fill="#E9D8B4"/><circle cx="19" cy="40" r="10" fill="#E2AE82"/><path d="M9 38c0-9 5-13 10-13s10 4 10 13c-3-5-6-6-10-6s-7 1-10 6z" fill="#EDEDED"/></g><g><path d="M34 90V62a15 15 0 0 1 15-15h6a15 15 0 0 1 15 15v28z" fill="#2F5FA8"/><circle cx="52" cy="33" r="11" fill="#E2AE82"/><path d="M41 31c0-10 5-14 11-14s11 4 11 14c-3-5-6-7-11-7s-8 2-11 7z" fill="#2B1B12"/></g><g><path d="M70 90V68a14 14 0 0 1 14-14h6a14 14 0 0 1 14 14v22z" fill="#D88AA0"/><circle cx="87" cy="42" r="10" fill="#E8B58E"/><path d="M77 40c0-9 5-13 10-13s10 4 10 13c-3-5-6-6-10-6s-7 1-10 6z" fill="#E4E4E4"/></g><g><path d="M100 90V64a14 14 0 0 1 14-14h6a14 14 0 0 1 14 14v26z" fill="#F0D98C"/><circle cx="117" cy="37" r="10.500" fill="#E8B58E"/><path d="M106 36c0-10 5-14 11-14s11 4 11 14c-2-4-5-5-11-5s-9 1-11 5z" fill="#1E1410"/></g><g><path d="M126 90V76a10 10 0 0 1 10-10h4a10 10 0 0 1 10 10v14z" fill="#9FD3E8"/><circle cx="138" cy="58" r="8" fill="#E8B58E"/><path d="M130 57c0-7 4-10 8-10s8 3 8 10c-2-3-4-4-8-4s-6 1-8 4z" fill="#1E1410"/></g></svg>
  </div>
  <div class="panel panel-nri">
    <div class="pf-text">
      <h2>{% icon "globe" 24 "#4B3FA0" %} For NRIs</h2>
      <p>Take care of your family’s healthcare needs in India, from anywhere in the world.</p>
      <a class="btn btn-outline-nri btn-pill" href="{% url 'care:plans' %}">NRI Care Support {% icon "arrow" 15 "#4B3FA0" %}</a>
    </div>
    <svg class="pf-art nri-art" viewBox="0 0 150 90" aria-hidden="true"><ellipse cx="40" cy="82" rx="46" ry="14" fill="#fff" opacity=".9"/><ellipse cx="105" cy="86" rx="52" ry="14" fill="#fff" opacity=".85"/><ellipse cx="78" cy="72" rx="34" ry="12" fill="#fff"/><g transform="rotate(-18 85 38)"><path d="M32 40c0-4 3-6 8-6h60c10 0 22 2 28 6-6 4-18 6-28 6H40c-5 0-8-2-8-6z" fill="#fff" stroke="#9AA7C7" stroke-width="1.500"/><path d="M62 38L44 14h10l28 24zM62 42L44 66h10l28-24z" fill="#E6EAF6" stroke="#9AA7C7" stroke-width="1.500"/><rect x="104" y="36" width="14" height="3" rx="1.500" fill="#4B3FA0" opacity=".6"/></g></svg>
  </div>
</section>

<section class="container fp-row">
  {% if featured %}
  <div class="fp-main">
    <div class="row between"><h2 class="h-sm">Featured Providers in Kerala</h2><a class="viewall" href="{% url 'providers:search' %}">View All Providers {% icon "arrow" 14 "#1B6FC2" %}</a></div>
    <div class="fp-grid">
      {% for p in featured %}
      <a class="fp" href="{{ p.get_absolute_url }}">
        <span class="fp-av">{% icon "hospitals" 34 "#1B6FC2" %}</span>
        <span class="fp-info"><strong>{{ p.name }}</strong><span>{{ p.city }}</span>
          {% with r=p.rating %}<span class="fp-rate">{% if r.0 %}{% icon "star" 14 "#E0A100" %} <b>{{ r.0 }}</b> ({{ r.1 }}){% else %}<span class="badge badge-verified">Verified</span>{% endif %}</span>{% endwith %}
        </span>
      </a>
      {% endfor %}
    </div>
  </div>
  {% else %}
  <div class="fp-main fp-empty">
    <h2 class="h-sm">Run a hospital, clinic, lab or care service?</h2>
    <p class="small">List your services with published prices, accept online bookings and payments, and reach families in Kerala and abroad.</p>
    <a class="btn btn-primary btn-pill" href="{% url 'core:for_providers' %}">List your service</a>
  </div>
  {% endif %}
  <div class="app-card">
    <div class="phone"><img src="{% static 'img/logo-mark.png' %}" alt=""><span>Healthy<br>Angel</span></div>
    <div class="app-text"><strong>Healthy Angel on the go!</strong><span class="small">Book, Pay, Track and Manage Healthcare Anytime, Anywhere.</span></div>
    <div class="store-badges"><span>App Store<small>Coming soon</small></span><span>Google Play<small>Coming soon</small></span></div>
  </div>
</section>

<section class="container promos">
  <a class="promo promo-elder txt-right" href="{% url 'providers:search' %}?category=elderly-care">
    <svg class="art art-left" viewBox="0 0 170 110" aria-hidden="true"><path d="M0 110c0-26 14-38 38-38s38 12 38 38z" fill="#F4EBD8"/><circle cx="38" cy="46" r="19" fill="#E2AE82"/><path d="M19 42c0-14 8-22 19-22s19 8 19 22c-4-8-10-11-19-11s-15 3-19 11z" fill="#ECECEC"/><rect x="24" y="43" width="12" height="9" rx="4" fill="none" stroke="#3A3A3A" stroke-width="1.800"/><rect x="40" y="43" width="12" height="9" rx="4" fill="none" stroke="#3A3A3A" stroke-width="1.800"/><path d="M62 110c0-24 12-36 36-36s36 12 36 36z" fill="#D88AA0"/><circle cx="98" cy="52" r="18" fill="#E8B58E"/><path d="M80 50c0-14 8-22 18-22s18 8 18 22c-4-7-9-10-18-10s-14 3-18 10z" fill="#F2F2F2"/></svg>
    <span class="pt"><strong>Elder &amp; Assisted Care</strong><span>Trusted care, comfort and dignity.</span><em>Explore Care {% icon "arrow" 14 "#0E2F6E" %}</em></span></a>
  <a class="promo promo-tour" href="{% url 'providers:search' %}?category=health-tourism">
    <svg class="art art-full" viewBox="0 0 300 150" preserveAspectRatio="xMaxYMax slice" aria-hidden="true"><circle cx="232" cy="38" r="20" fill="#FFD479" opacity=".9"/><path d="M0 112h300v38H0z" fill="#0A5C85"/><path d="M0 120c30-6 60 6 90 0s60 6 90 0 60 6 120 0v30H0z" fill="#0F7AA8" opacity=".8"/><path d="M200 108c-2-30 6-52 14-66" stroke="#6B4A2B" stroke-width="5" fill="none" stroke-linecap="round"/><path d="M214 42c-14-4-26 2-32 12 12-4 22-4 32-12zM214 42c12-8 26-8 36 0-12-2-24 0-36 0zM214 42c-6-12-2-22 6-28 0 12-2 20-6 28zM214 42c10 2 20 10 22 20-10-8-18-12-22-20z" fill="#2E8B3D"/><path d="M262 112c-1-22 4-38 10-50" stroke="#6B4A2B" stroke-width="4" fill="none" stroke-linecap="round"/><path d="M272 62c-10-3-18 2-24 8 9-3 16-3 24-8zM272 62c9-6 19-5 27 1-9-1-18-1-27-1zM272 62c-4-9-1-16 5-21-1 9-2 15-5 21z" fill="#2E8B3D"/><path d="M96 112l8 14h74l12-14z" fill="#7A4F2B"/><path d="M104 112c0-14 10-22 40-22s44 8 48 22z" fill="#D9A55E"/><path d="M112 108c8-10 18-14 32-14s26 4 32 14z" fill="#F3D9A0"/></svg>
    <span class="pt"><strong>Health Tourism in Kerala</strong><span>World-class care with a healing holiday.</span><em>Explore Packages {% icon "arrow" 14 "#0E2F6E" %}</em></span></a>
  <a class="promo promo-well txt-right" href="{% url 'providers:search' %}?category=preventive-health">
    <svg class="art art-left" viewBox="0 0 170 110" aria-hidden="true"><path d="M10 110c4-30 20-48 40-52-6 22-18 40-40 52zM160 110c-4-30-20-48-40-52 6 22 18 40 40 52z" fill="#7BC95A" opacity=".55"/><circle cx="85" cy="34" r="13" fill="#F1CBA3"/><path d="M71 30c0-9 6-14 14-14s14 5 14 14c-3-4-7-6-14-6s-11 2-14 6z" fill="#3A2417"/><path d="M62 78c2-16 10-28 23-28s21 12 23 28z" fill="#fff"/><path d="M40 98c10-12 28-16 45-16s35 4 45 16c-14 8-30 12-45 12s-31-4-45-12z" fill="#fff" opacity=".92"/></svg>
    <span class="pt"><strong>Wellness &amp; Prevention</strong><span>Stay healthy, active and disease-free.</span><em>Explore Programs {% icon "arrow" 14 "#0E2F6E" %}</em></span></a>
</section>

<section class="band-green">
  <div class="container section row" style="gap:40px;align-items:center">
    <div style="flex:1 1 360px">
      <div class="eyebrow">Care for Parents · for families abroad</div>
      <h2 style="font-size:36px;margin-top:10px">Care for your loved ones back home.</h2>
      <p>One monthly plan, a named care manager and a team on the ground in Kerala. Every visit is reported to you.</p>
      <a class="btn btn-primary" href="{% url 'care:plans' %}">Compare plans</a>
    </div>
    <div class="grid grid-3" style="flex:999 1 600px">
      {% for p in plans %}
      <div class="plan{% if p.is_popular %} popular{% endif %}">
        {% if p.is_popular %}<span class="ribbon">Most popular</span>{% endif %}
        <h3 style="margin:0">{{ p.name }}</h3>
        <div class="price" style="font-size:28px">{{ p.price_monthly|inr }}<span class="small muted" style="font-weight:600"> /month</span></div>
        <p class="small" style="margin:0">{{ p.tagline }}</p>
      </div>
      {% endfor %}
    </div>
  </div>
</section>

{% if packages %}
<section class="container section">
  <h2>Popular health check-ups</h2>
  <p class="muted">Home sample collection available with many labs.</p>
  <div class="grid grid-4">
    {% for s in packages %}
    <div class="card" style="display:flex;flex-direction:column;gap:8px">
      <h3 style="margin:0">{{ s.name }}</h3>
      <div class="small muted">{{ s.provider.name }}</div>
      <div class="small">{{ s.description|truncatechars:90 }}</div>
      <div class="row between" style="margin-top:auto;padding-top:8px"><span class="price">{{ s.price|inr }}</span><a class="btn btn-soft btn-sm" href="{% url 'bookings:book' s.pk %}">Book</a></div>
    </div>
    {% endfor %}
  </div>
</section>
{% endif %}

<section class="container" style="padding:40px 24px 24px">
  <div class="card card-lg grid grid-4" style="gap:28px">
    <div>{% icon "shield" 28 "#2E7D16" %}<h3 style="margin:10px 0 4px">Verified providers</h3><p class="small" style="margin:0">Registrations and qualifications are checked before a listing shows the Verified badge.</p></div>
    <div>{% icon "shield" 28 "#2E7D16" %}<h3 style="margin:10px 0 4px">Prices before you pay</h3><p class="small" style="margin:0">Service fee, platform fee, taxes and cancellation terms are shown up front.</p></div>
    <div>{% icon "shield" 28 "#2E7D16" %}<h3 style="margin:10px 0 4px">Sponsored is labelled</h3><p class="small" style="margin:0">Paid placements are always marked. Normal results are ranked by relevance, not payment.</p></div>
    <div>{% icon "shield" 28 "#2E7D16" %}<h3 style="margin:10px 0 4px">Your data protected</h3><p class="small" style="margin:0">Health details are shared only with the provider delivering your service, with consent.</p></div>
  </div>
</section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/core/how_it_works.html" <<'HA_EOF'
{% extends "base.html" %}
{% block title %}How it works · Healthy Angel{% endblock %}
{% block content %}
<section class="container section narrow stack">
  <h1>How Healthy Angel works</h1>
  <p class="lead">Discover → Compare → Select → Book → Pay → Confirm → Receive service → Review.</p>
  <div class="card"><h3>1. Find the right service</h3><p>Search by service, doctor, hospital or town, or browse categories. Filter by distance, availability, home visits, online consultation, languages, price and verification.</p></div>
  <div class="card"><h3>2. Book for yourself or family</h3><p>Add parents, children or other family members once. Choose who the booking is for, then pick a time. Some services confirm instantly; others are confirmed by the provider within a few hours.</p></div>
  <div class="card"><h3>3. See every rupee before you pay</h3><p>The review screen shows the service fee, the platform fee, taxes and the cancellation policy. Nothing is added after you approve the total.</p></div>
  <div class="card"><h3>4. Pay securely</h3><p>UPI, debit and credit cards (including international cards), net banking and wallets, through a regulated payment gateway. We never store card details.</p></div>
  <div class="card"><h3>5. Reminders, care and follow-up</h3><p>The patient receives the confirmation and reminders. If you booked from abroad, you get a completion update (with the patient's consent). Afterwards you can leave a verified review and rebook.</p></div>
</section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/core/policies.html" <<'HA_EOF'
{% extends "base.html" %}
{% block title %}Policies · Healthy Angel{% endblock %}
{% block content %}
<section class="container section narrow stack">
  <h1>Policies</h1>
  <p class="muted small">Template text — have these reviewed by your lawyer before launch.</p>
  <div class="card" id="refunds"><h2>Cancellation &amp; refunds</h2>
    <p>Each provider's cancellation policy is shown before you pay. By default: free cancellation more than 24 hours before the appointment; 50% of the service fee refunded 12–24 hours before; no refund less than 12 hours before. If the provider cancels or declines, or a booking cannot be fulfilled after payment, you receive a full refund. Rescheduling to another available slot is free.</p>
    <p>Refunds go back to the original payment method, usually within 5–7 working days. You can track refunds in My Healthcare.</p></div>
  <div class="card" id="privacy"><h2>Privacy</h2>
    <p>We collect only the information needed to arrange your service. Health details are shared only with the provider delivering it. Updates are shared with a family member who booked only when the patient consents. You can ask us to correct or delete your data at any time.</p></div>
  <div class="card" id="terms"><h2>Terms</h2>
    <p>Healthy Angel is a platform for discovering, booking and coordinating healthcare services. Medical care is provided by independent registered providers, who are responsible for clinical decisions. Information on this site does not replace professional medical advice.</p></div>
</section>
{% endblock %}
HA_EOF
}

write_templates_emails() {
  mkdir -p "$STAGE/templates/emails"
  cat > "$STAGE/templates/emails/alert_update.txt" <<'HA_EOF'
{% autoescape off %}Update on {{ alert.subscription.parent.name }} — {{ alert.get_status_display }}{% if alert.hospital %} ({{ alert.hospital }}){% endif %}

{{ message }}

{{ site_url }}{{ alert.subscription.get_absolute_url }}

— Healthy Angel care team
{% endautoescape %}
HA_EOF
  cat > "$STAGE/templates/emails/booking_confirmed.txt" <<'HA_EOF'
{% autoescape off %}Hello {{ booking.booked_by.first_name|default:"there" }},

Your booking is confirmed.

Booking ID: {{ booking.reference }}
Service: {{ booking.service.name }}
Provider: {{ booking.provider.name }}, {{ booking.provider.address }} {{ booking.provider.city }}
Patient: {{ booking.patient.name }}
Date & time: {% if booking.scheduled_start %}{{ booking.scheduled_start|date:"l d M Y, h:i A" }}{% else %}to be confirmed{% endif %}
Amount paid: Rs {{ booking.total_amount }}
{% if booking.service.preparation_instructions %}
Preparation (from the provider): {{ booking.service.preparation_instructions }}
{% endif %}
Manage or cancel: {{ site_url }}{{ booking.get_absolute_url }}

Cancellation policy: {{ booking.provider.cancellation_summary }}

— Healthy Angel
{% endautoescape %}
HA_EOF
  cat > "$STAGE/templates/emails/booking_requested.txt" <<'HA_EOF'
{% autoescape off %}Hello {{ booking.booked_by.first_name|default:"there" }},

We've received your payment and sent your request to {{ booking.provider.name }}.
They'll confirm shortly. If they can't, you'll receive a full refund automatically.

Booking ID: {{ booking.reference }}
Service: {{ booking.service.name }} for {{ booking.patient.name }}
Requested time: {% if booking.scheduled_start %}{{ booking.scheduled_start|date:"l d M Y, h:i A" }}{% else %}see your notes{% endif %}

Track it: {{ site_url }}{{ booking.get_absolute_url }}

— Healthy Angel
{% endautoescape %}
HA_EOF
  cat > "$STAGE/templates/emails/booking_update.txt" <<'HA_EOF'
{% autoescape off %}Hello {{ booking.booked_by.first_name|default:"there" }},

{{ headline }}.

Booking ID: {{ booking.reference }}
Service: {{ booking.service.name }} with {{ booking.provider.name }}
Patient: {{ booking.patient.name }}
Status: {{ booking.get_status_display }}
{% if booking.refund_amount %}Refund: Rs {{ booking.refund_amount }}
{% endif %}
Details: {{ site_url }}{{ booking.get_absolute_url }}

— Healthy Angel
{% endautoescape %}
HA_EOF
  cat > "$STAGE/templates/emails/care_activated.txt" <<'HA_EOF'
{% autoescape off %}Hello {{ subscription.subscriber.first_name|default:"there" }},

The {{ subscription.plan.name }} plan for {{ subscription.parent.name }} is active until {{ subscription.paid_until|date:"d M Y" }}.
A care manager will contact you and {{ subscription.parent.name }} within one working day to arrange the first visit.

Plan page: {{ site_url }}{{ subscription.get_absolute_url }}

— Healthy Angel
{% endautoescape %}
HA_EOF
  cat > "$STAGE/templates/emails/care_visit_report.txt" <<'HA_EOF'
{% autoescape off %}Visit report for {{ visit.subscription.parent.name }}

{{ visit.get_kind_display }} on {{ visit.scheduled_for|date:"l d M Y, h:i A" }} by {{ visit.staff_name }}
{% if visit.blood_pressure %}Blood pressure: {{ visit.blood_pressure }}
{% endif %}{% if visit.pulse %}Pulse: {{ visit.pulse }}
{% endif %}{% if visit.blood_sugar %}Blood sugar: {{ visit.blood_sugar }}
{% endif %}{% if visit.spo2 %}SpO2: {{ visit.spo2 }}%
{% endif %}{% if visit.weight_kg %}Weight: {{ visit.weight_kg }} kg
{% endif %}Medicines checked: {{ visit.medicines_checked|yesno:"Yes,No" }}

Notes: {{ visit.notes|default:"—" }}

All reports: {{ site_url }}{{ visit.subscription.get_absolute_url }}

— Healthy Angel care team
{% endautoescape %}
HA_EOF
  cat > "$STAGE/templates/emails/emergency_alert.txt" <<'HA_EOF'
{% autoescape off %}{% if for_family %}We've received your emergency alert for {{ alert.subscription.parent.name }} and the care team is responding.
If it is life-threatening, please also call 108 or 112.
{% else %}EMERGENCY ALERT — respond now
Parent: {{ alert.subscription.parent.name }}, {{ alert.subscription.parent.address }} {{ alert.subscription.parent.city }}
Parent phone: {{ alert.subscription.parent.phone }}
Preferred hospital: {{ alert.subscription.preferred_hospital }} (ID {{ alert.subscription.hospital_patient_id }})
Local contact: {{ alert.subscription.local_contact_name }} {{ alert.subscription.local_contact_phone }}
Family: {{ alert.subscription.subscriber.email }} {{ alert.subscription.subscriber.profile.phone }}
Deposit pre-authorised: {{ alert.subscription.emergency_deposit_authorised|yesno:"Yes,No" }}
{% endif %}
What's happening: {{ alert.description }}

{{ site_url }}/care-for-parents/{% if for_family %}plan/{{ alert.subscription.pk }}/{% else %}team/alert/{{ alert.pk }}/{% endif %}
{% endautoescape %}
HA_EOF
  cat > "$STAGE/templates/emails/enquiry_reply.txt" <<'HA_EOF'
{% autoescape off %}Hello {{ enquiry.name }},

{{ enquiry.provider.name }} replied to your enquiry:

{{ enquiry.reply }}

Your message: {{ enquiry.message }}

View the provider: {{ site_url }}{{ enquiry.provider.get_absolute_url }}

— Healthy Angel
{% endautoescape %}
HA_EOF
  cat > "$STAGE/templates/emails/provider_enquiry.txt" <<'HA_EOF'
{% autoescape off %}New enquiry on Healthy Angel for {{ enquiry.provider.name }}

From: {{ enquiry.name }} ({{ enquiry.email }}{% if enquiry.phone %}, {{ enquiry.phone }}{% endif %})

{{ enquiry.message }}

Reply from your dashboard: {{ site_url }}/provider/enquiries/
{% endautoescape %}
HA_EOF
  cat > "$STAGE/templates/emails/provider_new_booking.txt" <<'HA_EOF'
{% autoescape off %}New booking on Healthy Angel

Booking ID: {{ booking.reference }}
Service: {{ booking.service.name }}
Patient: {{ booking.patient.name }}
When: {% if booking.scheduled_start %}{{ booking.scheduled_start|date:"l d M Y, h:i A" }}{% else %}to be agreed{% endif %}
Status: {{ booking.get_status_display }}

Open your dashboard to view details{% if booking.status == "payment_successful" %} and accept or decline{% endif %}:
{{ site_url }}/provider/bookings/{{ booking.reference }}/
{% endautoescape %}
HA_EOF
}

write_templates_includes() {
  mkdir -p "$STAGE/templates/includes"
  cat > "$STAGE/templates/includes/field.html" <<'HA_EOF'
{% if f.field.widget.input_type == "checkbox" and not f.field.widget.allow_multiple_selected %}
<div class="field {{ css }}"><label class="check">{{ f }} <span>{{ f.label }}{% if f.help_text %}<span class="helptext">{{ f.help_text }}</span>{% endif %}</span></label>{{ f.errors }}</div>
{% else %}
<div class="field {{ css }}">
  <label for="{{ f.id_for_label }}">{{ f.label }}{% if not f.field.required %} <span class="muted tiny">(optional)</span>{% endif %}</label>
  {{ f }}
  {% if f.help_text %}<span class="help">{{ f.help_text|safe }}</span>{% endif %}
  {{ f.errors }}
</div>
{% endif %}
HA_EOF
}

write_templates_payments() {
  mkdir -p "$STAGE/templates/payments"
  cat > "$STAGE/templates/payments/checkout_dummy.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block title %}Payment · Healthy Angel{% endblock %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container narrow" style="padding-top:24px;padding-bottom:40px">
  {% include "bookings/_steps.html" with step=3 %}
  <div class="card card-lg raised">
    <span class="badge badge-sponsored">Test payment gateway</span>
    <h1 style="font-size:26px;margin-top:10px">Pay {{ payment.amount|inr }}</h1>
    <p class="muted">{{ title }}</p>
    <p class="small">This screen stands in for the real payment window while <code>PAYMENT_GATEWAY=dummy</code>. The result is still verified on the server with a signed token, exactly like Razorpay.</p>
    <form method="post" action="{% url 'payments:dummy_complete' payment.gateway_order_id %}" class="stack">{% csrf_token %}
      <div class="field"><label for="method">Payment method</label><select id="method" name="method"><option value="upi">UPI</option><option value="card">Card</option><option value="netbanking">Net banking</option></select></div>
      <div class="row"><button class="btn btn-primary" name="outcome" value="success" type="submit">Simulate successful payment</button><button class="btn btn-outline" name="outcome" value="fail" type="submit">Simulate failure</button></div>
    </form>
  </div>
</section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/payments/checkout_razorpay.html" <<'HA_EOF'
{% extends "base.html" %}{% load static ha %}
{% block title %}Payment · Healthy Angel{% endblock %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container narrow" style="padding-top:24px;padding-bottom:40px">
  {% include "bookings/_steps.html" with step=3 %}
  <div class="card card-lg raised">
    <h1 style="font-size:26px">Pay {{ payment.amount|inr }}</h1>
    <p class="muted">{{ title }}</p>
    <button id="pay-btn" class="btn btn-primary btn-block" type="button" style="padding:16px">Open secure payment</button>
    <p class="tiny muted" style="text-align:center;margin-top:10px">Payments are processed by Razorpay. Healthy Angel never sees or stores your card details.</p>
    <form id="verify-form" method="post" action="{% url 'payments:verify' %}">{% csrf_token %}
      <input type="hidden" name="razorpay_order_id" id="rp_order"><input type="hidden" name="razorpay_payment_id" id="rp_payment"><input type="hidden" name="razorpay_signature" id="rp_signature">
    </form>
    <form id="fail-form" method="post" action="{% url 'payments:failed' %}">{% csrf_token %}<input type="hidden" name="order_id" value="{{ payment.gateway_order_id }}"><input type="hidden" name="reason" id="rp_reason"></form>
  </div>
</section>
{% endblock %}
{% block scripts %}
{{ rzp_config|json_script:"rzp-config" }}
<script src="https://checkout.razorpay.com/v1/checkout.js"></script>
<script src="{% static 'js/checkout.js' %}"></script>
{% endblock %}
HA_EOF
}

write_templates_providers() {
  mkdir -p "$STAGE/templates/providers" "$STAGE/templates/providers/dash"
  cat > "$STAGE/templates/providers/_result.html" <<'HA_EOF'
{% load ha %}<article class="card result{% if is_sponsored %} sponsored{% endif %}">
  <div class="avatar">{{ p.initials }}</div>
  <div class="info">
    <div class="row" style="gap:8px">
      {% if is_sponsored %}<span class="badge badge-sponsored">Sponsored</span>{% endif %}
      <h2 style="margin:0;font-size:20px"><a href="{{ p.get_absolute_url }}" style="color:var(--navy)">{{ p.name }}</a></h2>
      {% if p.is_verified %}<span class="badge badge-verified">{% icon "check" 13 "#2E7D16" %} Verified</span>{% endif %}
    </div>
    <div class="small muted" style="margin:4px 0 8px">{{ p.category.name }} · {{ p.address|default:p.city }}{% if p.address %}, {{ p.city }}{% endif %}</div>
    {% if p.specialities %}<div style="margin-bottom:10px">{{ p.specialities }}</div>{% endif %}
    <div class="row" style="gap:8px">
      {% with nxt=p.next_available_slots.0 %}{% if nxt %}<span class="chip">Next: {{ nxt.start|date:"D d M, h:i A" }}</span>{% endif %}{% endwith %}
      {% if p.home_visit %}<span class="chip chip-green">Home visit available</span>{% endif %}
      {% if p.online_consult %}<span class="chip">Online consult</span>{% endif %}
      <span class="chip" style="background:#F0F3F7;color:var(--text)">{{ p.languages }}</span>
    </div>
  </div>
  <div class="act">
    {% with r=p.rating %}{% if r.0 %}<div class="small muted">★ {{ r.0 }} · {{ r.1 }} verified review{{ r.1|pluralize }}</div>{% endif %}{% endwith %}
    {% if p.min_price is not None %}<div><span class="tiny muted">from</span> <span class="price">{{ p.min_price|inr }}</span></div>{% endif %}
    <a class="btn btn-primary" href="{{ p.get_absolute_url }}#services">Book now</a>
    <a class="btn btn-outline" href="{{ p.get_absolute_url }}">View provider</a>
  </div>
</article>
HA_EOF
  cat > "$STAGE/templates/providers/dash/_base.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block title %}Provider dashboard · Healthy Angel{% endblock %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container" style="padding-top:24px;padding-bottom:40px">
  <div class="row between" style="margin-bottom:14px">
    <div><div class="tiny muted">Provider dashboard</div><h1 style="margin:0;font-size:28px">{{ provider.name }}</h1>
      <div class="row small" style="gap:8px;margin-top:4px">{% if provider.is_verified %}<span class="badge badge-verified">Verified</span>{% else %}<span class="badge badge-sponsored">Verification pending</span>{% endif %}<a href="{{ provider.get_absolute_url }}">View public page</a></div></div>
    <a class="btn btn-outline" href="{% url 'providers:dash_setup' %}">Edit profile</a>
  </div>
  <nav class="dash-tabs">
    <a href="{% url 'providers:dash' %}" class="{% if active == 'home' %}active{% endif %}">Overview</a>
    <a href="{% url 'providers:dash_bookings' %}" class="{% if active == 'bookings' %}active{% endif %}">Bookings</a>
    <a href="{% url 'providers:dash_slots' %}" class="{% if active == 'slots' %}active{% endif %}">Calendar</a>
    <a href="{% url 'providers:dash_services' %}" class="{% if active == 'services' %}active{% endif %}">Services &amp; prices</a>
    <a href="{% url 'providers:dash_payments' %}" class="{% if active == 'payments' %}active{% endif %}">Payments</a>
    <a href="{% url 'providers:dash_reviews' %}" class="{% if active == 'reviews' %}active{% endif %}">Reviews</a>
    <a href="{% url 'providers:dash_enquiries' %}" class="{% if active == 'enquiries' %}active{% endif %}">Enquiries</a>
  </nav>
  {% block dash %}{% endblock %}
</section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/providers/dash/_booking_row.html" <<'HA_EOF'
{% load ha %}<div class="list-item">
  <div style="flex:1 1 280px"><strong style="color:var(--navy)">{% if b.scheduled_start %}{{ b.scheduled_start|date:"D d M, h:i A" }}{% else %}Time to agree{% endif %}</strong> · {{ b.service.name }}
    <div class="small muted">{{ b.patient.name }}{% if b.service.mode == "home" %} · Home visit{% endif %} · {{ b.reference }}</div></div>
  <span class="{{ b.status|status_class }}">{{ b.get_status_display }}</span>
  <a class="btn btn-outline btn-sm" href="{% url 'providers:dash_booking' b.reference %}">Open</a>
</div>
HA_EOF
  cat > "$STAGE/templates/providers/dash/booking.html" <<'HA_EOF'
{% extends "providers/dash/_base.html" %}{% load ha %}
{% block dash %}
<div class="layout">
  <div class="main card card-lg">
    <div class="row between"><h2 style="margin:0">{{ booking.reference }}</h2><span class="{{ booking.status|status_class }}">{{ booking.get_status_display }}</span></div>
    <table class="summary" style="margin-top:12px">
      <tr><th>Service</th><td>{{ booking.service.name }} ({{ booking.service.get_mode_display }})</td></tr>
      <tr><th>When</th><td>{% if booking.scheduled_start %}{{ booking.scheduled_start|date:"l d M Y, h:i A" }}{% else %}To be agreed — see notes{% endif %}</td></tr>
      <tr><th>Patient</th><td>{{ booking.patient.name }}{% if booking.patient.date_of_birth %} · born {{ booking.patient.date_of_birth|date:"Y" }}{% endif %} · {{ booking.patient.get_gender_display }}</td></tr>
      <tr><th>Patient phone</th><td>{{ booking.patient.phone|default:"—" }}</td></tr>
      <tr><th>Booked by</th><td>{{ booking.booked_by.get_full_name|default:booking.booked_by.email }}{% if booking.booked_by.profile.country %} ({{ booking.booked_by.profile.country }}){% endif %} · {{ booking.booked_by.profile.phone }}</td></tr>
      {% if booking.home_address %}<tr><th>Address</th><td>{{ booking.home_address }}</td></tr>{% endif %}
      {% if booking.notes %}<tr><th>Notes</th><td>{{ booking.notes }}</td></tr>{% endif %}
      {% if booking.patient.medical_notes %}<tr><th>Medical notes</th><td>{{ booking.patient.medical_notes }}</td></tr>{% endif %}
      {% if booking.patient.emergency_contact_phone %}<tr><th>Emergency contact</th><td>{{ booking.patient.emergency_contact_name }} · {{ booking.patient.emergency_contact_phone }}</td></tr>{% endif %}
      <tr><th>Service fee</th><td>{{ booking.service_fee|inr }}</td></tr>
      <tr><th>Platform commission</th><td>-{{ booking.commission_amount|inr }}</td></tr>
      <tr class="total"><td>You receive</td><td>{{ booking.provider_payable|inr }}</td></tr>
    </table>
    <div class="row" style="margin-top:18px">
      {% if booking.status == "payment_successful" %}<form method="post" action="{% url 'providers:dash_booking_action' booking.reference 'accept' %}">{% csrf_token %}<button class="btn btn-primary">Accept booking</button></form>{% endif %}
      {% if booking.status == "confirmed" %}<form method="post" action="{% url 'providers:dash_booking_action' booking.reference 'start' %}">{% csrf_token %}<button class="btn btn-soft">Mark in progress</button></form>{% endif %}
      {% if booking.status == "confirmed" or booking.status == "in_progress" %}<form method="post" action="{% url 'providers:dash_booking_action' booking.reference 'complete' %}">{% csrf_token %}<button class="btn btn-primary">Mark completed</button></form>{% endif %}
      {% if booking.status == "confirmed" %}<form method="post" action="{% url 'providers:dash_booking_action' booking.reference 'no_show' %}">{% csrf_token %}<button class="btn btn-outline">Mark no-show</button></form>{% endif %}
    </div>
    {% if booking.status == "payment_successful" or booking.status == "confirmed" %}
    <form method="post" action="{% url 'providers:dash_booking_action' booking.reference 'decline' %}" class="card" style="margin-top:18px;background:var(--bg)">{% csrf_token %}
      <label for="id_reason">Can't take this booking? The customer gets a full refund.</label><input id="id_reason" name="reason" type="text" placeholder="Reason (shared with the customer)">
      <button class="btn btn-danger" style="margin-top:10px">Decline &amp; refund</button></form>
    {% endif %}
  </div>
  <aside class="side card"><h3>History</h3><ul class="timeline">{% for e in booking.events.all %}<li><strong style="color:var(--navy)">{{ e.get_status_display }}</strong>{% if e.note %} — {{ e.note }}{% endif %}<div class="tiny muted">{{ e.created_at|date:"d M, h:i A" }}</div></li>{% endfor %}</ul></aside>
</div>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/providers/dash/bookings.html" <<'HA_EOF'
{% extends "providers/dash/_base.html" %}
{% block dash %}
<form method="get" class="row" style="margin-bottom:14px"><label class="small" style="margin:0">Status <select name="status" data-autosubmit style="width:auto;margin-left:6px"><option value="">All</option>{% for v, l in statuses %}<option value="{{ v }}" {% if v == status %}selected{% endif %}>{{ l }}</option>{% endfor %}</select></label></form>
<div class="card">{% for b in page %}{% include "providers/dash/_booking_row.html" %}{% empty %}<p class="empty">No bookings.</p>{% endfor %}</div>
{% if page.has_other_pages %}<div class="row" style="justify-content:center;margin-top:12px">{% if page.has_previous %}<a class="btn btn-outline btn-sm" href="?status={{ status }}&page={{ page.previous_page_number }}">Previous</a>{% endif %}{% if page.has_next %}<a class="btn btn-outline btn-sm" href="?status={{ status }}&page={{ page.next_page_number }}">Next</a>{% endif %}</div>{% endif %}
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/providers/dash/enquiries.html" <<'HA_EOF'
{% extends "providers/dash/_base.html" %}
{% block dash %}
<div class="card">{% for e in enquiries %}<div class="list-item" style="display:block"><div class="row between"><strong style="color:var(--navy)">{{ e.name }}</strong><span class="tiny muted">{{ e.created_at|date:"d M, h:i A" }} · {{ e.get_status_display }}</span></div><div class="small muted">{{ e.email }}{% if e.phone %} · {{ e.phone }}{% endif %}</div><p style="margin:6px 0">{{ e.message }}</p>
  {% if e.reply %}<p class="small" style="background:var(--sky);padding:8px 10px;border-radius:8px">You replied: {{ e.reply }}</p>{% else %}
  <form method="post" class="row">{% csrf_token %}<input type="hidden" name="enquiry_id" value="{{ e.pk }}"><textarea name="reply" rows="2" style="flex:1 1 300px" placeholder="Reply by email"></textarea><button class="btn btn-primary btn-sm">Send reply</button></form>{% endif %}</div>
{% empty %}<p class="empty">No enquiries yet.</p>{% endfor %}</div>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/providers/dash/home.html" <<'HA_EOF'
{% extends "providers/dash/_base.html" %}{% load ha %}
{% block dash %}
<div class="grid grid-4" style="margin-bottom:20px">
  <div class="stat"><div class="small muted">Today's bookings</div><div class="num">{{ summary.today }}</div></div>
  <div class="stat"><div class="small muted">Pending requests</div><div class="num">{{ summary.pending }}</div></div>
  <div class="stat"><div class="small muted">Booking value</div><div class="num">{{ summary.value|default:0|inr }}</div></div>
  <div class="stat"><div class="small muted">Completed services</div><div class="num">{{ summary.completed }}</div></div>
</div>
<div class="grid grid-2">
  <div class="card"><h2 style="font-size:20px">Requests to confirm</h2>{% for b in pending %}{% include "providers/dash/_booking_row.html" %}{% empty %}<p class="empty">No requests waiting.</p>{% endfor %}</div>
  <div class="card"><h2 style="font-size:20px">Today</h2>{% for b in today %}{% include "providers/dash/_booking_row.html" %}{% empty %}<p class="empty">Nothing scheduled today.</p>{% endfor %}</div>
  <div class="card"><h2 style="font-size:20px">Upcoming</h2>{% for b in upcoming %}{% include "providers/dash/_booking_row.html" %}{% empty %}<p class="empty">No upcoming bookings.</p>{% endfor %}</div>
  <div class="card"><h2 style="font-size:20px">New enquiries</h2>{% for e in enquiries %}<div class="list-item"><div><strong style="color:var(--navy)">{{ e.name }}</strong><div class="small">{{ e.message|truncatechars:90 }}</div></div><a class="btn btn-outline btn-sm" href="{% url 'providers:dash_enquiries' %}">Reply</a></div>{% empty %}<p class="empty">No new enquiries.</p>{% endfor %}</div>
</div>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/providers/dash/payments.html" <<'HA_EOF'
{% extends "providers/dash/_base.html" %}{% load ha %}
{% block dash %}
<div class="grid grid-3" style="margin-bottom:16px"><div class="stat"><div class="small muted">Awaiting settlement</div><div class="num">{{ summary.payable|default:0|inr }}</div></div><div class="stat"><div class="small muted">Completed services</div><div class="num">{{ summary.completed }}</div></div></div>
<div class="card table-wrap"><table><thead><tr><th>Booking</th><th>Completed</th><th>Service fee</th><th>Commission</th><th>Payable</th><th>Settlement</th></tr></thead><tbody>
{% for b in rows %}<tr><td><a href="{% url 'providers:dash_booking' b.reference %}">{{ b.reference }}</a></td><td>{{ b.completed_at|date:"d M Y"|default:"—" }}</td><td>{{ b.service_fee|inr }}</td><td>{{ b.commission_amount|inr }}</td><td><strong>{{ b.provider_payable|inr }}</strong></td><td><span class="status {% if b.settlement_status == 'settled' %}status-paid{% else %}status-pending{% endif %}">{{ b.get_settlement_status_display }}</span></td></tr>
{% empty %}<tr><td colspan="6" class="empty">Completed bookings and settlements appear here.</td></tr>{% endfor %}</tbody></table></div>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/providers/dash/reviews.html" <<'HA_EOF'
{% extends "providers/dash/_base.html" %}{% load ha %}
{% block dash %}
<div class="card">{% for r in reviews %}<div class="list-item" style="display:block"><div class="row between"><strong style="color:var(--navy)">★ {{ r.rating }} · {{ r.reviewer_label }}</strong><span class="tiny muted">{{ r.created_at|date:"d M Y" }}</span></div><p style="margin:6px 0">{{ r.comment|default:"(no comment)" }}</p>
  {% if r.provider_response %}<p class="small" style="background:var(--sky);padding:8px 10px;border-radius:8px">Your response: {{ r.provider_response }}</p>{% else %}
  <form method="post" class="row">{% csrf_token %}<input type="hidden" name="review_id" value="{{ r.pk }}"><textarea name="response" rows="2" style="flex:1 1 300px" placeholder="Respond publicly (be polite, no medical details)"></textarea><button class="btn btn-outline btn-sm">Publish response</button></form>{% endif %}</div>
{% empty %}<p class="empty">Reviews from completed bookings appear here.</p>{% endfor %}</div>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/providers/dash/services.html" <<'HA_EOF'
{% extends "providers/dash/_base.html" %}{% load ha %}
{% block dash %}
<div class="layout">
  <div class="main card">
    <h2 style="font-size:20px">Your services</h2>
    {% for s in services %}<div class="list-item"><div><strong style="color:var(--navy)">{{ s.name }}</strong>{% if not s.is_active %} <span class="badge badge-grey">Hidden</span>{% endif %}<div class="small muted">{{ s.duration_minutes }} min · {{ s.get_mode_display }} · {{ s.get_booking_mode_display }}</div></div><span class="price" style="font-size:18px">{{ s.price|inr }}</span><a class="btn btn-outline btn-sm" href="{% url 'providers:dash_service_edit' s.pk %}">Edit</a></div>
    {% empty %}<p class="empty">Add your first service so families can book you.</p>{% endfor %}
  </div>
  <div class="side card">
    <h2 style="font-size:20px">{% if editing %}Edit service{% else %}Add a service{% endif %}</h2>
    <form method="post">{% csrf_token %}{% field form.name %}{% field form.description %}<div class="form-grid">{% field form.price %}{% field form.duration_minutes %}</div>{% field form.mode %}{% field form.booking_mode %}{% field form.preparation_instructions %}{% field form.is_package %}{% field form.is_active %}{% field form.order %}
      <button class="btn btn-primary" type="submit">Save service</button>{% if editing %} <a class="btn btn-outline" href="{% url 'providers:dash_services' %}">New</a>{% endif %}</form>
  </div>
</div>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/providers/dash/setup.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block title %}Provider profile · Healthy Angel{% endblock %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container section"><div class="card card-lg" style="max-width:900px;margin:0 auto">
  <h1 style="font-size:28px">{% if provider %}Edit provider profile{% else %}Set up your provider profile{% endif %}</h1>
  <p class="muted">This is what families see. Our team checks your registration number before the Verified badge appears.</p>
  <form method="post">{% csrf_token %}
    <div class="form-grid">{% field form.name %}{% field form.category %}</div>
    {% field form.specialities %}{% field form.about %}
    <div class="form-grid">{% field form.address %}{% field form.city %}{% field form.district %}{% field form.pincode %}{% field form.phone %}{% field form.email %}{% field form.website %}{% field form.opening_hours %}{% field form.languages %}{% field form.registration_number %}</div>
    {% field form.facilities %}
    <div class="form-grid">{% field form.home_visit %}{% field form.online_consult %}{% field form.wheelchair_access %}</div>
    <h3 style="margin-top:12px">Cancellation policy</h3>
    <div class="form-grid">{% field form.free_cancellation_hours %}{% field form.partial_refund_hours %}{% field form.partial_refund_percent %}</div>
    <button class="btn btn-primary" type="submit">Save profile</button>
  </form>
</div></section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/providers/dash/slots.html" <<'HA_EOF'
{% extends "providers/dash/_base.html" %}{% load ha %}
{% block dash %}
<div class="layout">
  <div class="main card">
    <h2 style="font-size:20px">Upcoming time slots</h2>
    <p class="small muted">Block a slot to make it unavailable. Booked slots can't be blocked.</p>
    <div class="table-wrap"><table><thead><tr><th>Date</th><th>Time</th><th>Service</th><th>Status</th><th></th></tr></thead><tbody>
    {% for s in slots %}<tr><td>{{ s.start|date:"D d M" }}</td><td>{{ s.start|date:"h:i A" }}–{{ s.end|date:"h:i A" }}</td><td class="small">{{ s.service.name|default:"Any service" }}</td>
      <td>{% if s.is_booked %}<span class="status status-confirmed">Booked</span>{% elif s.is_blocked %}<span class="status status-cancelled">Blocked</span>{% else %}<span class="status">Open</span>{% endif %}</td>
      <td>{% if not s.is_booked %}<form method="post" action="{% url 'providers:dash_slot_toggle' s.pk %}">{% csrf_token %}<button class="linkish small">{% if s.is_blocked %}Unblock{% else %}Block{% endif %}</button></form>{% endif %}</td></tr>
    {% empty %}<tr><td colspan="5" class="empty">No upcoming slots. Add some with the form.</td></tr>{% endfor %}</tbody></table></div>
  </div>
  <div class="side card">
    <h2 style="font-size:20px">Add availability</h2>
    <form method="post">{% csrf_token %}{{ form.non_field_errors }}{% field form.service %}<div class="form-grid">{% field form.start_date %}{% field form.end_date %}{% field form.day_start %}{% field form.day_end %}</div>{% field form.slot_minutes %}{% field form.weekdays %}<button class="btn btn-primary" type="submit">Create slots</button></form>
  </div>
</div>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/providers/detail.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block title %}{{ provider.name }} · {{ provider.category.name }} in {{ provider.city }} · Healthy Angel{% endblock %}
{% block description %}{{ provider.about|truncatechars:150 }}{% endblock %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container" style="padding-top:18px;padding-bottom:40px">
  <div class="small muted" style="margin-bottom:12px"><a href="{% url 'core:home' %}">Home</a> › <a href="{% url 'providers:search' %}?category={{ provider.category.slug }}">{{ provider.category.name }}</a> › {{ provider.name }}</div>

  <div class="card" style="padding:0;overflow:hidden;border-radius:22px">
    <div class="profile-cover"></div>
    <div class="profile-head">
      <div class="avatar">{{ provider.initials }}</div>
      <div style="flex:1 1 340px;min-width:0">
        <div class="row" style="gap:10px">
          <h1 style="margin:0;font-size:30px">{{ provider.name }}</h1>
          {% if provider.is_verified %}<span class="badge badge-verified">{% icon "check" 13 "#2E7D16" %} Verified listing</span>{% else %}<span class="badge badge-grey">Not yet verified</span>{% endif %}
          {% if provider.is_sponsored %}<span class="badge badge-sponsored">Sponsored</span>{% endif %}
        </div>
        <div style="margin-top:6px">{{ provider.category.name }} · {{ provider.city }}{% if rating %} · ★ {{ rating }} ({{ review_count }} verified review{{ review_count|pluralize }}){% endif %}</div>
        {% if provider.registration_number %}<div class="tiny muted" style="margin-top:4px">Registration: {{ provider.registration_number }}{% if provider.verified_at %} · Verified by Healthy Angel on {{ provider.verified_at|date:"d M Y" }}{% endif %}</div>{% endif %}
      </div>
      <div class="row" style="gap:10px">
        {% if services %}<a class="btn btn-primary" href="#services">Book now</a>{% endif %}
        {% if provider.home_visit %}<a class="btn btn-soft-green" href="#services">Request a home visit</a>{% endif %}
        <a class="btn btn-outline" href="#enquire">Enquire</a>
        {% if user.is_authenticated %}<form method="post" action="{% url 'accounts:toggle_saved' provider.slug %}">{% csrf_token %}<button class="btn btn-outline" type="submit">{% if is_saved %}Saved ✓{% else %}Save{% endif %}</button></form>{% endif %}
      </div>
    </div>
    <nav class="tabs" aria-label="Sections"><a class="active" href="#services">Services &amp; prices</a>{% if team %}<a href="#team">Team</a>{% endif %}<a href="#facilities">Facilities</a><a href="#reviews">Reviews</a><a href="#enquire">Contact</a></nav>
  </div>

  <div class="layout" style="margin-top:24px">
    <div class="main stack" style="margin-top:0">
      {% if provider.about %}<div class="card"><h2 style="font-size:21px">About</h2><p style="margin:0;white-space:pre-line">{{ provider.about }}</p></div>{% endif %}

      <div class="card" id="services">
        <h2 style="font-size:21px;margin-bottom:4px">Services &amp; prices</h2>
        <p class="small muted" style="margin:0 0 8px">Published prices. The platform fee and taxes are shown before you pay.</p>
        {% for s in services %}
        <div class="svc-row">
          <div class="grow">
            <strong style="color:var(--navy);font-size:16px">{{ s.name }}</strong>
            {% if s.is_package %}<span class="badge badge-blue">Package</span>{% endif %}
            <div class="small muted">{{ s.duration_minutes }} min · {{ s.get_mode_display }} · {{ s.get_booking_mode_display }}</div>
            {% if s.description %}<div class="small" style="margin-top:4px">{{ s.description }}</div>{% endif %}
          </div>
          <div class="price" style="font-size:18px;min-width:90px;text-align:right">{% if s.booking_mode == "enquiry" and not s.price %}<span class="small muted">On enquiry</span>{% else %}{{ s.price|inr }}{% endif %}</div>
          {% if s.booking_mode == "enquiry" %}<a class="btn btn-outline-green btn-sm" href="#enquire">Enquire</a>
          {% else %}<a class="btn btn-outline-green btn-sm" href="{% url 'bookings:book' s.pk %}">Book</a>{% endif %}
        </div>
        {% empty %}<p class="empty">This provider hasn't published bookable services yet. Send an enquiry below.</p>{% endfor %}
      </div>

      {% if team %}<div class="card" id="team"><h2 style="font-size:21px">Team</h2><div class="grid grid-2">
        {% for t in team %}<div class="row" style="background:var(--bg);border-radius:14px;padding:14px;flex-wrap:nowrap"><div class="avatar" style="width:52px;height:52px;border-radius:50%;font-size:18px">{{ t.name|slice:":1" }}</div><div><strong style="color:var(--navy)">{{ t.name }}</strong><div class="tiny muted">{{ t.qualification }}{% if t.speciality %} · {{ t.speciality }}{% endif %}{% if t.years_experience %} · {{ t.years_experience }} yrs{% endif %}{% if t.languages %} · {{ t.languages }}{% endif %}</div></div></div>{% endfor %}
      </div></div>{% endif %}

      <div class="card" id="facilities"><h2 style="font-size:21px">Facilities &amp; accessibility</h2><div class="row" style="gap:8px">
        {% for f in provider.facility_list %}<span class="chip">{{ f }}</span>{% endfor %}
        {% if provider.wheelchair_access %}<span class="chip chip-green">Wheelchair access</span>{% endif %}
        <span class="chip" style="background:#F0F3F7;color:var(--text)">Languages: {{ provider.languages }}</span>
      </div></div>

      <div class="card" id="reviews"><h2 style="font-size:21px;margin-bottom:4px">Verified reviews</h2><p class="small muted">Only people who completed a booking can review.</p>
        {% for r in reviews %}<div class="list-item" style="display:block"><div class="row between"><strong style="color:var(--navy)">{{ r.reviewer_label }}</strong><span class="tiny muted">★ {{ r.rating }} · {{ r.created_at|date:"M Y" }}</span></div>{% if r.comment %}<p style="margin:6px 0 0">{{ r.comment }}</p>{% endif %}{% if r.provider_response %}<p class="small" style="margin:8px 0 0;background:var(--sky);padding:8px 10px;border-radius:8px"><strong>Provider's response:</strong> {{ r.provider_response }}</p>{% endif %}</div>
        {% empty %}<p class="empty" style="padding:12px">No reviews yet.</p>{% endfor %}
      </div>
    </div>

    <aside class="side stack" style="margin-top:0">
      {% if slots %}
      <div class="card raised">
        <h3 style="margin-bottom:4px">Next available</h3>
        {% with first=services.0 %}{% if first %}<p class="small muted">{{ first.name }} · {{ first.duration_minutes }} min · {{ first.price|inr }}</p>{% endif %}{% endwith %}
        <div class="slot-grid">{% for s in slots %}<a class="slot-link" href="{% url 'bookings:book' services.0.pk %}">{{ s.start|date:"D H:i" }}</a>{% endfor %}</div>
        {% if services %}<a class="btn btn-primary btn-block" style="margin-top:14px" href="{% url 'bookings:book' services.0.pk %}">Book now</a>{% endif %}
      </div>
      {% endif %}
      <div class="card small" style="background:var(--bg)"><strong style="color:var(--navy)">Cancellation policy:</strong> {{ provider.cancellation_summary }}</div>
      <div class="card" id="enquire">
        <h3>Location &amp; contact</h3>
        <p class="small" style="margin-bottom:6px">{{ provider.address }}{% if provider.address %}, {% endif %}{{ provider.city }}{% if provider.district %}, {{ provider.district }}{% endif %} {{ provider.pincode }}</p>
        {% if provider.opening_hours %}<p class="small muted">{{ provider.opening_hours }}</p>{% endif %}
        <div class="row" style="gap:8px;margin-bottom:16px">
          {% if provider.phone %}<a class="btn btn-outline btn-sm" href="tel:{{ provider.phone }}">Call provider</a>{% endif %}
          <a class="btn btn-outline btn-sm" target="_blank" rel="noopener" href="https://www.google.com/maps/search/?api=1&query={{ provider.name|urlencode }}%20{{ provider.city|urlencode }}">Get directions</a>
          {% if provider.website %}<a class="btn btn-outline btn-sm" target="_blank" rel="noopener" href="{{ provider.website }}">Website</a>{% endif %}
        </div>
        <h3 style="font-size:17px">Send an enquiry</h3>
        <form method="post">{% csrf_token %}{% field form.name %}{% field form.email %}{% field form.phone %}{% field form.message %}<button class="btn btn-navy btn-block" type="submit">Send enquiry</button></form>
      </div>
    </aside>
  </div>
</section>
{% endblock %}
HA_EOF
  cat > "$STAGE/templates/providers/search.html" <<'HA_EOF'
{% extends "base.html" %}{% load ha %}
{% block title %}{% if current_category %}{{ current_category.name }}{% else %}Find care{% endif %}{% if city %} in {{ city }}{% endif %} · Healthy Angel{% endblock %}
{% block body_class %}app{% endblock %}
{% block content %}
<section class="container" style="padding-top:20px;padding-bottom:40px">
  <form method="get" id="search-form">
    <div class="searchbar" style="box-shadow:none;margin-bottom:18px">
      <label>Service, doctor or provider<input name="q" value="{{ q }}" placeholder="e.g. physiotherapy, dentist, thyroid test"></label>
      <label>Town or district<input name="city" value="{{ city }}" placeholder="Thiruvalla"></label>
      <button class="btn btn-primary" type="submit">Search</button>
    </div>
    <div class="small muted"><a href="{% url 'core:home' %}">Home</a> › {% if current_category %}{{ current_category.name }}{% else %}All services{% endif %}{% if city %} › {{ city }}{% endif %}</div>
    <div class="row between" style="margin:8px 0 18px">
      <div><h1 style="margin:0;font-size:28px">{% if current_category %}{{ current_category.name }}{% elif q %}Results for “{{ q }}”{% else %}All healthcare services{% endif %}{% if city %} near {{ city }}{% endif %}</h1>
        <div class="small muted">{{ total }} provider{{ total|pluralize }} · sponsored results are labelled</div></div>
      <label class="row small" style="gap:8px;margin:0">Sort by
        <select name="sort" data-autosubmit style="width:auto">
          <option value="relevance" {% if sort == "relevance" %}selected{% endif %}>Relevance</option>
          <option value="price" {% if sort == "price" %}selected{% endif %}>Price: low to high</option>
        </select></label>
    </div>

    <div class="layout">
      <aside class="filters side" style="max-width:300px">
        <div class="row between" style="margin-bottom:14px"><strong style="color:var(--navy);font-size:16px">Filters</strong><a href="{% url 'providers:search' %}" style="font-weight:700">Clear all</a></div>
        <fieldset><legend>Category</legend>
          <select name="category" data-autosubmit><option value="">All categories</option>{% for c in categories %}<option value="{{ c.slug }}" {% if c.slug == category %}selected{% endif %}>{{ c.name }}</option>{% endfor %}</select>
        </fieldset>
        <fieldset><legend>Trust &amp; availability</legend>
          <label class="check"><input type="checkbox" name="verified" value="1" {% if filters.verified %}checked{% endif %}> Verified only</label>
          <label class="check"><input type="checkbox" name="available" value="1" {% if filters.available %}checked{% endif %}> Available in the next 2 days</label>
        </fieldset>
        <fieldset><legend>Service type</legend>
          <label class="check"><input type="checkbox" name="home" value="1" {% if filters.home %}checked{% endif %}> Home visit</label>
          <label class="check"><input type="checkbox" name="online" value="1" {% if filters.online %}checked{% endif %}> Online consultation</label>
        </fieldset>
        <fieldset><legend>Language</legend>
          <select name="lang"><option value="">Any language</option>{% for l in languages %}<option {% if l == lang %}selected{% endif %}>{{ l }}</option>{% endfor %}</select>
        </fieldset>
        <fieldset><legend>Accessibility</legend><label class="check"><input type="checkbox" name="wheelchair" value="1" {% if filters.wheelchair %}checked{% endif %}> Wheelchair access</label></fieldset>
        <fieldset><legend>Starting price up to (₹)</legend><input type="number" name="max_price" min="0" step="100" value="{{ max_price }}" placeholder="Any"></fieldset>
        <button class="btn btn-navy btn-block" type="submit">Apply filters</button>
      </aside>

      <div class="main stack" style="margin-top:0">
        {% for p in sponsored %}{% include "providers/_result.html" with p=p is_sponsored=True %}{% endfor %}
        {% for p in page %}{% include "providers/_result.html" with p=p is_sponsored=False %}
        {% empty %}{% if not sponsored %}<div class="card empty"><h3>No providers match these filters</h3><p>Try removing a filter or searching a nearby town.</p></div>{% endif %}{% endfor %}

        {% if page.has_other_pages %}
        <nav class="row" aria-label="Pages" style="justify-content:center">
          {% if page.has_previous %}<a class="btn btn-outline btn-sm" href="?{% for k, v in request.GET.items %}{% if k != 'page' %}{{ k }}={{ v|urlencode }}&amp;{% endif %}{% endfor %}page={{ page.previous_page_number }}">Previous</a>{% endif %}
          <span class="small muted">Page {{ page.number }} of {{ page.paginator.num_pages }}</span>
          {% if page.has_next %}<a class="btn btn-outline btn-sm" href="?{% for k, v in request.GET.items %}{% if k != 'page' %}{{ k }}={{ v|urlencode }}&amp;{% endif %}{% endfor %}page={{ page.next_page_number }}">Next</a>{% endif %}
        </nav>
        {% endif %}

        <div class="card band-green" style="border:0"><div class="row between"><div><strong style="color:var(--navy)">Booking for a parent in Kerala?</strong><div class="small">Care for Parents members get a care manager who arranges appointments and checks on progress.</div></div><a class="btn btn-navy btn-sm" href="{% url 'care:plans' %}">Learn more</a></div></div>
      </div>
    </div>
  </form>
</section>
{% endblock %}
HA_EOF
}

write_static_text() {
  mkdir -p "$STAGE/static/css" "$STAGE/static/js"
  cat > "$STAGE/static/css/site.css" <<'HA_EOF'
/* Healthy Angel — site styles. Colours are taken from the Healthy Angel logo. */
:root {
  --navy: #0E2F6E;
  --blue: #1B6FC2;
  --sky: #EEF6FD;
  --sky-2: #DCEBFA;
  --green: #2E7D16;
  --green-dark: #2E6B14;
  --green-tint: #EDF7E6;
  --green-line: #CFE5C2;
  --red: #C62828;
  --red-tint: #FDECEC;
  --amber-tint: #FFF3D6;
  --amber-text: #7A4B00;
  --text: #3D4B5C;
  --muted: #5B6B7C;
  --line: #D9E4EF;
  --line-soft: #EEF2F6;
  --bg: #F6F9FC;
  --radius: 16px;
  --shadow: 0 10px 30px rgba(14, 47, 110, .08);
}
* { box-sizing: border-box; }
html { -webkit-text-size-adjust: 100%; }
body { margin: 0; font-family: "Plus Jakarta Sans", system-ui, -apple-system, "Segoe UI", sans-serif; color: var(--text); background: #fff; font-size: 16px; line-height: 1.55; }
body.app { background: var(--bg); }
a { color: var(--blue); text-decoration: none; }
a:hover { color: var(--navy); }
h1, h2, h3, h4 { color: var(--navy); font-weight: 800; line-height: 1.2; margin: 0 0 .5em; }
h1 { font-size: clamp(28px, 4vw, 40px); }
h2 { font-size: clamp(22px, 2.6vw, 30px); }
h3 { font-size: 19px; }
p { margin: 0 0 1em; }
img { max-width: 100%; }
.container { max-width: 1280px; margin: 0 auto; padding: 0 24px; }
.narrow { max-width: 760px; }
.muted { color: var(--muted); }
.small { font-size: 14px; }
.tiny { font-size: 13px; }
.stack > * + * { margin-top: 16px; }
.row { display: flex; flex-wrap: wrap; gap: 16px; align-items: center; }
.between { justify-content: space-between; }
.grid { display: grid; gap: 16px; }
.grid-2 { grid-template-columns: repeat(auto-fit, minmax(300px, 1fr)); }
.grid-3 { grid-template-columns: repeat(auto-fit, minmax(240px, 1fr)); }
.grid-4 { grid-template-columns: repeat(auto-fit, minmax(200px, 1fr)); }
.layout { display: flex; flex-wrap: wrap; gap: 24px; align-items: flex-start; }
.layout > .main { flex: 999 1 560px; min-width: 0; }
.layout > .side { flex: 1 1 300px; min-width: 0; }
.section { padding: 48px 0; }
.sr-only { position: absolute; width: 1px; height: 1px; overflow: hidden; clip: rect(0 0 0 0); white-space: nowrap; }

/* Emergency strip & header */
.emergency-strip { background: var(--red-tint); color: #8E1B1B; font-size: 14px; padding: 9px 24px; text-align: center; }
.site-header { background: #fff; border-bottom: 1px solid var(--line); position: sticky; top: 0; z-index: 20; }
.site-header .container { display: flex; flex-wrap: wrap; align-items: center; gap: 10px 22px; padding-top: 12px; padding-bottom: 12px; }
.logo img { height: 40px; display: block; }
.nav { display: flex; flex-wrap: wrap; gap: 4px 18px; font-weight: 600; font-size: 14.5px; flex: 1 1 auto; }
.nav a { color: var(--navy); padding: 6px 0; }
.nav a.active { box-shadow: inset 0 -3px 0 var(--green); }
.header-actions { display: flex; gap: 8px; align-items: center; flex-wrap: wrap; }

/* Buttons */
.btn { display: inline-flex; align-items: center; justify-content: center; gap: 8px; font: inherit; font-weight: 700; font-size: 15px; padding: 12px 20px; border-radius: 12px; border: 1px solid transparent; cursor: pointer; text-align: center; line-height: 1.2; min-height: 44px; }
.btn-primary { background: var(--green); color: #fff; }
.btn-primary:hover { background: #256612; color: #fff; }
.btn-navy { background: var(--navy); color: #fff; }
.btn-navy:hover { background: #0a2355; color: #fff; }
.btn-soft { background: var(--sky); color: var(--navy); }
.btn-soft-green { background: var(--green-tint); color: var(--green-dark); }
.btn-outline { background: #fff; border-color: var(--line); color: var(--navy); }
.btn-outline-green { background: #fff; border-color: var(--green); color: var(--green); }
.btn-danger { background: #fff; border: 2px solid var(--red); color: var(--red); }
.btn-danger-solid { background: var(--red); color: #fff; }
.btn-pill { border-radius: 999px; padding: 9px 18px; font-size: 14px; min-height: 40px; }
.btn-block { width: 100%; }
.btn-sm { padding: 8px 14px; font-size: 14px; min-height: 36px; }
.linkish { background: none; border: 0; padding: 0; font: inherit; color: var(--blue); font-weight: 700; cursor: pointer; }

/* Cards & badges */
.card { background: #fff; border: 1px solid var(--line); border-radius: var(--radius); padding: 22px; }
.card-lg { border-radius: 22px; padding: 28px; }
.card.raised { box-shadow: var(--shadow); }
.card.sponsored { border-color: #F2D58C; }
.badge { display: inline-flex; align-items: center; gap: 4px; font-size: 12px; font-weight: 800; padding: 3px 9px; border-radius: 6px; white-space: nowrap; }
.badge-verified { background: var(--green-tint); color: var(--green-dark); }
.badge-sponsored { background: var(--amber-tint); color: var(--amber-text); }
.badge-blue { background: var(--sky); color: var(--navy); }
.badge-red { background: var(--red-tint); color: #8E1B1B; }
.badge-grey { background: #F0F3F7; color: var(--text); }
.chip { display: inline-block; background: var(--sky); color: var(--navy); font-weight: 600; font-size: 13px; padding: 6px 10px; border-radius: 8px; }
.chip-green { background: var(--green-tint); color: var(--green-dark); }
.avatar { width: 72px; height: 72px; border-radius: 16px; background: var(--sky); color: var(--navy); font-weight: 800; font-size: 24px; display: flex; align-items: center; justify-content: center; flex: none; }
.price { font-size: 22px; font-weight: 800; color: var(--navy); }
.status { font-weight: 700; font-size: 13px; padding: 4px 10px; border-radius: 999px; background: #F0F3F7; color: var(--text); white-space: nowrap; }
.status-confirmed, .status-completed, .status-active, .status-paid, .status-resolved { background: var(--green-tint); color: var(--green-dark); }
.status-payment_successful, .status-payment_pending, .status-created, .status-pending_payment, .status-refund_pending, .status-pending, .status-acknowledged, .status-at_hospital { background: var(--amber-tint); color: var(--amber-text); }
.status-cancelled, .status-provider_declined, .status-failed, .status-expired, .status-no_show, .status-open { background: var(--red-tint); color: #8E1B1B; }

/* Hero & home */
.hero { background: linear-gradient(180deg, var(--sky) 0%, #fff 100%); }
.hero .container { padding-top: 56px; padding-bottom: 48px; display: flex; flex-wrap: wrap; gap: 40px; align-items: center; }
.hero-copy { flex: 999 1 540px; min-width: 0; }
.hero h1 { font-size: clamp(34px, 5vw, 52px); line-height: 1.1; }
.hero .lead { font-size: 19px; max-width: 600px; }
.pill-note { display: inline-block; background: var(--green-tint); color: var(--green-dark); font-weight: 700; font-size: 13px; padding: 6px 12px; border-radius: 999px; margin-bottom: 14px; }
.searchbar { background: #fff; border: 1px solid var(--line); border-radius: 16px; box-shadow: 0 8px 28px rgba(14,47,110,.10); padding: 10px; display: flex; flex-wrap: wrap; gap: 10px; }
.searchbar label { flex: 2 1 240px; display: flex; flex-direction: column; padding: 4px 12px; font-size: 12px; font-weight: 700; color: var(--navy); }
.searchbar label + label { flex: 1 1 160px; border-left: 1px solid var(--line); }
.searchbar input { border: 0; outline: 0; font: inherit; font-size: 16px; font-weight: 500; color: var(--text); padding: 6px 0; }
.quick-links { display: flex; flex-wrap: wrap; gap: 10px; margin-top: 18px; }
.quick-links a { background: #fff; border: 1px solid var(--line); border-radius: 999px; padding: 8px 14px; color: var(--navy); font-weight: 600; font-size: 14px; }
.parents-card { flex: 1 1 360px; min-width: 0; }
.parents-card img { display: block; margin: 0 auto 12px; max-width: 260px; width: 100%; }
.cat-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(160px, 1fr)); gap: 14px; }
.cat { border: 1px solid var(--line); border-radius: 16px; padding: 18px 16px; display: flex; flex-direction: column; gap: 10px; color: var(--navy); background: #fff; }
.cat:hover { border-color: var(--blue); box-shadow: var(--shadow); }
.cat .icon { width: 44px; height: 44px; border-radius: 12px; background: var(--sky); display: flex; align-items: center; justify-content: center; }
.cat .icon.green { background: var(--green-tint); }
.cat strong { font-size: 15px; }
.cat span.tiny { color: var(--muted); margin-top: -6px; }
.band-green { background: var(--green-tint); }
.band-sky { background: var(--sky); }
.eyebrow { font-weight: 800; font-size: 13px; letter-spacing: .08em; color: var(--green-dark); text-transform: uppercase; }
.plan { background: #fff; border: 1px solid var(--green-line); border-radius: 18px; padding: 24px; display: flex; flex-direction: column; gap: 10px; position: relative; }
.plan.popular { border: 2px solid var(--green); }
.plan .ribbon { position: absolute; top: -12px; left: 20px; background: var(--green); color: #fff; font-size: 12px; font-weight: 800; padding: 4px 10px; border-radius: 999px; }
.plan ul { margin: 6px 0 0; padding-left: 20px; }
.plan li { margin: 4px 0; font-size: 15px; }
.step-num { width: 34px; height: 34px; border-radius: 50%; background: var(--navy); color: #fff; font-weight: 800; display: flex; align-items: center; justify-content: center; }

/* Forms */
.form-card { max-width: 640px; }
form .field { margin-bottom: 16px; }
label, .label { display: block; font-weight: 700; color: var(--navy); font-size: 14px; margin-bottom: 6px; }
input[type=text], input[type=email], input[type=password], input[type=number], input[type=tel], input[type=date], input[type=time], input[type=datetime-local], input[type=url], select, textarea {
  width: 100%; font: inherit; font-size: 16px; padding: 11px 13px; border: 1px solid var(--line); border-radius: 10px; background: #fff; color: var(--text); }
input:focus, select:focus, textarea:focus { outline: 2px solid var(--blue); outline-offset: 1px; border-color: var(--blue); }
input[type=checkbox], input[type=radio] { width: 18px; height: 18px; accent-color: var(--green); vertical-align: middle; }
.check { display: flex; gap: 10px; align-items: flex-start; font-weight: 500; color: var(--text); }
.check input { margin-top: 3px; flex: none; }
.helptext, .field .help { display: block; font-size: 13px; color: var(--muted); margin-top: 4px; font-weight: 400; }
.errorlist { list-style: none; padding: 0; margin: 4px 0; color: var(--red); font-size: 14px; font-weight: 600; }
.form-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(240px, 1fr)); gap: 0 16px; }
ul.radio-list, .field ul { list-style: none; padding: 0; margin: 0; display: flex; flex-direction: column; gap: 8px; }
.field ul label { font-weight: 500; color: var(--text); display: flex; gap: 8px; align-items: center; }

/* Filters / search */
.filters { background: #fff; border: 1px solid var(--line); border-radius: 18px; padding: 20px; font-size: 14px; }
.filters fieldset { border: 0; padding: 0; margin: 0 0 18px; }
.filters legend { font-weight: 800; color: var(--navy); margin-bottom: 8px; padding: 0; }
.filters .check { margin-bottom: 8px; }
.result { display: flex; flex-wrap: wrap; gap: 20px; }
.result .info { flex: 1 1 320px; min-width: 0; }
.result .act { flex: 0 1 210px; display: flex; flex-direction: column; gap: 8px; align-items: stretch; text-align: right; }

/* Provider profile */
.profile-cover { height: 140px; background: linear-gradient(120deg, var(--sky-2) 0%, #E7F4DE 100%); }
.profile-head { padding: 0 28px 24px; display: flex; flex-wrap: wrap; gap: 22px; align-items: flex-end; margin-top: -46px; }
.profile-head .avatar { width: 104px; height: 104px; border-radius: 22px; border: 4px solid #fff; box-shadow: var(--shadow); background: #fff; font-size: 34px; }
.tabs { border-top: 1px solid var(--line); padding: 0 28px; display: flex; flex-wrap: wrap; gap: 4px 26px; font-weight: 700; font-size: 15px; }
.tabs a { color: var(--muted); padding: 14px 0; }
.tabs a.active { color: var(--navy); box-shadow: inset 0 -3px 0 var(--green); }
.svc-row { display: flex; flex-wrap: wrap; gap: 12px; align-items: center; padding: 16px 0; border-top: 1px solid var(--line-soft); }
.svc-row .grow { flex: 1 1 280px; }
.slot-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(92px, 1fr)); gap: 8px; }
.slot { position: relative; }
.slot input { position: absolute; opacity: 0; }
.slot span, a.slot-link { display: block; text-align: center; border: 1px solid var(--green-line); background: #F4FAF0; color: var(--green-dark); padding: 10px 4px; border-radius: 10px; font-weight: 700; font-size: 14px; cursor: pointer; }
.slot input:checked + span { background: var(--green); color: #fff; border-color: var(--green); }
.slot input:focus-visible + span { outline: 2px solid var(--blue); outline-offset: 2px; }
.day-label { font-weight: 800; color: var(--navy); margin: 18px 0 8px; font-size: 15px; }
.patient-opts { display: grid; grid-template-columns: repeat(auto-fill, minmax(180px, 1fr)); gap: 10px; }
.patient-opt input { position: absolute; opacity: 0; }
.patient-opt span { display: block; border: 1px solid var(--line); border-radius: 12px; padding: 14px; cursor: pointer; background: #fff; }
.patient-opt span strong { display: block; color: var(--navy); }
.patient-opt input:checked + span { border: 2px solid var(--green); background: var(--green-tint); padding: 13px; }
.patient-opt input:focus-visible + span { outline: 2px solid var(--blue); }
.patient-opt { position: relative; }

/* Tables */
.table-wrap { overflow-x: auto; }
table { width: 100%; border-collapse: collapse; font-size: 15px; }
th, td { text-align: left; padding: 12px 10px; border-bottom: 1px solid var(--line-soft); vertical-align: top; }
th { color: var(--muted); font-size: 13px; font-weight: 700; text-transform: uppercase; letter-spacing: .04em; }
.summary td:last-child, .summary th:last-child { text-align: right; }
.summary tr.total td { font-weight: 800; color: var(--navy); font-size: 18px; border-top: 2px solid var(--line); }

/* Dashboard */
.dash-tabs { display: flex; flex-wrap: wrap; gap: 8px; margin-bottom: 20px; }
.dash-tabs a { padding: 10px 16px; border-radius: 999px; font-weight: 700; font-size: 14px; color: var(--navy); background: #fff; border: 1px solid var(--line); }
.dash-tabs a.active { background: var(--navy); color: #fff; border-color: var(--navy); }
.stat { background: #fff; border: 1px solid var(--line); border-radius: 16px; padding: 18px; }
.stat .num { font-size: 28px; font-weight: 800; color: var(--navy); }
.list-item { display: flex; flex-wrap: wrap; gap: 12px; align-items: center; justify-content: space-between; padding: 14px 0; border-top: 1px solid var(--line-soft); }
.list-item:first-child { border-top: 0; }
.timeline { list-style: none; padding: 0; margin: 0; }
.timeline li { padding: 0 0 14px 22px; position: relative; font-size: 14px; }
.timeline li::before { content: ""; position: absolute; left: 4px; top: 6px; width: 9px; height: 9px; border-radius: 50%; background: var(--green); }
.timeline li::after { content: ""; position: absolute; left: 8px; top: 16px; bottom: 0; width: 1px; background: var(--line); }
.timeline li:last-child::after { display: none; }
.empty { text-align: center; padding: 28px; color: var(--muted); }

/* Messages */
.messages { list-style: none; padding: 0; margin: 16px 0 0; }
.messages li { padding: 12px 16px; border-radius: 12px; margin-bottom: 8px; font-weight: 600; background: var(--sky); color: var(--navy); }
.messages li.success { background: var(--green-tint); color: var(--green-dark); }
.messages li.error, .messages li.warning { background: var(--red-tint); color: #8E1B1B; }

/* Footer */
.site-footer { background: var(--navy); color: #D6E2F2; margin-top: 48px; }
.site-footer .container { padding-top: 40px; padding-bottom: 40px; display: flex; flex-wrap: wrap; gap: 32px; justify-content: space-between; }
.site-footer a { color: #D6E2F2; }
.site-footer a:hover { color: #fff; }
.site-footer strong { color: #fff; }
.footer-logo { background: #fff; border-radius: 12px; padding: 10px 14px; display: inline-block; }
.footer-logo img { height: 36px; display: block; }
.footer-cols { display: flex; flex-wrap: wrap; gap: 44px; font-size: 14px; }
.footer-cols div { display: flex; flex-direction: column; gap: 9px; }

.test-banner { background: #FFF3D6; color: #7A4B00; text-align: center; font-size: 13px; font-weight: 700; padding: 6px; }

.mobile-menu { display: none; }
.mobile-menu summary { list-style: none; cursor: pointer; font-weight: 700; color: var(--navy); border: 1px solid var(--line); border-radius: 999px; padding: 8px 16px; min-height: 40px; display: inline-flex; align-items: center; }
.mobile-menu summary::-webkit-details-marker { display: none; }
.mobile-menu nav { display: flex; flex-direction: column; gap: 2px; padding: 10px 0; }
.mobile-menu nav a { color: var(--navy); font-weight: 600; padding: 10px 0; border-bottom: 1px solid var(--line-soft); }
@media (max-width: 900px) {
  .nav { display: none; }
  .mobile-menu { display: block; order: 3; flex-basis: 100%; }
  .mobile-menu:not([open]) { flex-basis: auto; }
  .header-actions { margin-left: auto; }
}
@media (max-width: 640px) {
  .emergency-strip { font-size: 13px; padding: 8px 12px; }
  .test-banner { font-size: 12px; }
  .container { padding: 0 16px; }
  .searchbar label + label { border-left: 0; border-top: 1px solid var(--line); }
  .result .act { text-align: left; flex-basis: 100%; }
  .profile-head, .tabs { padding-left: 18px; padding-right: 18px; }
  .site-header { position: static; }
}

/* ===== v2.2 homepage redesign: header, photo hero, illustrated tiles and banners ===== */
:root { --nri: #4B3FA0; --nri-tint: #EEEBFB; }
.emergency-strip { font-size: 13px; padding: 6px 24px; }

/* Header */
.site-header { border-bottom: 0; box-shadow: 0 2px 14px rgba(14, 47, 110, .08); }
.site-header .container { padding-top: 8px; padding-bottom: 8px; }
.logo { display: flex; flex-direction: column; align-items: flex-start; gap: 1px; }
.logo img { height: 42px; }
.logo-tag { font-size: 9.5px; font-weight: 600; color: var(--navy); letter-spacing: .02em; line-height: 1; padding-left: 4px; white-space: nowrap; }
.nav { gap: 2px; justify-content: center; flex-wrap: nowrap; }
.nav a { padding: 8px 12px; border-radius: 10px; font-weight: 600; font-size: 14.5px; white-space: nowrap; }
.nav a:hover { background: var(--sky); color: var(--navy); }
.nav a.active { background: var(--blue); color: #fff; box-shadow: none; }
.dd { position: relative; }
.dd > a::after { content: ""; display: inline-block; width: 6px; height: 6px; margin: 0 0 3px 7px; border: solid currentColor; border-width: 0 1.8px 1.8px 0; transform: rotate(45deg); }
.dd-menu { display: none; position: absolute; top: 100%; left: 0; min-width: 230px; background: #fff; border: 1px solid var(--line); border-radius: 14px; box-shadow: 0 14px 34px rgba(14,47,110,.16); padding: 8px; z-index: 40; }
.dd:hover .dd-menu, .dd:focus-within .dd-menu { display: block; }
.dd-menu a { display: block; padding: 9px 12px; font-weight: 600; font-size: 14px; }
.loc-pill { display: none; align-items: center; gap: 6px; border: 1px solid var(--line); border-radius: 999px; padding: 8px 14px; font-size: 14px; font-weight: 600; color: var(--navy); background: #fff; }
.btn-login svg { flex: none; }
.btn-outline-nri { background: #fff; border-color: var(--nri); color: var(--nri); }
.btn-outline-nri:hover { background: var(--nri-tint); color: var(--nri); }
.btn-outline-green:hover { background: var(--green-tint); color: var(--green-dark); }
@media (min-width: 1101px) {
  .site-header .container { flex-wrap: nowrap; }
  .site-header .header-actions { flex-wrap: nowrap; white-space: nowrap; }
}
@media (min-width: 1360px) { .loc-pill { display: inline-flex; } }
@media (max-width: 1100px) {
  .nav { display: none; }
  .mobile-menu { display: block; order: 3; flex-basis: 100%; }
  .mobile-menu:not([open]) { flex-basis: auto; }
  .header-actions { margin-left: auto; }
}

/* Hero: compact band with the family photo fading in from the right */
.hero2 { position: relative; overflow: hidden; min-height: clamp(260px, 22vw, 360px);
  background:
    radial-gradient(circle at 12% 18%, rgba(255,255,255,.75) 0, rgba(255,255,255,0) 30%),
    radial-gradient(circle at 30% 100%, rgba(122,190,86,.40) 0, rgba(122,190,86,0) 46%),
    radial-gradient(circle at 48% 20%, rgba(255,230,150,.35) 0, rgba(255,230,150,0) 28%),
    linear-gradient(120deg, #D9EEF5 0%, #E2F2D8 50%, #BFE0A6 100%); }
.hero2-art { position: absolute; top: 0; right: 0; bottom: 0; width: 53%; }
.hero-photo { display: block; width: 100%; height: 100%; object-fit: cover; object-position: right center;
  -webkit-mask-image: linear-gradient(to right, transparent 0, #000 26%); mask-image: linear-gradient(to right, transparent 0, #000 26%); }
.hv-tag { position: absolute; z-index: 2; right: 24px; top: 22px; margin: 0; text-align: right; font-size: clamp(20px, 2.3vw, 30px); font-style: italic; font-weight: 600; color: #fff; text-shadow: 0 2px 12px rgba(0,0,0,.5); line-height: 1.2; }
.hero-photo.baked ~ .hv-tag { display: none; }
.hero2-copy { position: relative; z-index: 2; max-width: 1280px; margin: 0 auto; padding: 28px 24px 42px; }
.hero2-in { max-width: min(700px, 58%); }
.hero2 h1 { font-size: clamp(28px, 2.9vw, 42px); line-height: 1.12; letter-spacing: -.015em; margin-bottom: 8px; }
.hero2 .sub { font-size: clamp(15px, 1.35vw, 18px); color: var(--navy); font-weight: 500; line-height: 1.4; margin-bottom: 14px; }
.sbar { display: flex; flex-wrap: nowrap; align-items: center; gap: 4px; background: #fff; border: 1px solid var(--line); border-radius: 16px; box-shadow: 0 8px 24px rgba(14,47,110,.14); padding: 5px 5px 5px 8px; }
.sbar label { margin: 0; display: flex; align-items: center; gap: 7px; font-weight: 500; min-width: 0; }
.sbar select, .sbar input { border: 0; outline: 0; background: transparent; padding: 9px 4px; font: inherit; font-size: 14px; color: var(--text); min-width: 0; width: 100%; border-radius: 8px; text-overflow: ellipsis; }
.sbar select:focus, .sbar input:focus { outline: 2px solid var(--blue); outline-offset: 0; }
.sb-cat { flex: 0 0 auto; border-right: 1px solid var(--line); padding-right: 6px; }
.sb-cat select { font-weight: 700; color: var(--navy); cursor: pointer; width: auto; }
.sb-q { flex: 3 1 0; min-width: 150px; }
.sb-city { flex: 1.6 1 0; min-width: 172px; border-left: 1px solid var(--line); padding-left: 10px; }
.sb-q svg, .sb-city svg { flex: none; }
.sb-go { padding: 10px 24px; border-radius: 11px; min-height: 40px; }
.pills { display: flex; flex-wrap: wrap; gap: 8px; margin-top: 12px; }
.pills a { display: inline-flex; align-items: center; gap: 6px; background: rgba(255,255,255,.9); border: 1px solid #fff; border-radius: 999px; padding: 6px 12px; color: var(--navy); font-weight: 600; font-size: 13px; white-space: nowrap; box-shadow: 0 2px 8px rgba(14,47,110,.07); }
.pills a:hover { background: #fff; border-color: var(--blue); }

/* Service tiles */
.svc-wrap { position: relative; z-index: 3; margin-top: -26px; }
.svc-tiles { display: grid; grid-template-columns: repeat(9, minmax(0, 1fr)); gap: 8px; background: rgba(255,255,255,.95); border: 1px solid var(--line); border-radius: 22px; padding: 12px; box-shadow: 0 12px 32px rgba(14,47,110,.13); }
.tile { display: flex; flex-direction: column; align-items: center; text-align: center; gap: 3px; padding: 14px 6px 12px; border-radius: 16px; color: var(--navy); background: linear-gradient(180deg, #F2F8FF 0%, #fff 100%); border: 1px solid transparent; }
.tile:hover { border-color: var(--blue); box-shadow: var(--shadow); color: var(--navy); }
.tile .ti { display: flex; height: 50px; align-items: center; }
.tile strong { font-size: 14px; line-height: 1.2; }
.tile > span:last-child { font-size: 11.5px; color: var(--muted); line-height: 1.3; }
.more-cats { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; margin-top: 12px; }
.more-cats a { font-size: 13px; font-weight: 600; background: var(--sky); border-radius: 999px; padding: 4px 12px; color: var(--navy); }
.more-cats a:hover { background: var(--sky-2); }

/* Steps / family / NRI */
.trio { display: grid; grid-template-columns: 1.7fr 1.05fr 1.05fr; gap: 14px; margin-top: 22px; }
.panel { position: relative; overflow: hidden; border-radius: 18px; padding: 18px 20px; border: 1px solid var(--line); display: flex; gap: 8px; min-height: 150px; }
.panel h2 { font-size: 18px; display: flex; align-items: center; gap: 8px; margin-bottom: 6px; }
.panel p { font-size: 13.5px; margin: 0 0 10px; }
.panel-steps { flex-direction: column; background: linear-gradient(135deg, #EAF4FF, #F6FAFF); }
.panel-family { background: linear-gradient(135deg, #E4F4D9, #F2FAEC); border-color: var(--green-line); }
.panel-nri { background: linear-gradient(135deg, #E4DFFA, #F3F1FD); border-color: #D6D0F2; }
.pf-text { position: relative; z-index: 1; flex: 1 1 55%; display: flex; flex-direction: column; align-items: flex-start; }
.pf-text .btn { margin-top: auto; white-space: nowrap; padding: 8px 14px; font-size: 13.5px; min-height: 38px; }
.pf-art { flex: 0 0 38%; align-self: flex-end; width: 38%; height: auto; margin: 0 -8px -18px 0; }
.steps4 { list-style: none; margin: 4px 0 0; padding: 0; display: grid; grid-template-columns: repeat(4, 1fr); gap: 20px; }
.steps4 li { display: grid; grid-template-columns: auto auto; grid-template-areas: "n i" "t t"; justify-content: start; align-items: center; gap: 6px 8px; position: relative; }
.steps4 li + li::before { content: "→"; position: absolute; left: -16px; top: 6px; color: var(--muted); font-weight: 700; }
.steps4 .sn { grid-area: n; width: 24px; height: 24px; border-radius: 50%; background: var(--green); color: #fff; font-weight: 800; font-size: 13px; display: flex; align-items: center; justify-content: center; }
.steps4 .si { grid-area: i; display: flex; width: 40px; height: 40px; border-radius: 12px; background: #fff; align-items: center; justify-content: center; box-shadow: 0 2px 8px rgba(14,47,110,.08); }
.steps4 li > div { grid-area: t; }
.steps4 strong { display: block; color: var(--navy); font-size: 14px; line-height: 1.2; }
.steps4 li > div > span { font-size: 12px; color: var(--muted); line-height: 1.3; display: block; margin-top: 2px; }

/* Featured providers + app card */
.fp-row { display: grid; grid-template-columns: minmax(0, 1fr) 360px; gap: 14px; margin-top: 22px; }
.fp-main { align-self: start; background: #fff; border: 1px solid var(--line); border-radius: 18px; padding: 16px 20px; }
.h-sm { font-size: 18px; margin: 0 0 10px; }
.viewall { font-size: 13px; font-weight: 700; display: inline-flex; align-items: center; gap: 5px; margin-bottom: 10px; }
.fp-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(190px, 1fr)); gap: 12px; }
.fp { display: flex; gap: 10px; align-items: center; border: 1px solid var(--line); border-radius: 12px; padding: 8px; color: var(--text); background: #fff; }
.fp:hover { border-color: var(--blue); box-shadow: var(--shadow); color: var(--text); }
.fp-av { width: 62px; height: 52px; border-radius: 8px; background: linear-gradient(135deg, var(--sky-2), #F0F8FF); display: flex; align-items: center; justify-content: center; flex: none; }
.fp-info { display: flex; flex-direction: column; min-width: 0; font-size: 12.5px; color: var(--muted); line-height: 1.35; }
.fp-info strong { color: var(--navy); font-size: 14px; }
.fp-rate { display: inline-flex; align-items: center; gap: 4px; color: var(--text); }
.fp-empty p { max-width: 560px; }
.app-card { display: grid; grid-template-columns: 96px 1fr; grid-template-areas: "ph tx" "bd bd"; gap: 8px 14px; align-items: center; background: linear-gradient(160deg, #F2F8FF, #E6F5DD); border: 1px solid var(--line); border-radius: 18px; padding: 14px 18px; }
.phone { grid-area: ph; width: 84px; height: 124px; margin: 0 auto; border: 4px solid #17283F; border-radius: 16px; background: #fff; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 2px; text-align: center; font-weight: 800; font-size: 11px; line-height: 1.05; color: var(--navy); }
.phone img { width: 40px; }
.app-text { grid-area: tx; display: flex; flex-direction: column; gap: 4px; }
.app-text strong { color: var(--navy); font-size: 17px; line-height: 1.2; }
.store-badges { grid-area: bd; display: flex; gap: 8px; }
.store-badges > span { flex: 1; background: #0B1B33; color: #fff; border-radius: 9px; padding: 7px 12px; font-weight: 700; font-size: 13px; display: flex; flex-direction: column; line-height: 1.2; }
.store-badges small { font-weight: 600; font-size: 10.5px; color: #BFD3EE; }

/* Promo banners */
.promos { display: grid; grid-template-columns: repeat(auto-fit, minmax(280px, 1fr)); gap: 14px; margin-top: 22px; }
.promo { position: relative; display: flex; align-items: center; min-height: 128px; border-radius: 18px; padding: 18px 22px; color: #fff; overflow: hidden; }
.promo .art { position: absolute; bottom: 0; height: 100%; width: auto; max-width: 55%; }
.promo .art-left { left: 0; }
.promo .art-full { right: 0; width: 100%; max-width: none; }
.promo .pt { position: relative; z-index: 1; display: flex; flex-direction: column; gap: 3px; align-items: flex-start; }
.promo.txt-right .pt { margin-left: auto; width: 56%; }
.promo strong { font-size: 19px; color: #fff; line-height: 1.2; }
.promo .pt > span { font-size: 13.5px; }
.promo em { font-style: normal; font-weight: 700; font-size: 13px; background: #fff; color: var(--navy); border-radius: 999px; padding: 7px 14px; margin-top: 8px; display: inline-flex; align-items: center; gap: 6px; }
.promo:hover { color: #fff; box-shadow: var(--shadow); }
.promo-elder { background: linear-gradient(135deg, #1B5642, #2F7D5E); }
.promo-tour { background: linear-gradient(135deg, #0E4468, #17789E); }
.promo-well { background: linear-gradient(135deg, #2A5E12, #3F8A22); }
.band-green { margin-top: 36px; }
.band-green > .container { padding-left: 24px; padding-right: 24px; }

@media (max-width: 1180px) {
  .svc-tiles { grid-template-columns: repeat(auto-fit, minmax(118px, 1fr)); }
  .fp-row { grid-template-columns: 1fr; }
  .app-card { max-width: 520px; }
}
@media (max-width: 980px) {
  .hero2 { min-height: 0; display: flex; flex-direction: column; }
  .hero2-art { position: relative; order: 2; width: 100%; height: 230px; }
  .hero-photo { -webkit-mask-image: linear-gradient(to bottom, transparent 0, #000 22%); mask-image: linear-gradient(to bottom, transparent 0, #000 22%); }
  .hero2-copy { order: 1; padding: 26px 20px 4px; width: 100%; }
  .hero2-in { max-width: none; }
  .trio { grid-template-columns: 1fr; }
}
@media (max-width: 640px) {
  .sbar { flex-wrap: wrap; padding: 8px; }
  .sb-cat, .sb-city, .sb-q { flex: 1 1 100%; border: 0; padding: 0 6px; }
  .sb-go { width: 100%; }
  .steps4 { grid-template-columns: repeat(2, 1fr); }
  .steps4 li + li::before { display: none; }
  .svc-wrap { margin-top: -10px; }
  .mobile-menu { order: 2; flex-basis: auto; margin-left: auto; }
  .mobile-menu[open] { order: 4; flex-basis: 100%; }
  .header-actions { margin-left: 0; order: 3; }
  .btn-login { padding: 8px 12px; }
  .promo.txt-right .pt { width: 60%; }
}
@media (prefers-reduced-motion: no-preference) {
  .tile, .promo, .fp { transition: box-shadow .15s ease, border-color .15s ease; }
}
HA_EOF
  cat > "$STAGE/static/js/checkout.js" <<'HA_EOF'
// Razorpay checkout. Configuration comes from a JSON block rendered by the server (no inline script).
(function () {
  var cfgEl = document.getElementById("rzp-config");
  if (!cfgEl || typeof Razorpay === "undefined") { return; }
  var cfg = JSON.parse(cfgEl.textContent);
  var options = {
    key: cfg.key, amount: cfg.amount, currency: cfg.currency, name: "Healthy Angel",
    description: cfg.description, order_id: cfg.order_id,
    prefill: { name: cfg.name, email: cfg.email, contact: cfg.contact },
    theme: { color: "#2E7D16" },
    handler: function (r) {
      document.getElementById("rp_order").value = r.razorpay_order_id;
      document.getElementById("rp_payment").value = r.razorpay_payment_id;
      document.getElementById("rp_signature").value = r.razorpay_signature;
      document.getElementById("verify-form").submit();
    },
    modal: { ondismiss: function () { /* closed: booking stays "payment pending"; user can retry */ } }
  };
  var rzp = new Razorpay(options);
  rzp.on("payment.failed", function (resp) {
    document.getElementById("rp_reason").value = (resp.error && resp.error.description) || "Payment failed";
    document.getElementById("fail-form").submit();
  });
  document.getElementById("pay-btn").addEventListener("click", function () { rzp.open(); });
  rzp.open();
})();
HA_EOF
  cat > "$STAGE/static/js/site.js" <<'HA_EOF'
// Healthy Angel — small behaviours, kept out of HTML so the Content-Security-Policy can forbid inline scripts.
document.addEventListener("change", function (e) {
  var el = e.target;
  if (el && el.matches && el.matches("[data-autosubmit]") && el.form) { el.form.submit(); }
});
HA_EOF
}

write_static_images() {
  mkdir -p "$STAGE/static/img"
  # binary file, embedded as base64 text
  base64 -d > "$STAGE/static/img/favicon.png" <<'HA_EOF'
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
HA_EOF
  # binary file, embedded as base64 text
  base64 -d > "$STAGE/static/img/logo-lockup.png" <<'HA_EOF'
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
MULYn+DrMQAAAABJRU5ErkJggg==
HA_EOF
  # binary file, embedded as base64 text
  base64 -d > "$STAGE/static/img/logo-mark.png" <<'HA_EOF'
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
1lr/+p1eTNOxdqHC1aEAAAAASUVORK5CYII=
HA_EOF
  base64 -d > "$STAGE/static/img/hero-default.jpg" <<'HA_EOF'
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
HA_EOF
}

write_manifest() {
  cat > "$STAGE/.manifest.sha256" <<'HA_EOF'
8450a63fb13b3ccb341be745e1f54816f837802b944308f6b86512d41897eab4  .env.example
08900da6f632f9dd5b16ff8ce0ececb0de98b684e7f0e21bb963c66ca8777247  .gitignore
31e3c9637c30037960e80a183bbad3914ef13852168c10b7b07adc33b0d3169c  README.md
fa0f861548f00c74a184badbda99f5923c853d694afd384aabeb236ca9968b31  manage.py
aac4912af6069d1719783cc402f070922e87c2a8317999820d82f0a69107986b  passenger_wsgi.py
5ba9cbd2a8bd23cf0c11e13da1619761f2f69f91f510fde8ce37749fc85fb033  requirements.txt
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  config/__init__.py
a6f5bc657de2ed0665a6b366c2fcc6d4b183017755d3f848febbb97646dbe146  config/asgi.py
d73a6a8010a6853b15c8382a3b67f67d1c77cf6c2d55973ba74bc35700fe96f2  config/settings.py
cde5e4c38f5c08d6f7cb861f129acec8450938fbdab24f55fbc955cf7d11e7b8  config/urls.py
e9e1c481e96316b2eec8073b9c5032fbdc5278e7be8788c781773a1888a9a8bb  config/wsgi.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  core/__init__.py
b2e328e31f08dc907100505521d13ee6a9ea67a240655d051120011ce49cfaf8  core/admin.py
3bf6f70757ad626f3ef622c526f6da1f7dfe77f649527e03408f5b325074c7fb  core/apps.py
fe121f461d59c32f6b2c0708f04d4ee4f5638e3f437e1249d69ab805ce566361  core/checks.py
edb4231816c32653d5401a2b1694e85b0dd9722fed09b31656dc6f1e9e1951b2  core/context_processors.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  core/management/__init__.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  core/management/commands/__init__.py
1bf1ec113a6139077729b32808ba94cc195eb5ec22dce20b41df8d3bdae8ba33  core/management/commands/seed_demo.py
3862284d1ca5d29d0bef53988de63688fe03fe7694e24fb0c5cf777606bba778  core/management/commands/send_reminders.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  core/migrations/__init__.py
563734a765db00f804e87c9317abe597df00e1e0e103902f690aac738910f404  core/models.py
205889832ccb69260fd8086acf9caada1035992fc35cfaebcf0b8efaf58449c6  core/notify.py
cab6c2be6e5a3a44f1ebbe68dfa8661b7f5cf268c2ae699c71d020dd5d6139d8  core/security.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  core/templatetags/__init__.py
a968d7896c68831691eabdc0462dca6aedbe29c6471507f9cc950c9c004c8334  core/templatetags/ha.py
89ee969fa4dab22b8919ebea6a19672826db06b9aef019680a095efe228a3666  core/tests.py
f487fd86317defc4ad546b31a20b652d636619029d7c857ab8118335b885af75  core/urls.py
7ca26c1a5f0b52e347c15a960e964f44fac1cd6dbc1fea183fcbd818de3d663f  core/views.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  accounts/__init__.py
52d70480e1d3a53e10be9b0de3e9b324e6ab008aa13ea31ac78902e0eebe0a04  accounts/admin.py
c7f97d7d89f2a45fff24699ddeae1d727b473ebe5074d1ae05b8427c354a92e8  accounts/apps.py
4f04b42417e4a73594d57ec0f6bc2a9976a8f0ddcb21d5ec5f59e53fc15b8de8  accounts/forms.py
57a563e3d1a38d9158f3509328397b0941e8e953967a48b72f44cbb1edbf8aa9  accounts/migrations/0001_initial.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  accounts/migrations/__init__.py
bec26e65c7539e9d606c0d867cbc76d143eef57193a113d03c446d53e527278c  accounts/models.py
377242b545a9ecba580b6cafa1b3a4ad91031e516f2d0bf579c7eec29c429c05  accounts/urls.py
425fcea63de4ef265cbe2a1e9027f3ce41fe1d39825551b1d290928525edecb9  accounts/views.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  providers/__init__.py
edddecab6b688b01e8acc4187f6e66ec9e8e4aed1e9ba6ef6b352fab559fd869  providers/admin.py
0e4de0a03f2565421a2345c39343d61f71485131e05d3b4fb6e2183c6274bbfb  providers/apps.py
244dde055ce1b423897d099f01507b833e0a8ac955947c9ba05a4d0e58c99e77  providers/forms.py
cd82ae32f501e79af86aa475ac84da5eaf26d0e56483dc87a2ecb1299323c132  providers/migrations/0001_initial.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  providers/migrations/__init__.py
3ecabe4df0e5d8ebcb9d266be18ddedb8835a05138c7ad5674b7cfcf0982e59d  providers/models.py
c47bc65753c7c743a54df8201a4f34f843d98ef0880721c4223dded303ffc153  providers/urls.py
86ce47b1c5186ea1f8220dc9ddd3138bfcb9b866ecce2f82277c596f9d28e5a5  providers/views.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  bookings/__init__.py
23124b6f97aacc4389d4245abdb91e2a45838e880484987a4d15d2c73e7ad900  bookings/admin.py
b7aeb44e062b8fe5bc8ed504871ca5efae9da0cd41d071791717874372113804  bookings/apps.py
69e3e9b02d2b8f2e7690d316623688c7c50172535380795d194a407ff4be7210  bookings/forms.py
efe491d0d8c0d4294449f4d1407451c4c67bdb81de783999a6150f1aafe1e3eb  bookings/migrations/0001_initial.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  bookings/migrations/__init__.py
b11c9d83bb3697656046384fb338ce06ae6a199dcb38b8dc2c7e18cbf82edbd6  bookings/models.py
6ceeb585d8eeedb11f478c278747cef99949b88e9c26d991a939aa2d80ea7a70  bookings/services.py
d38269d4140f42e1d3901721d4a81ad9192094170dc61345a40aec401a652258  bookings/tests.py
192cc114145ef2698ce8cccd63645ea080b71dbb8203e70860b7100252f86ce2  bookings/urls.py
dff5fad8a3392b2a6e58d9c04295476ae180e3324ef206e7384adea87d0b296f  bookings/views.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  payments/__init__.py
717b2da7eed02436ddf83c37cee49cfd32fbf5ce3d4c04b67a579084b75d3953  payments/admin.py
4357bc9626e1ed75fa674755108dcdd275f27e2c473e4384ff38249acd03d694  payments/apps.py
c9cb83cd4c319100167b08c36a0eb14fd0af9eaa0815990f306d10bf0045bd21  payments/gateways.py
d7d16e71e98c56b6240feb24edbb89f90553735f3392e8f1025c3734cb774afd  payments/migrations/0001_initial.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  payments/migrations/__init__.py
910d0213f0c6b500fdf2704b6ba101f885cb22b648df562d780a54a5544c20e7  payments/models.py
eedf92ae27f833e9198dbc0c4d3c93a2dc99a830ae81f08f91e1512bf6dad752  payments/services.py
6154cff3fcf27ebbafb1c087bd38321bf2f39ee9a008ee1abbd588bb098ddefe  payments/urls.py
2bc190d9b7b955f11efaaa0460ac4ab9518d812af4b1bb77eb51e87f0d5f6ec4  payments/views.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  care/__init__.py
f990dc3494937e5f3c49412d5c49ae982a4afc67c4845547378fa78753135392  care/admin.py
37fe20e27c50e883f296a71c1e2c3a28176ed79fb5e12be8060e967a0cfe54e3  care/apps.py
932dd3bfbc2e560822942dde15905e233de5c9f8b0c2e5aa30dc6a7bb0d9ce69  care/forms.py
e5ddcf3f288e6c09a970082fe4c52dcf7bcdce8d6f804f5e62075aedacefe09b  care/migrations/0001_initial.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  care/migrations/__init__.py
49ad5f2c49d6651c9eef3e36a9fa64351d2380bc70bb92e542e344ece5e33a66  care/models.py
d9d0585e4beaf8e4bddf985f6bab5400d5a1d8b669a60411fbd52568e2ed7116  care/urls.py
602d27b2c3814fbf034f175be96f0be1cee74a3bee702af28783f8cdc67d2ae9  care/views.py
db9d3ae8e291633a80c6bad643532a6e5738cd2cc47d26395e8f441dc9f0b75f  templates/accounts/dashboard.html
c7fe4c94beb85c160f93331c0db95ae9aaf6bdf66309f413ab325e3afb92d7b8  templates/accounts/family_form.html
b76f984194d6a480f623bdf9276513a01a0793dbd4c81154de67a973873dda81  templates/accounts/login.html
c96f201c61c3427f8e09d253b9cdf6a0b6cb8e216525779c7c5b2fca5a1004ad  templates/accounts/password_reset.html
68b377036f2fac46a20f31fa2f3d7b51078cd504bdf6fdd3e1ad8c090ed9467a  templates/accounts/password_reset_confirm.html
8b6487ceed2505820643e425fd53158833d1c44c3a5a4d40ed97e5ae9808db1b  templates/accounts/profile_form.html
8224bf31e7eb2abe4c41131fe26bf20bcced70fef2dff0862fc718840e86c47a  templates/accounts/signup.html
5fa525efdc8deb37dab727c18558f899b319f36c935cbdb1dbba9267c2eecfff  templates/accounts/simple_message.html
85fe644810965d665d572bc4ef7efc6b8ffe11c719b12d11bf2c46367751d55e  templates/base.html
195e88cc60abca2803a847da2c22d6be23ed42a68836252c7b085542abc724f5  templates/bookings/_steps.html
25a2c111498f1f9dcec57a55ca6c7b080b8712ba68259e97c934feb494488781  templates/bookings/book.html
09d0a2a82e906ef413aec50b59415bf7a9369e865d024159ded4cdf0ad451917  templates/bookings/cancel.html
7a9569d080f6b08631081ddc6316114b041bb01878808c1a0bde06741b2d2551  templates/bookings/detail.html
148d23fa8355070d0d2aaae781d83c17eaceb404bae8517f0dea8f48d12bf4b0  templates/bookings/reschedule.html
df166707697aef5b0c14133ceac052c912d9aca7917299037e4117a296829845  templates/bookings/review.html
0263639d4d25d5befa9c460f669202171ac2a67f4e55de44e20b093c84471949  templates/bookings/review_form.html
eca0e95f0324e8b031b2adca617489ea4faffb4251d1b49c2290dbc9fecd80c2  templates/care/console.html
029634c24a842e9089d7f32bc3e71f06288ffbc213912ea7ee66a1fd4e61bff7  templates/care/console_alert.html
129724bba6254559057f1463ecfc723ca6cd1a851b372f52ad0070b145fbb72c  templates/care/console_subscription.html
a85b68671f913826db93f05e828935f31c0db14f02ec2340e1f0791849887236  templates/care/detail.html
2ca064919c56e33b70391975e9a8bea30671c1309295f20e118fbd5526007127  templates/care/plans.html
d9c6b13af9472156306a2adbb287f54a0c95aa58205955fd45b58f7149929a16  templates/care/subscribe.html
9125a9e3f29193cb0bc757dbf01816c7a194461f1580a809e5fb1812a89e80c6  templates/core/emergency.html
282e88242b0aae38056af5fe4d7ff21629dcd6a5dac5c7f2d473b534aae961b3  templates/core/for_providers.html
f5d87c38597a1265b916ab51b1752cd9d0e77d7ab95d46061e474265018ddb77  templates/core/home.html
9b6be5faefaf3d7d2a84a06863d1d27e6dfbb746f58d66abefec26ca1a48ed3c  templates/core/how_it_works.html
094ea2a920a5f269c96fcbdde17d3e2688311423a416afe34cacfde4047bef0b  templates/core/policies.html
7db2752bf35b096cdf84bd21b58759ec443a90a65f534e30a6edf2c5bef30cb1  templates/emails/alert_update.txt
c5a136d096008853f7fdb38aae53df388ff19da44db5934340bf4203df19f2de  templates/emails/booking_confirmed.txt
7ed16c9f3388352d79f679ad0836be49563e8fe5acfcb9e3434936e50dae86d3  templates/emails/booking_requested.txt
0d952d750ce81e8324cd20f55fccdfa3cadda91fc9a928251c4b75e71e4ee28f  templates/emails/booking_update.txt
d37ed8e29969c2b2eaab664f949d4d25f1dc5ceacd59e806030477dd530af78f  templates/emails/care_activated.txt
0067042706231022111dc6a6aceccb1d8435600281c15acea9475c52edde60da  templates/emails/care_visit_report.txt
251d8e6adfa343c63b49d60da6a8dbd470f13a32c436f8ef06d6ddebd2bbe3e3  templates/emails/emergency_alert.txt
3d0058d234f394137ed136410533fadd8c00838822597cc6777a03824f9d588a  templates/emails/enquiry_reply.txt
6e9270b068544995a8a4c28c242c76be8b3e53091ac9855b02c11a52c979d1ea  templates/emails/provider_enquiry.txt
f7aed34193cd6ccd01bf7d310da4ada15f6788c150abb9a948f9f546c06d2991  templates/emails/provider_new_booking.txt
587b7ae2dcb4c7d42c216721c06400b5d38711bf3c81939b49ed8d0aaf736751  templates/includes/field.html
8adbcfe9d221909384d703428dc4e3acb253051b9e0890a26d62c1c462c19b7a  templates/payments/checkout_dummy.html
a1a98bf5174d19f14b7d9072531fbe25974ce62fce4fb43966d59d5754648d26  templates/payments/checkout_razorpay.html
0e2dd0184c7e2e7214e7f371d6eb9343cc38a858c47dcd0dd1a9ca437d63933a  templates/providers/_result.html
09000efb264f4737cc202eda315e39f5cddea906cdc7ef3ad72aacc850d217ea  templates/providers/dash/_base.html
5a962a00b69f242ae98ab34393edcf26c506fd4f02acec593a8ef43b61a0699b  templates/providers/dash/_booking_row.html
ce013677da1a421b1c372e315426ad830abcad8c0f1202db4efddad3d2e07d84  templates/providers/dash/booking.html
e242cab3bcc3cc6df5f39cfb6166c7888ace1f3a4152f69e3ae09d6d7b9b1ca6  templates/providers/dash/bookings.html
6a812c8525770e70963c36621df51308d7f8cdc019c315deb443706e3453cd9a  templates/providers/dash/enquiries.html
792ea9d23ee45b7f3fcacecefa914021ef5f8a8f1fbc041bde41e3b1264cf325  templates/providers/dash/home.html
d950bcba9ea0a6f337438a01b1ac307b44dfc391d5192b5be55db8982f1a4dbe  templates/providers/dash/payments.html
bd1f7ee9518c9396d9a45b70a6323b53938ed21893ac937d56fe54719da20bfc  templates/providers/dash/reviews.html
3eca5042e6b33963bf8063b99889f8cbbfb743497f45e2d06e4fb0b845636929  templates/providers/dash/services.html
d7ba129047375afadab985892fa555a17251f3859a20ed882f01ef3b24c23d9b  templates/providers/dash/setup.html
7d6eb10728cd611312b169f8e14af531f565cbc5e0b2934443a171d1fc7bf447  templates/providers/dash/slots.html
46b0a20839227dfce5ad87b0a593bdc5a222592ccba43a43dbb186d3145705f6  templates/providers/detail.html
d90d0c435050fac891407a2ae946e85a2f3e73a9fd634fcc0255003f0331bd22  templates/providers/search.html
9ed298c87d9c34dc4d21f31037d1be6af94ee2c58a5f92983d5255af24188d3f  static/css/site.css
0abe06c7d2c3729f812223ef80d9ade0124886b46f30fefce94d9c389e183e90  static/js/checkout.js
e72359ff5cc73271eefe9e9e8a5ed74c8910611da431c28c1e8d73625680d347  static/js/site.js
afaf234a98d7d1f51583a04fb1031e2144d41fc6d441d50b17c9abe5618a59e7  static/img/favicon.png
8014c97ae79e94f29a7bd02e1e75d6fd8f7ffbb380053577c3637d5bcb4536ad  static/img/logo-lockup.png
0e2774979ef19d8d1833545cf5eabfca28ee36e7982e191fb7e7938d7eb599e5  static/img/logo-mark.png
2ad060a4b4e9516dbce4883fe9d6518b254412753815f2ab06fbcf3c977a4d9f  static/img/hero-default.jpg
HA_EOF
}

write_all_files() {
  write_project_root
  write_config
  write_core
  write_accounts
  write_providers
  write_bookings
  write_payments
  write_care
  write_templates_accounts
  write_templates_base
  write_templates_bookings
  write_templates_care
  write_templates_core
  write_templates_emails
  write_templates_includes
  write_templates_payments
  write_templates_providers
  write_static_text
  write_static_images
  write_manifest
}

# =============================================================================
#  HELPERS
# =============================================================================
py_version_ok() { "$1" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)' 2>/dev/null; }
py_version() { "$1" -c 'import sys; print("%d.%d.%d" % sys.version_info[:3])'; }
find_python() {
  if [[ -n "$PYTHON_BIN" ]]; then
    command -v "$PYTHON_BIN" >/dev/null 2>&1 || [[ -x "$PYTHON_BIN" ]] || die "Python not found: $PYTHON_BIN"
    py_version_ok "$PYTHON_BIN" || die "$PYTHON_BIN is older than Python 3.8."
    return
  fi
  if [[ -n "${VIRTUAL_ENV:-}" && -x "$VIRTUAL_ENV/bin/python" ]] && py_version_ok "$VIRTUAL_ENV/bin/python"; then
    if venv_is_ours "$VIRTUAL_ENV"; then PYTHON_BIN="$VIRTUAL_ENV/bin/python"; return; fi
    # Another app's environment: use only its base interpreter, never install into it.
    PYTHON_BIN="$("$VIRTUAL_ENV/bin/python" -c 'import sys; print(getattr(sys, "_base_executable", "") or sys.executable)' 2>/dev/null || true)"
    if [[ -n "$PYTHON_BIN" && "$PYTHON_BIN" != "$VIRTUAL_ENV"/* ]] && py_version_ok "$PYTHON_BIN"; then return; fi
    PYTHON_BIN=""
  fi
  local c
  for c in python3.13 python3.12 python3.11 python3.10 python3.9 python3.8 python3 \
           /opt/alt/python313/bin/python3 /opt/alt/python312/bin/python3 /opt/alt/python311/bin/python3 \
           /opt/alt/python310/bin/python3 /opt/alt/python39/bin/python3 /opt/alt/python38/bin/python3; do
    if command -v "$c" >/dev/null 2>&1 && py_version_ok "$c"; then PYTHON_BIN="$(command -v "$c")"; return; fi
  done
  die "Python 3.8 or newer was not found. In cPanel, create a Python App first (Setup Python App) or pass --python."
}

VENV_PY=""
locate_venv_python() {
  # Prefer the environment Passenger uses (cPanel app virtualenv), then an active one, then the local venv.
  local cand rel="${APP_DIR#"$HOME"/}"
  cand="$(ls -d "$HOME/virtualenv/$rel"/*/bin/python 2>/dev/null | sort -V | tail -n1 || true)"
  if [[ -n "$cand" && -x "$cand" ]]; then VENV_PY="$cand"; return 0; fi
  if [[ -n "${VIRTUAL_ENV:-}" && -x "$VIRTUAL_ENV/bin/python" ]] && venv_is_ours "$VIRTUAL_ENV"; then VENV_PY="$VIRTUAL_ENV/bin/python"; return 0; fi
  if [[ -x "$APP_DIR/venv/bin/python" ]]; then VENV_PY="$APP_DIR/venv/bin/python"; return 0; fi
  return 1
}
manage() { (cd "$APP_DIR" && HA_DATA_DIR="$DATA_DIR" "$VENV_PY" manage.py "$@"); }

secure_permissions() {
  # Code: owner rw, group r, others nothing. Data: owner only.
  find "$APP_DIR" -path "$APP_DIR/venv" -prune -o -type d -exec chmod 750 {} +
  find "$APP_DIR" -path "$APP_DIR/venv" -prune -o -type f -exec chmod 640 {} +
  find "$DATA_DIR" -type d -exec chmod 700 {} +
  find "$DATA_DIR" -type f -exec chmod 600 {} +
}

# =============================================================================
#  VERIFICATION
# =============================================================================
VERIFY_FAIL=0; VERIFY_PASS=0; VERIFY_WARN=0
pass()  { ok "$*"; VERIFY_PASS=$((VERIFY_PASS + 1)); }
fail()  { log "  ${C_R}✘${C_0} $*"; VERIFY_FAIL=$((VERIFY_FAIL + 1)); }
vwarn() { warn "$*"; VERIFY_WARN=$((VERIFY_WARN + 1)); }
mode_of() { stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"; }

verify_install() {
  step "Verifying the installation"
  trap - ERR; set +e
  local f out rc

  log "  ${C_B}Files & data security${C_0}"
  for f in manage.py passenger_wsgi.py requirements.txt config/settings.py; do
    [[ -f "$APP_DIR/$f" ]] && pass "Code: $f" || fail "Missing $APP_DIR/$f"
  done
  if [[ -f "$DATA_DIR/.manifest.sha256" ]]; then
    out="$(cd "$APP_DIR" && sha256_check "$DATA_DIR/.manifest.sha256" 2>&1)"; rc=$?
    [[ $rc -eq 0 ]] && pass "All $(wc -l <"$DATA_DIR/.manifest.sha256") code files match the installed versions (no tampering)" \
                    || { fail "Code files changed since installation:"; log "$(head -n 20 <<<"$out")"; }
  else vwarn "No code manifest found (installed by an older installer)"; fi
  [[ -f "$ENV_FILE" ]] && pass ".env is in the private data folder ($ENV_FILE)" || fail "Missing $ENV_FILE"
  [[ ! -e "$APP_DIR/.env" ]] && pass "No .env inside the code folder" || fail "A .env file is inside the code folder — delete $APP_DIR/.env"
  [[ "$(mode_of "$DATA_DIR")" == "700" ]] && pass "Data folder is private (700)" || fail "Data folder mode is $(mode_of "$DATA_DIR") — run: chmod 700 $DATA_DIR"
  [[ -f "$ENV_FILE" && "$(mode_of "$ENV_FILE")" == "600" ]] && pass ".env is private (600)" || fail ".env mode is $(mode_of "$ENV_FILE" 2>/dev/null) — run: chmod 600 $ENV_FILE"
  out="$(find "$DATA_DIR" \( -type f -perm /077 \) -o \( -type d -perm /077 \) 2>/dev/null | head -n 5)"
  [[ -z "$out" ]] && pass "No data files are readable by other users" || fail "Data files readable by others:"$'\n'"$out"
  out="$(find "$APP_DIR" -path "$APP_DIR/venv" -prune -o -perm /007 -print 2>/dev/null | head -n 5)"
  [[ -z "$out" ]] && pass "Code is not readable by other server users" || vwarn "Some code files are world-accessible (run the installer again to fix): $(head -n1 <<<"$out")"
  if in_web_root "$APP_DIR" || in_web_root "$DATA_DIR"; then fail "Code or data is inside a web root (public_html) — reinstall with --base outside it"
  else pass "Code and data are outside the web root"; fi

  log "  ${C_B}Application${C_0}"
  if [[ -z "$VENV_PY" ]] && ! locate_venv_python; then fail "No Python environment found"; finish_verify; return; fi
  pass "Python environment: $VENV_PY ($(py_version "$VENV_PY"))"
  out="$(cd "$APP_DIR" && HA_DATA_DIR="$DATA_DIR" "$VENV_PY" -c 'import django, passenger_wsgi; assert callable(passenger_wsgi.application); print("Django", django.get_version())' 2>&1)"; rc=$?
  [[ $rc -eq 0 ]] && pass "cPanel entry point passenger_wsgi.py loads (${out##*$'\n'})" || { fail "passenger_wsgi.py failed to load"; log "$out"; }
  out="$(manage check 2>&1)"; rc=$?
  [[ $rc -eq 0 ]] && pass "Django system check" || { fail "Django system check"; log "$out"; }
  out="$(manage check --deploy --fail-level ERROR 2>&1)"; rc=$?
  echo "$out" >>"$LOG_FILE"
  if [[ $rc -ne 0 ]]; then fail "Security/deployment check reported errors:"; grep -E '^\?:|ha\.E|security\.E' <<<"$out" | head -n 10 | tee -a "$LOG_FILE" >&2
  else
    pass "Security/deployment check: no errors"
    grep -q 'ha.W010' <<<"$out" && vwarn "LIVE site accepts simulated payments (--allow-test-payments). Switch to Razorpay before real customers."
    grep -q 'security.W018' <<<"$out" && vwarn "DEBUG is on — fine for a local test, never on the live site"
    grep -q 'ha.W012' <<<"$out" && vwarn "Admin is at the default /admin/ — set ADMIN_URL in .env"
    grep -q 'ha.E010\|ha.W011' <<<"$out" && vwarn "Razorpay keys/webhook secret incomplete"
  fi
  out="$(manage shell -c "from django.db import connection; connection.ensure_connection(); print(connection.vendor, connection.settings_dict['NAME'])" 2>&1)"; rc=$?
  [[ $rc -eq 0 ]] && pass "Database connection (${out##*$'\n'})" || { fail "Database connection"; log "$out"; }
  out="$(manage migrate --check 2>&1)"; rc=$?
  [[ $rc -eq 0 ]] && pass "All database migrations applied" || { fail "Unapplied migrations — run the installer again"; log "$out"; }
  out="$(manage shell -c "from django.db import connection; print('ha_cache' in connection.introspection.table_names())" 2>&1)"
  [[ "${out##*$'\n'}" == "True" ]] && pass "Login-throttling cache table present" || fail "Cache table missing — run: manage.py createcachetable"
  out="$(manage shell -c "
from providers.models import Category; from care.models import CarePlan; from django.contrib.auth import get_user_model
print(Category.objects.count(), CarePlan.objects.count(), get_user_model().objects.filter(is_superuser=True).count())" 2>&1)"; rc=$?
  if [[ $rc -eq 0 ]]; then
    read -r n_cat n_plan n_admin <<<"${out##*$'\n'}"
    [[ "${n_cat:-0}" -gt 0 ]] && pass "$n_cat service categories loaded" || fail "No categories — run: manage.py seed_demo"
    [[ "${n_plan:-0}" -gt 0 ]] && pass "$n_plan Care for Parents plans loaded" || fail "No care plans — run: manage.py seed_demo"
    [[ "${n_admin:-0}" -gt 0 ]] && pass "$n_admin admin account(s)" || vwarn "No admin account yet — run: manage.py createsuperuser"
  else fail "Could not read data"; log "$out"; fi
  [[ -f "$APP_DIR/staticfiles/css/site.css" ]] && pass "Static files collected" || fail "Static files missing — run: manage.py collectstatic"

  if [[ $SKIP_TESTS -eq 0 ]]; then
    log "  … running the automated test suite (separate throwaway SQLite database)"
    out="$(cd "$APP_DIR" && HA_DATA_DIR="$DATA_DIR" DB_ENGINE=sqlite DEBUG=True SECURE_SSL_REDIRECT=False \
      PAYMENT_GATEWAY=dummy ALLOW_TEST_PAYMENTS=True ADMIN_URL=admin/ "$VENV_PY" manage.py test --noinput 2>&1)"; rc=$?
    echo "$out" >>"$LOG_FILE"
    local summary; summary="$(grep -E '^Ran [0-9]+ tests' <<<"$out" | head -n1)"
    [[ $rc -eq 0 ]] && pass "Test suite incl. security tests: ${summary:-passed}" || { fail "Test suite failed (${summary:-see log})"; tail -n 25 <<<"$out" | tee -a "$LOG_FILE" >&2; }
  else vwarn "Test suite skipped (--skip-tests)"; fi

  log "  … rendering pages through passenger_wsgi.py with the live settings"
  out="$(cd "$APP_DIR" && HA_DATA_DIR="$DATA_DIR" "$VENV_PY" - 2>&1 <<'PY'
import sys
import passenger_wsgi  # noqa: loads production settings exactly as Passenger does
from django.conf import settings
from django.test import Client
hosts = [h for h in settings.ALLOWED_HOSTS if h != "*" and not h.startswith(".")] or ["localhost"]
c = Client(HTTP_HOST=hosts[0])
checks = [("/", "Healthcare for You"), ("/search/", "Filters"), ("/care-for-parents/", "Care for your loved ones"),
          ("/emergency/", "108"), ("/login/", "Sign in"), ("/" + settings.ADMIN_URL + "login/", "Healthy Angel administration"),
          ("/static/css/site.css", "--navy"), ("/static/js/site.js", "data-autosubmit")]
bad = 0
for path, marker in checks:
    r = c.get(path, secure=True)
    body = b"".join(r.streaming_content) if getattr(r, "streaming", False) else r.content
    good = r.status_code == 200 and marker.encode() in body
    print(("OK  " if good else "BAD ") + "%s -> %s" % (path if "admin" not in path else "/<private admin>/login/", r.status_code))
    bad += 0 if good else 1
home = c.get("/", secure=True)
for header in ("Content-Security-Policy", "X-Frame-Options", "X-Content-Type-Options", "Referrer-Policy"):
    good = header in home
    print(("OK  " if good else "BAD ") + "header " + header)
    bad += 0 if good else 1
if not settings.DEBUG:
    good = "Strict-Transport-Security" in home and c.get("/").status_code == 301
    print(("OK  " if good else "BAD ") + "HTTPS redirect + HSTS")
    bad += 0 if good else 1
for leak in ("/.env", "/media/../healthyangel_data/.env", "/static/../.env", "/media/providers/../../.env"):
    r = c.get(leak, secure=True)
    good = r.status_code in (400, 404) and b"SECRET_KEY" not in r.content
    print(("OK  " if good else "BAD ") + "blocked " + leak + " -> %s" % r.status_code)
    bad += 0 if good else 1
sys.exit(1 if bad else 0)
PY
)"; rc=$?
  echo "$out" >>"$LOG_FILE"
  if [[ $rc -eq 0 ]]; then pass "Pages, security headers and secret-file probes OK ($(grep -c '^OK' <<<"$out") checks)"
  else fail "Page / header / probe checks failed:"; grep -E '^BAD|Error|Traceback' <<<"$out" | head -n 20 | tee -a "$LOG_FILE" >&2; fi

  local dom; dom="$(grep -E '^SITE_URL=' "$ENV_FILE" 2>/dev/null | cut -d= -f2- || true)"
  if [[ "$dom" == https://* ]] && command -v curl >/dev/null 2>&1; then
    local code; code="$(curl -sS -o /dev/null -m 20 -w '%{http_code}' "$dom/" 2>/dev/null || true)"; code="${code:0:3}"; [[ -n "$code" ]] || code=000
    if [[ "$code" == "200" ]]; then
      pass "Live site responds: $dom (HTTP 200)"
      code="$(curl -sS -o /dev/null -m 20 -w '%{http_code}' "$dom/.env" 2>/dev/null || true)"; code="${code:0:3}"
      [[ "$code" != "200" ]] && pass "Live probe: $dom/.env is not downloadable (HTTP $code)" || fail "Live probe: $dom/.env returned 200!"
    else vwarn "Live site $dom returned HTTP $code — normal until the cPanel Python App, DNS and SSL are set up"; fi
  fi
  finish_verify
}
finish_verify() {
  log ""
  log "  Verification: ${C_G}${VERIFY_PASS} passed${C_0}, ${C_Y}${VERIFY_WARN} warning(s)${C_0}, ${C_R}${VERIFY_FAIL} failed${C_0}"
  set -e
}

# =============================================================================
#  MODE: extract only
# =============================================================================
if [[ "$MODE" == "extract" ]]; then
  step "Writing $FILE_COUNT application files to $EXTRACT_DIR/healthyangel"
  STAGE="$EXTRACT_DIR/healthyangel"; mkdir -p "$STAGE"
  write_all_files
  (cd "$STAGE" && sha256_check .manifest.sha256) || die "Written files do not match the manifest."
  ok "Done — all files verified against the embedded SHA-256 manifest"
  exit 0
fi

# =============================================================================
#  MODE: verify
# =============================================================================
if [[ "$MODE" == "verify" ]]; then
  [[ -f "$APP_DIR/manage.py" ]] || die "No installation found in $APP_DIR (use --base)."
  verify_install
  log "  Log: $LOG_FILE"
  [[ $VERIFY_FAIL -eq 0 ]]; exit $?
fi

# =============================================================================
#  INSTALL
# =============================================================================
log "${C_B}$APP_NAME installer v$INSTALLER_VERSION${C_0}"
log "  Code:  $APP_DIR"
log "  Data:  $DATA_DIR   (private)"

step "1/10 Checking the server"
for t in awk sed grep find xargs base64 cat; do command -v "$t" >/dev/null || die "Required tool missing: $t"; done
command -v sha256sum >/dev/null || command -v shasum >/dev/null || die "Required tool missing: sha256sum"
ok "Required tools present"
mkdir -p "$BASE_DIR"
free_mb="$(df -Pm "$BASE_DIR" | awk 'NR==2 {print $4}')"
[[ "${free_mb:-0}" -ge 250 ]] && ok "Disk space: ${free_mb} MB free" || die "Need at least 250 MB free in $BASE_DIR (have ${free_mb} MB)."
in_web_root "$BASE_DIR" && die "$BASE_DIR is inside a web root (public_html). Secrets and patient data must not be there — use --base \$HOME."
ok "Install location is outside the web root"
if [[ -n "${VIRTUAL_ENV:-}" ]] && ! venv_is_ours "$VIRTUAL_ENV"; then
  warn "You are inside another app's Python environment ($VIRTUAL_ENV). It will be left untouched."
fi
[[ $EUID -eq 0 ]] && warn "Running as root. On cPanel, run as the cPanel account user so files are owned correctly."

if [[ $CPANEL_APP -eq 1 ]]; then
  step "2/10 Creating the cPanel Python App"
  command -v cloudlinux-selector >/dev/null || die "cloudlinux-selector not found. Create the app in cPanel → Setup Python App, then re-run without --cpanel-app."
  [[ -n "$DOMAIN" ]] || die "--cpanel-app needs --domain."
  [[ "$APP_DIR" == "$HOME"/* ]] || die "--cpanel-app needs --base inside your home folder."
  rel="${APP_DIR#"$HOME"/}"
  if [[ -z "$CPANEL_PY_VERSION" ]]; then
    CPANEL_PY_VERSION="$(cloudlinux-selector get --json --interpreter python 2>/dev/null | grep -oE '"version": *"3\.[0-9]+' | grep -oE '3\.[0-9]+' | sort -V | tail -n1 || true)"
    [[ -n "$CPANEL_PY_VERSION" ]] || CPANEL_PY_VERSION="3.11"
  fi
  mkdir -p "$APP_DIR"
  if run cloudlinux-selector create --json --interpreter python --version "$CPANEL_PY_VERSION" --app-root "$rel" \
        --domain "$DOMAIN" --app-uri / --app-mode production --startup-file passenger_wsgi.py --entry-point application; then
    ok "Python $CPANEL_PY_VERSION app created for https://$DOMAIN"
  else warn "cloudlinux-selector did not create the app (it may already exist). Continuing."; fi
  PYTHON_BIN="$(ls -d "$HOME/virtualenv/$rel/$CPANEL_PY_VERSION/bin/python" 2>/dev/null || true)"
  if [[ -x "$PYTHON_BIN" ]]; then VIRTUAL_ENV="$(dirname "$(dirname "$PYTHON_BIN")")"; export VIRTUAL_ENV; else PYTHON_BIN=""; fi
else
  step "2/10 cPanel Python App"
  ok "Skipped (use --cpanel-app, or create it in cPanel → Setup Python App)"
fi
find_python
ok "Using Python $(py_version "$PYTHON_BIN") at $PYTHON_BIN"

step "3/10 Private data folder"
UPGRADE=0; [[ -f "$APP_DIR/manage.py" ]] && UPGRADE=1
mkdir -p "$DATA_DIR"/{logs,media/providers,outbox,backups}
chmod 700 "$DATA_DIR" "$DATA_DIR"/{logs,media,outbox,backups}
# Defence in depth: if this folder is ever moved under a web root, Apache refuses to serve it.
cat > "$DATA_DIR/.htaccess" <<'HA_EOF'
# Healthy Angel private data — never serve over the web
Require all denied
Deny from all
HA_EOF
ok "Created $DATA_DIR (mode 700) with logs/, media/, outbox/, backups/"
# Migrate files from the earlier one-folder layout, if present.
if [[ -f "$APP_DIR/.env" && ! -f "$ENV_FILE" ]]; then mv "$APP_DIR/.env" "$ENV_FILE"; ok "Moved existing .env from the code folder into the data folder"; fi
if [[ -f "$APP_DIR/.env" ]]; then cp -p "$APP_DIR/.env" "$DATA_DIR/backups/old-code-folder.env.$(date +%s)"; rm -f "$APP_DIR/.env"; ok "Removed a stray .env from the code folder (copy kept in backups/)"; fi
if [[ -f "$APP_DIR/db.sqlite3" && ! -f "$DATA_DIR/db.sqlite3" ]]; then mv "$APP_DIR/db.sqlite3" "$DATA_DIR/db.sqlite3"; ok "Moved SQLite database into the data folder"; fi
if [[ -d "$APP_DIR/media" ]]; then cp -a "$APP_DIR/media/." "$DATA_DIR/media/" 2>/dev/null || true; fi

step "4/10 Writing the application files"
STAGE="$(mktemp -d "$BASE_DIR/.healthyangel-stage-XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
write_all_files
(cd "$STAGE" && sha256_check .manifest.sha256) || die "Embedded files failed their SHA-256 check — the installer is damaged or was modified."
ok "$FILE_COUNT files written and verified against the embedded SHA-256 manifest"
apply_hero_image
if [[ $UPGRADE -eq 1 ]]; then
  ts="$(date +%Y%m%d-%H%M%S)"
  run tar -czf "$DATA_DIR/backups/code-before-upgrade-$ts.tar.gz" -C "$APP_DIR" --exclude=./venv --exclude=./staticfiles --exclude='*/__pycache__' .
  [[ -f "$DATA_DIR/db.sqlite3" ]] && cp -p "$DATA_DIR/db.sqlite3" "$DATA_DIR/backups/db-$ts.sqlite3"
  ok "Existing installation backed up to $DATA_DIR/backups/ (code$([[ -f "$DATA_DIR/db.sqlite3" ]] && echo ' + SQLite database'))"
  # Replace the code cleanly (removes files deleted in this version) but keep the virtualenv.
  find "$APP_DIR" -mindepth 1 -maxdepth 1 ! -name venv ! -name tmp -exec rm -rf {} +
fi
mkdir -p "$APP_DIR"
mv "$STAGE/.manifest.sha256" "$DATA_DIR/.manifest.sha256"   # kept privately, used by --verify to detect tampering
cp -a "$STAGE/." "$APP_DIR/"
mkdir -p "$APP_DIR/tmp"
ok "Code installed in $APP_DIR$([[ $UPGRADE -eq 1 ]] && echo ' (upgrade — your data folder was untouched)')"

step "5/10 Python environment and dependencies"
VENV_PY=""
rel="${APP_DIR#"$HOME"/}"
cp_venv="$(ls -d "$HOME/virtualenv/$rel"/*/bin/python 2>/dev/null | sort -V | tail -n1 || true)"
if [[ -n "${VIRTUAL_ENV:-}" ]] && ! venv_is_ours "$VIRTUAL_ENV"; then
  warn "The active virtualenv belongs to another app ($VIRTUAL_ENV) — it is NOT used or changed."
fi
if [[ -n "${VIRTUAL_ENV:-}" ]] && venv_is_ours "$VIRTUAL_ENV" && [[ -x "$VIRTUAL_ENV/bin/python" ]]; then
  VENV_PY="$VIRTUAL_ENV/bin/python"; ok "Using this app's active virtualenv $VIRTUAL_ENV"
elif [[ -n "$cp_venv" ]]; then
  VENV_PY="$cp_venv"; ok "Using the cPanel app environment $(dirname "$(dirname "$VENV_PY")")"
else
  if [[ ! -x "$APP_DIR/venv/bin/python" ]]; then
    run "$PYTHON_BIN" -m venv "$APP_DIR/venv" || die "Could not create a virtualenv (python3-venv missing?). In cPanel, create a Python App and re-run from its environment."
  fi
  VENV_PY="$APP_DIR/venv/bin/python"; ok "Virtualenv at $APP_DIR/venv"
fi
run "$VENV_PY" -m pip install --upgrade pip || warn "Could not upgrade pip (continuing)"
log "  … installing packages (this can take a minute)"
run "$VENV_PY" -m pip install -r "$APP_DIR/requirements.txt" || die "pip install failed — see log."
ok "Installed Django $("$VENV_PY" -c 'import django; print(django.get_version())') and dependencies"

step "6/10 Configuration ($ENV_FILE)"
if [[ -f "$ENV_FILE" && $RECONFIGURE -eq 0 ]]; then
  ok "Keeping the existing configuration (use --reconfigure to rewrite it)"
  # Bring configurations from older versions up to the current security baseline.
  cp -p "$ENV_FILE" "$DATA_DIR/backups/env.before-upgrade.$(date +%s)"
  if ! grep -qE '^ADMIN_URL=' "$ENV_FILE"; then
    ADMIN_PATH="ha-admin-$("$VENV_PY" -c 'import secrets; print(secrets.token_hex(6))')/"
    printf '\n# Added by installer v%s: private admin address\nADMIN_URL=%s\n' "$INSTALLER_VERSION" "$ADMIN_PATH" >>"$ENV_FILE"
    ok "Security upgrade: admin moved from /admin/ to a private address /$ADMIN_PATH"
  fi
  if ! grep -qE '^ALLOW_TEST_PAYMENTS=' "$ENV_FILE"; then
    printf 'ALLOW_TEST_PAYMENTS=False\n' >>"$ENV_FILE"; ok "Security upgrade: simulated payments disabled on the live site"
  fi
  old_media="$(grep -E '^MEDIA_ROOT=' "$ENV_FILE" | tail -n1 | cut -d= -f2- || true)"
  if [[ -n "$old_media" ]] && in_web_root "$old_media"; then
    [[ -d "$old_media" ]] && cp -a "$old_media/." "$DATA_DIR/media/" 2>/dev/null || true
    sed -i.bak "s|^MEDIA_ROOT=.*|MEDIA_ROOT=$DATA_DIR/media|" "$ENV_FILE" && rm -f "$ENV_FILE.bak"
    warn "Security upgrade: uploads moved from the public folder $old_media to $DATA_DIR/media."
    warn "After checking the site, delete the old public copy: rm -rf '$old_media'"
  fi
  chmod 600 "$ENV_FILE"
else
  [[ -f "$ENV_FILE" ]] && { cp -p "$ENV_FILE" "$DATA_DIR/backups/env.$(date +%s)"; ok "Previous .env backed up in backups/"; }
  ask DOMAIN "Domain name for the site (leave empty for a local test install)" ""
  [[ "$DOMAIN" =~ ^[A-Za-z0-9.-]*$ ]] || die "Invalid domain: $DOMAIN"
  [[ -n "$DB_ENGINE" ]] || ask DB_ENGINE "Database engine: mysql or sqlite" "$([[ -n "$DOMAIN" ]] && echo mysql || echo sqlite)"
  case "$DB_ENGINE" in mysql|sqlite|postgres) ;; *) die "--db must be mysql, sqlite or postgres" ;; esac
  if [[ "$DB_ENGINE" != "sqlite" ]]; then
    [[ -n "$DB_PORT" ]] || DB_PORT="$([[ "$DB_ENGINE" == mysql ]] && echo 3306 || echo 5432)"
    acct="$(id -un 2>/dev/null || echo "${USER:-}")"
    if [[ "$DB_ENGINE" == mysql && -z "$DB_NAME" && "$CREATE_DB" != "0" ]]; then
      if command -v uapi >/dev/null 2>&1 || [[ -n "$HA_MYSQL_ADMIN_USER" ]] || [[ -f "$DATA_DIR/.db-credentials" ]]; then
        if [[ "$CREATE_DB" == "1" || -f "$DATA_DIR/.db-credentials" || $NONINTERACTIVE -eq 1 ]] \
           || confirm_default_yes "Create a new MySQL database and user for Healthy Angel automatically (recommended)?"; then
          if provision_mysql "$acct"; then
            [[ $DB_REUSED -eq 1 ]] || DB_CREATED=1
          else
            warn "Automatic database setup did not complete (see the message above). Please enter an existing database."
          fi
        fi
      elif [[ "$CREATE_DB" == "1" ]]; then
        warn "--create-db needs cPanel's 'uapi' tool, or --db-admin-user on a VPS; neither is available here. Please enter an existing database."
      fi
    fi
    [[ $NONINTERACTIVE -eq 0 && -n "$acct" && -z "$DB_NAME" ]] && log "  cPanel database names and users start with your account prefix, e.g. ${acct:0:8}_healthyangel"
    for attempt in 1 2 3 4 5; do
      ask_required DB_NAME "Database name (cPanel → MySQL Databases)" ""
      ask_required DB_USER "Database user" ""
      ask_required DB_PASSWORD "Database password" "" secret
      [[ -n "$DB_NAME" && -n "$DB_USER" && -n "$DB_PASSWORD" ]] || die "Database name, user and password are required (password via HA_DB_PASSWORD)."
      [[ "$DB_PASSWORD" != *$'\n'* ]] || die "Database password cannot contain a newline."
      if [[ -n "$acct" && "$acct" != root && "$DB_ENGINE" == mysql ]]; then
        [[ "$DB_NAME" == "${acct:0:8}_"* ]] || warn "Database name '$DB_NAME' has no '${acct:0:8}_' prefix — on cPanel it usually does."
        [[ "$DB_USER" == "${acct:0:8}_"* ]] || warn "Database user '$DB_USER' has no '${acct:0:8}_' prefix — on cPanel it usually does."
      fi
      [[ "$DB_ENGINE" == mysql ]] || break
      if dberr="$(db_login_test "$DB_NAME" "$DB_USER" "$DB_PASSWORD" "$DB_HOST" "$DB_PORT")"; then ok "Database login works ($DB_USER → $DB_NAME)"; break; fi
      warn "Could not log in to the database: ${dberr##*$'\n'}"
      [[ "$dberr" == *1044* ]] && warn "The user exists but has no access to '$DB_NAME': cPanel → MySQL Databases → Add User To Database → ALL PRIVILEGES."
      [[ "$dberr" == *1049* ]] && warn "Database '$DB_NAME' doesn't exist — create it in cPanel → MySQL Databases (note the prefix)."
      [[ "$dberr" == *1045* ]] && warn "Wrong user or password."
      [[ $NONINTERACTIVE -eq 1 || $attempt -eq 5 ]] && die "Database login failed. Fix it in cPanel → MySQL Databases and run the installer again."
      DB_NAME=""; DB_USER=""; DB_PASSWORD=""
      log "  Let's try again."
    done
  fi
  case "$GATEWAY" in dummy|razorpay) ;; *) die "--gateway must be dummy or razorpay" ;; esac
  SECRET="$("$VENV_PY" -c 'import secrets; print(secrets.token_urlsafe(64))')"
  ADMIN_PATH="ha-admin-$("$VENV_PY" -c 'import secrets; print(secrets.token_hex(6))')/"
  if [[ -n "$DOMAIN" ]]; then
    DEBUG_VAL=False; HOSTS="$DOMAIN,www.$DOMAIN"; ORIGINS="https://$DOMAIN,https://www.$DOMAIN"; SITE_URL="https://$DOMAIN"; SSL_REDIRECT=True
  else
    DEBUG_VAL=True; HOSTS="localhost,127.0.0.1"; ORIGINS=""; SITE_URL="http://localhost:8000"; SSL_REDIRECT=False
  fi
  ALLOW_TP=$([[ $ALLOW_TEST_PAYMENTS -eq 1 ]] && echo True || echo False)
  MAIL_DOMAIN="${DOMAIN:-localhost}"
  # Quote the DB password for python-dotenv (single quotes; escape any single quote).
  _p="${DB_PASSWORD//\\/\\\\}"; _p="${_p//\'/\\\'}"; DB_PASSWORD_Q="'$_p'"; unset _p
  ( umask 077
  cat > "$ENV_FILE" <<EOF
# Healthy Angel private configuration — written by installer v$INSTALLER_VERSION on $(date)
# Keep this file secret (mode 600). It is read only from this data folder.
DEBUG=$DEBUG_VAL
SECRET_KEY=$SECRET
ALLOWED_HOSTS=$HOSTS
CSRF_TRUSTED_ORIGINS=$ORIGINS
SITE_URL=$SITE_URL
ADMIN_URL=$ADMIN_PATH

SECURE_SSL_REDIRECT=$SSL_REDIRECT
SECURE_HSTS_SECONDS=2592000
SESSION_COOKIE_AGE=28800
LOGIN_MAX_FAILURES=5
LOGIN_LOCKOUT_MINUTES=15

DB_ENGINE=$DB_ENGINE
DB_NAME=$DB_NAME
DB_USER=$DB_USER
DB_PASSWORD=$DB_PASSWORD_Q
DB_HOST=$DB_HOST
DB_PORT=$DB_PORT

STATIC_ROOT=$APP_DIR/staticfiles
MEDIA_ROOT=$DATA_DIR/media

PAYMENT_GATEWAY=$GATEWAY
ALLOW_TEST_PAYMENTS=$ALLOW_TP
RAZORPAY_KEY_ID=
RAZORPAY_KEY_SECRET=
RAZORPAY_WEBHOOK_SECRET=

PLATFORM_FEE=25
PLATFORM_FEE_TAX_RATE=0.18
DEFAULT_COMMISSION_PERCENT=5
SLOT_HOLD_MINUTES=15

# Email: until SMTP is set up, the live site saves emails privately in $DATA_DIR/outbox
#EMAIL_BACKEND=django.core.mail.backends.smtp.EmailBackend
EMAIL_HOST=mail.$MAIL_DOMAIN
EMAIL_PORT=587
EMAIL_HOST_USER=no-reply@$MAIL_DOMAIN
EMAIL_HOST_PASSWORD=
EMAIL_USE_TLS=True
DEFAULT_FROM_EMAIL=Healthy Angel <no-reply@$MAIL_DOMAIN>
CARE_TEAM_EMAILS=

EMERGENCY_NUMBERS=108 (ambulance) or 112
EOF
  )
  chmod 600 "$ENV_FILE"
  unset DB_PASSWORD DB_PASSWORD_Q SECRET
  ok "Wrote $ENV_FILE (mode 600): new secret key, private admin address /$ADMIN_PATH"
  [[ "$DEBUG_VAL" == "True" ]] && warn "No domain given: DEBUG is on (local test install). Re-run with --domain … --reconfigure for the live site."
  [[ $ALLOW_TEST_PAYMENTS -eq 1 && -n "$DOMAIN" ]] && warn "Simulated payments are ENABLED on a live domain — staging only!"
fi
DB_ENGINE_ACTUAL="$(grep -E '^DB_ENGINE=' "$ENV_FILE" | cut -d= -f2- || echo sqlite)"
if [[ "$DB_ENGINE_ACTUAL" == "mysql" ]]; then
  run "$VENV_PY" -m pip install "cryptography>=3.4" && ok "MySQL 8 secure authentication support installed" \
    || warn "Could not install 'cryptography' — fine for MariaDB; MySQL 8 may need it."
elif [[ "$DB_ENGINE_ACTUAL" == "postgres" ]]; then
  run "$VENV_PY" -m pip install "psycopg2-binary>=2.9" || die "Could not install the PostgreSQL driver."
fi

step "7/10 Database"
out="$(manage shell -c "from django.db import connection; connection.ensure_connection(); print(connection.vendor)" 2>&1)" \
  || { echo "$out" >>"$LOG_FILE"; die "Cannot connect to the database. Run the installer again with --reconfigure to re-enter the database details (or edit $ENV_FILE)."; }
ok "Connected (${out##*$'\n'})"
run manage migrate --noinput || die "Migrations failed — see log."
run manage createcachetable || die "Could not create the cache table."
ok "Tables created / updated (including the login-throttling cache)"

step "8/10 Static files, catalogue data and admin account"
run manage collectstatic --noinput --clear || die "collectstatic failed — see log."
ok "Static files collected"
if [[ $SAMPLE -eq 1 ]]; then
  if [[ -n "$DEMO_PASSWORD" ]]; then run manage seed_demo --sample --demo-password "$DEMO_PASSWORD"; else run manage seed_demo --sample; fi
  ok "Categories, care plans and SAMPLE providers loaded (demo data — not for the live site)"
else
  run manage seed_demo; ok "Service categories and Care for Parents plans loaded"
fi
has_admin="$(manage shell -c "from django.contrib.auth import get_user_model as g; print(g().objects.filter(is_superuser=True).count())" 2>/dev/null | tail -n1 || true)"
if [[ "${has_admin:-0}" -gt 0 && -z "$ADMIN_EMAIL" ]]; then
  ok "Admin account already exists"
else
  ask ADMIN_EMAIL "Admin email (leave empty to skip)" ""
  if [[ -n "$ADMIN_EMAIL" ]]; then
    exists="$(HA_CHECK_USER="$ADMIN_EMAIL" manage shell -c "import os; from django.contrib.auth import get_user_model as g; print(g().objects.filter(username=os.environ['HA_CHECK_USER']).exists())" 2>/dev/null | tail -n1 || true)"
    if [[ "$exists" == "True" ]]; then ok "Admin $ADMIN_EMAIL already exists"
    else
      if [[ -z "$ADMIN_PASSWORD" && $NONINTERACTIVE -eq 0 ]]; then
        while :; do ask ADMIN_PASSWORD "Admin password (min 10 characters)" "" secret; p2=""; ask p2 "Repeat password" "" secret
          [[ "$ADMIN_PASSWORD" == "$p2" && ${#ADMIN_PASSWORD} -ge 10 ]] && break; warn "Passwords didn't match or too short."; ADMIN_PASSWORD=""; done
      fi
      [[ -n "$ADMIN_PASSWORD" ]] || die "Admin password required (HA_ADMIN_PASSWORD) — or omit --admin-email."
      [[ ${#ADMIN_PASSWORD} -ge 10 ]] || die "Admin password must be at least 10 characters."
      (cd "$APP_DIR" && HA_DATA_DIR="$DATA_DIR" DJANGO_SUPERUSER_USERNAME="$ADMIN_EMAIL" DJANGO_SUPERUSER_EMAIL="$ADMIN_EMAIL" \
        DJANGO_SUPERUSER_PASSWORD="$ADMIN_PASSWORD" "$VENV_PY" manage.py createsuperuser --noinput >>"$LOG_FILE" 2>&1) \
        || die "Could not create the admin account (password too common or similar to the email?) — see log."
      unset ADMIN_PASSWORD
      ok "Admin account $ADMIN_EMAIL created"
    fi
  else warn "No admin created. Later: cd $APP_DIR && HA_DATA_DIR=$DATA_DIR $VENV_PY manage.py createsuperuser"; fi
fi

step "9/10 Permissions and restart"
secure_permissions
ok "Code: folders 750 / files 640.  Data: folders 700 / files 600"
touch "$APP_DIR/tmp/restart.txt"
ok "Passenger restart requested"

step "10/10 Verification"
verify_install
final_log="$DATA_DIR/logs/install-$(date +%Y%m%d-%H%M%S).log"
cp "$LOG_FILE" "$final_log" && chmod 600 "$final_log" && rm -f "$LOG_FILE" && LOG_FILE="$final_log"

SITE_URL_NOW="$(grep -E '^SITE_URL=' "$ENV_FILE" | cut -d= -f2-)"
ADMIN_NOW="$(grep -E '^ADMIN_URL=' "$ENV_FILE" | cut -d= -f2-)"
log ""
log "${C_B}Next steps${C_0}"
if [[ $CPANEL_APP -eq 0 ]]; then
cat <<EOF | tee -a "$LOG_FILE" >&2
  1. cPanel → Setup Python App → Create Application (skip if it exists):
       Application root: ${APP_DIR#"$HOME"/}   URL: ${DOMAIN:-your domain}
       Startup file: passenger_wsgi.py           Entry point: application
     If cPanel creates a NEW virtualenv, paste its "source …/activate" command and run
       bash $(basename "$0") --base $BASE_DIR -y     (installs packages into it; data is kept)
EOF
fi
cat <<EOF | tee -a "$LOG_FILE" >&2
  2. SSL: cPanel → SSL/TLS Status → Run AutoSSL.
  3. Cron (cPanel → Cron Jobs, every 15 minutes):
       */15 * * * * cd $APP_DIR && HA_DATA_DIR=$DATA_DIR $VENV_PY manage.py send_reminders >> $DATA_DIR/logs/cron.log 2>&1
  4. Email: in $ENV_FILE uncomment the SMTP EMAIL_BACKEND line and set EMAIL_HOST_PASSWORD.
  5. Payments: add Razorpay keys + webhook secret in $ENV_FILE and set PAYMENT_GATEWAY=razorpay.
     Webhook URL: ${SITE_URL_NOW}/pay/webhook/razorpay/
  6. After editing .env:  touch $APP_DIR/tmp/restart.txt
  7. Check any time:      bash $(basename "$0") --verify --base $BASE_DIR

  Database: $(grep -E '^DB_NAME=' "$ENV_FILE" | cut -d= -f2-) (user $(grep -E '^DB_USER=' "$ENV_FILE" | cut -d= -f2-)$([[ $DB_CREATED -eq 1 ]] && echo ', created by this installer')$([[ $DB_REUSED -eq 1 ]] && echo ', reused from an earlier run'); password stored only in .env)
  Site:   ${SITE_URL_NOW}/
  Admin:  ${SITE_URL_NOW}/${ADMIN_NOW}   ← private address, don't share it
  Log:    $LOG_FILE
EOF
if [[ $VERIFY_FAIL -gt 0 ]]; then log "${C_R}Installation finished with $VERIFY_FAIL failed check(s) — see above.${C_0}"; exit 2; fi
log "${C_G}Installation complete.${C_0}"
exit 0
