#!/usr/bin/env bash
# shellcheck shell=bash
# remote-dev-kit shared library.
# Sourced by install.sh, uninstall.sh and bin/remote-dev. Never executed directly.

RDK_NAME="remote-dev-kit"
RDK_VERSION="1.3.0"
RDK_MARK="X-Managed-By=remote-dev-kit"   # written into every file we create, so we only ever touch our own files
RDK_EXT="ms-vscode-remote.remote-ssh"

_xdg_config="${XDG_CONFIG_HOME:-$HOME/.config}"
_xdg_data="${XDG_DATA_HOME:-$HOME/.local/share}"

RDK_CONFIG_DIR="$_xdg_config/$RDK_NAME"
RDK_SERVERS_DIR="$RDK_CONFIG_DIR/servers"        # one file per server: servers/<alias>.conf
RDK_DEFAULT_FILE="$RDK_CONFIG_DIR/default"        # name of the server used when nothing else decides
RDK_LEGACY_CONFIG="$RDK_CONFIG_DIR/config"        # 1.2 and earlier: the one and only server
# The file of the server in use. Set by select_server (or REMOTE_DEV_CONFIG = always this one file).
RDK_CONFIG="${REMOTE_DEV_CONFIG:-}"
RDK_SHARE="$_xdg_data/$RDK_NAME"
RDK_BIN_DIR="$HOME/.local/bin"
RDK_APPS_DIR="$_xdg_data/applications"
RDK_NAUTILUS_DIR="$_xdg_data/nautilus/scripts"
RDK_SYSTEMD_DIR="$_xdg_config/systemd/user"
RDK_SSH_DIR="$HOME/.ssh"
RDK_SSH_CONFIG="$RDK_SSH_DIR/config"

DRY_RUN="${DRY_RUN:-0}"
ASSUME_YES="${ASSUME_YES:-0}"

# ---------------------------------------------------------------- output ----
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    C_RED=$'\e[31m'; C_GRN=$'\e[32m'; C_YEL=$'\e[33m'; C_DIM=$'\e[2m'; C_BLD=$'\e[1m'; C_RST=$'\e[0m'
else
    C_RED=""; C_GRN=""; C_YEL=""; C_DIM=""; C_BLD=""; C_RST=""
fi

info() { printf '%s\n' "${C_DIM}•${C_RST} $*"; }
ok()   { printf '%s\n' "${C_GRN}✔${C_RST} $*"; }
warn() { printf '%s\n' "${C_YEL}⚠${C_RST} $*" >&2; }
fail() { printf '%s\n' "${C_RED}✖${C_RST} $*" >&2; }
step() { printf '\n%s\n' "${C_BLD}==> $*${C_RST}"; }

# Shows a desktop dialog when started from a launcher / Files (REMOTE_DEV_GUI=1).
gui_error() {
    [[ -n "${REMOTE_DEV_GUI:-}" ]] || return 0
    if command -v zenity >/dev/null 2>&1; then
        zenity --error --no-markup --title="Remote Dev" --text="$1" 2>/dev/null ||
            zenity --error --title="Remote Dev" --text="$1" 2>/dev/null || true
    elif command -v notify-send >/dev/null 2>&1; then
        notify-send "Remote Dev" "$1" || true
    fi
}

die() { fail "$*"; gui_error "$*"; exit 1; }

# Runs a state-changing command, or just prints it in dry-run mode.
run() {
    if [[ "$DRY_RUN" == 1 ]]; then
        printf '%s[dry-run]%s ' "$C_DIM" "$C_RST"
        printf '%q ' "$@"
        printf '\n'
        return 0
    fi
    "$@"
}

# write_file PATH MODE  (content on stdin) — atomic, honours dry-run.
write_file() {
    local path=$1 mode=$2 tmp
    if [[ "$DRY_RUN" == 1 ]]; then
        cat >/dev/null
        printf '%s[dry-run]%s write %s\n' "$C_DIM" "$C_RST" "$path"
        return 0
    fi
    mkdir -p -- "$(dirname -- "$path")"
    tmp=$(mktemp "$path.XXXXXX")
    cat >"$tmp"
    chmod "$mode" "$tmp"
    mv -f -- "$tmp" "$path"
}

# --------------------------------------------------------------- prompts ----
is_tty() { [[ -t 0 && -t 1 ]]; }

# ask VAR "Prompt" "default"
# If VAR is already set (even to ""), e.g. from a command-line flag, nothing is asked.
ask() {
    local var=$1 prompt=$2 def=${3-} reply
    [[ -z "${!var+x}" ]] || return 0
    if [[ "$ASSUME_YES" == 1 ]] || ! is_tty; then
        printf -v "$var" '%s' "$def"
        return 0
    fi
    read -r -p "$prompt${def:+ [$def]}: " reply || reply=""
    printf -v "$var" '%s' "${reply:-$def}"
}

# want FLAGVAR "Question?" [y|n]
# An explicit flag (FLAGVAR=1) always wins. --yes never implies "yes" to risky
# questions; they only happen with their own flag or an interactive answer.
want() {
    local flag=$1 q=$2 def=${3:-n} reply hint="y/N"
    [[ "${!flag:-0}" == 1 ]] && return 0
    [[ "$ASSUME_YES" == 1 ]] && return 1
    is_tty || return 1
    [[ $def == y ]] && hint="Y/n"
    while :; do
        read -r -p "$q [$hint] " reply || { [[ $def == y ]]; return; }   # end of input: take the default
        reply=${reply:-$def}
        case ${reply,,} in
            y | yes) return 0 ;;
            n | no)  return 1 ;;
        esac
        printf 'Please type y or n (check the keyboard language).\n' >&2
    done
}

# ---------------------------------------------------------------- config ----
RDK_CONFIG_KEYS=(SSH_HOST REMOTE_ROOT LOCAL_MOUNT PROJECT LABEL MOUNT_OPTIONS VSCODE_PROFILE)

reset_config() {
    SSH_HOST=""; REMOTE_ROOT=""; LOCAL_MOUNT=""; PROJECT=""; LABEL="Remote Dev"; MOUNT_OPTIONS=""; VSCODE_PROFILE=""
}

# read_config FILE [PREFIX] — parses KEY="value" lines. The file is never sourced, so it cannot run code.
read_config() {
    local file=$1 prefix=${2:-} line key val k
    while IFS= read -r line || [[ -n $line ]]; do
        line="${line#"${line%%[![:space:]]*}"}"
        [[ -z $line || $line == \#* ]] && continue
        [[ $line =~ ^([A-Z_]+)=(.*)$ ]] || continue
        key=${BASH_REMATCH[1]}
        val=${BASH_REMATCH[2]}
        if [[ $val == \"*\" ]]; then val=${val#\"}; val=${val%\"}
        elif [[ $val == \'*\' ]]; then val=${val#\'}; val=${val%\'}; fi
        for k in "${RDK_CONFIG_KEYS[@]}"; do
            if [[ $k == "$key" ]]; then
                val=${val/#\~/$HOME}
                val=${val//\$HOME/$HOME}
                printf -v "$prefix$key" '%s' "$val"
            fi
        done
    done <"$file"
}

validate_config() {
    local bad=0 v
    [[ $SSH_HOST =~ ^[A-Za-z0-9._@-]+$ ]] || { fail "SSH_HOST is empty or contains invalid characters (got '$SSH_HOST')"; bad=1; }
    [[ $REMOTE_ROOT == /* ]] || { fail "REMOTE_ROOT must be an absolute path (got '$REMOTE_ROOT')"; bad=1; }
    [[ $LOCAL_MOUNT == /* ]] || { fail "LOCAL_MOUNT must be an absolute path (got '$LOCAL_MOUNT')"; bad=1; }
    [[ $REMOTE_ROOT != *[[:space:]]* ]] || { fail "REMOTE_ROOT must not contain whitespace"; bad=1; }
    if [[ -n $PROJECT ]]; then
        [[ $PROJECT != /* ]] || { fail "PROJECT must be relative to REMOTE_ROOT (got '$PROJECT')"; bad=1; }
        [[ "/$PROJECT/" != */../* ]] || { fail "PROJECT must not contain '..'"; bad=1; }
    fi
    for v in "$REMOTE_ROOT" "$LOCAL_MOUNT" "$PROJECT" "$LABEL" "$MOUNT_OPTIONS" "$VSCODE_PROFILE"; do
        case $v in
            *'"'* | *'`'* | *'$'* | *'\'* | *$'\n'*)
                fail "Values must not contain quotes, backticks, '\$', backslashes or newlines: $v"
                bad=1 ;;
        esac
    done
    return "$bad"
}

load_config() {
    select_server "$PWD"
    [[ -f $RDK_CONFIG ]] || die "No configuration found at $RDK_CONFIG — run ./install.sh first."
    reset_config
    read_config "$RDK_CONFIG"
    validate_config || die "Invalid configuration in $RDK_CONFIG"
    LOCAL_MOUNT=$(realpath -m -s -- "$LOCAL_MOUNT")
    RDK_MOUNT_UNIT=$(mount_unit_name)
}

# --------------------------------------------------------------- servers ----
# Every server has its own file in servers/, its own mount point, login service and launchers.
# Which one a command uses: --server NAME, else the server whose mount holds the folder you are in
# (or the folder you pass), else the default server.

# server_id NAME — the server name (SSH alias) in a form that is safe in file and unit names.
server_id() { printf '%s' "${1//[^A-Za-z0-9._-]/_}"; }

server_conf_path() { printf '%s/%s.conf' "$RDK_SERVERS_DIR" "$(server_id "$1")"; }

# server_launcher NAME terminal|code — the application-menu entry of that server.
server_launcher() { printf '%s/remote-dev-%s-%s.desktop' "$RDK_APPS_DIR" "$(server_id "$1")" "$2"; }

# The login-mount unit of the loaded server (the 1.2 single-server file keeps its old unit name).
mount_unit_name() {
    if [[ $RDK_CONFIG == "$RDK_LEGACY_CONFIG" ]]; then printf 'remote-dev-mount.service'
    else printf 'remote-dev-mount-%s.service' "$(server_id "$SSH_HOST")"; fi
}

# server_files — the config file of every server, one per line.
server_files() {
    if [[ -n ${REMOTE_DEV_CONFIG:-} ]]; then
        [[ ! -f $REMOTE_DEV_CONFIG ]] || printf '%s\n' "$REMOTE_DEV_CONFIG"
        return 0
    fi
    local f found=0
    for f in "$RDK_SERVERS_DIR"/*.conf; do
        [[ -f $f ]] || continue
        printf '%s\n' "$f"
        found=1
    done
    # Not migrated yet (set up with 1.2 or earlier): the old single file is the one server.
    if ((!found)) && [[ -f $RDK_LEGACY_CONFIG ]]; then printf '%s\n' "$RDK_LEGACY_CONFIG"; fi
    return 0
}

# server_field FILE KEY — one value from a server file, without touching the loaded config.
server_field() {
    local _SF_SSH_HOST="" _SF_REMOTE_ROOT="" _SF_LOCAL_MOUNT="" _SF_PROJECT="" _SF_LABEL="" _SF_MOUNT_OPTIONS="" _SF_VSCODE_PROFILE=""
    read_config "$1" _SF_
    local v="_SF_$2"
    printf '%s' "${!v-}"
}

server_names_csv() {
    local f out=""
    while IFS= read -r f; do out+="${out:+, }$(server_field "$f" SSH_HOST)"; done < <(server_files)
    printf '%s' "$out"
}

# default_server_file — the default server's file: the one named in $RDK_DEFAULT_FILE, or the only one.
default_server_file() {
    local id f all=()
    if [[ -z ${REMOTE_DEV_CONFIG:-} && -f $RDK_DEFAULT_FILE ]]; then
        id=$(head -n1 -- "$RDK_DEFAULT_FILE" 2>/dev/null || true)
        f="$RDK_SERVERS_DIR/$id.conf"
        if [[ -n $id && -f $f ]]; then printf '%s\n' "$f"; return 0; fi
    fi
    mapfile -t all < <(server_files)
    if ((${#all[@]} == 1)); then printf '%s\n' "${all[0]}"; return 0; fi
    return 1
}

# set_default_server NAME
set_default_server() { printf '%s\n' "$(server_id "$1")" | write_file "$RDK_DEFAULT_FILE" 644; }

# find_server NAME — the file of the server with that alias (exact), or a unique case-insensitive alias/label match.
find_server() {
    local want=$1 f n l hits=()
    while IFS= read -r f; do
        n=$(server_field "$f" SSH_HOST)
        if [[ $n == "$want" ]]; then printf '%s\n' "$f"; return 0; fi
        l=$(server_field "$f" LABEL)
        if [[ ${n,,} == "${want,,}" || ${l,,} == "${want,,}" ]]; then hits+=("$f"); fi
    done < <(server_files)
    if ((${#hits[@]} == 1)); then printf '%s\n' "${hits[0]}"; return 0; fi
    return 1
}

# server_for_path PATH — the file of the server whose mount point holds PATH (the deepest one wins).
# Only the PARENT of each mount point is resolved, so a dead mount of another server cannot hang this.
server_for_path() {
    local lex real f m mr c best="" bestlen=-1
    lex=$(realpath -m -s -- "$1")
    real=$(realpath -m -- "$1" 2>/dev/null || printf '%s' "$lex")
    while IFS= read -r f; do
        m=$(server_field "$f" LOCAL_MOUNT)
        [[ -n $m ]] || continue
        m=$(realpath -m -s -- "$m")
        mr="$(realpath -m -- "$(dirname -- "$m")")/$(basename -- "$m")"
        for c in "$m" "$mr"; do
            if [[ $lex == "$c" || $lex == "$c"/* || $real == "$c" || $real == "$c"/* ]] && ((${#c} > bestlen)); then
                best=$f
                bestlen=${#c}
            fi
        done
    done < <(server_files)
    [[ -z $best ]] || printf '%s\n' "$best"
}

RDK_SELECTED=0
RDK_SERVER_WANT="${REMOTE_DEV_SERVER:-}"
RDK_MOUNT_UNIT="remote-dev-mount.service"

# select_server [HINT_PATH] — points RDK_CONFIG at the server to use (once per run):
# --server / REMOTE_DEV_SERVER, else REMOTE_DEV_CONFIG, else the server whose mount holds HINT_PATH, else the default.
select_server() {
    ((RDK_SELECTED)) && return 0
    local f="" names
    if [[ -n $RDK_SERVER_WANT ]]; then
        f=$(find_server "$RDK_SERVER_WANT") ||
            die "No server called '$RDK_SERVER_WANT'. Servers: $(server_names_csv)$([[ -n $(server_files) ]] || printf 'none'). Add one with: ./install.sh"
    elif [[ -n ${REMOTE_DEV_CONFIG:-} ]]; then
        f=$REMOTE_DEV_CONFIG
    else
        [[ -z ${1:-} ]] || f=$(server_for_path "$1")
        [[ -n $f ]] || f=$(default_server_file) || f=""
    fi
    if [[ -z $f ]]; then
        names=$(server_names_csv)
        [[ -n $names ]] || die "No configuration found in $RDK_CONFIG_DIR — run ./install.sh first."
        die "Several servers are set up ($names) and none is the default. Run this inside one of their folders, pick one with: remote-dev --server NAME …, or set a default: remote-dev default NAME"
    fi
    RDK_CONFIG=$f
    RDK_SELECTED=1
}

# ----------------------------------------------------------------- mount ----
MNT_SOURCE=""
MNT_FSTYPE=""

# mount_info — fills MNT_SOURCE / MNT_FSTYPE from the kernel's view of LOCAL_MOUNT.
mount_info() {
    MNT_SOURCE=""; MNT_FSTYPE=""
    local m out
    for m in "$(realpath -m -- "$LOCAL_MOUNT")" "$LOCAL_MOUNT"; do
        out=$(findmnt -rn -M "$m" -o SOURCE,FSTYPE 2>/dev/null) || continue
        [[ -n $out ]] || continue
        read -r MNT_SOURCE MNT_FSTYPE <<<"$out"
        return 0
    done
    return 1
}

is_mounted() { mount_info && [[ $MNT_FSTYPE == fuse.sshfs ]]; }

# A dead sshfs endpoint ("Transport endpoint is not connected") makes stat fail or hang.
mount_healthy() { timeout 5 stat -- "$LOCAL_MOUNT" >/dev/null 2>&1; }

# fuse_umount [z]  — "z" = lazy unmount (needed for stale mounts)
fuse_umount() {
    local lazy=${1:-} fm
    fm=$(command -v fusermount3 || command -v fusermount || true)
    [[ -n $fm ]] || die "fusermount not found — install it with: sudo apt install fuse3"
    run "$fm" "-u$lazy" "$LOCAL_MOUNT"
}

# ------------------------------------------- mount again at every login ----
# A sshfs mount is gone after a restart. This systemd USER service puts it back at login (and retries
# until the network and the server answer), so the folder and its Files entry are there again.
# (RDK_MOUNT_UNIT is per server: remote-dev-mount-<alias>.service, set by load_config.)

autostart_unit_text() {
    cat <<EOF
# $RDK_MARK
[Unit]
Description=$RDK_NAME: sshfs mount of $SSH_HOST
After=network-online.target
Wants=network-online.target
StartLimitIntervalSec=0

[Service]
Type=simple
Environment="REMOTE_DEV_CONFIG=$RDK_CONFIG"
ExecStart=$RDK_BIN_DIR/remote-dev mount --foreground
ExecStop=$RDK_BIN_DIR/remote-dev umount
TimeoutStopSec=10
Restart=on-failure
RestartSec=10

[Install]
WantedBy=default.target
EOF
}

autostart_available() { command -v systemctl >/dev/null 2>&1; }
autostart_enabled()   { autostart_available && systemctl --user is-enabled "$RDK_MOUNT_UNIT" >/dev/null 2>&1; }

# autostart_on — writes the unit (never over a file that is not ours) and enables + starts it
autostart_on() {
    local unit="$RDK_SYSTEMD_DIR/$RDK_MOUNT_UNIT"
    autostart_available || { warn "systemd is not available, so the folder cannot be mounted automatically at login."; return 1; }
    if [[ -e $unit ]] && ! is_managed "$unit"; then
        warn "Kept $unit (not created by $RDK_NAME) — not enabling the login mount."
        return 1
    fi
    autostart_unit_text | write_file "$unit" 644
    run systemctl --user daemon-reload
    run systemctl --user enable --now "$RDK_MOUNT_UNIT"
}

autostart_off() {
    local unit="$RDK_SYSTEMD_DIR/$RDK_MOUNT_UNIT"
    autostart_available && run systemctl --user disable --now "$RDK_MOUNT_UNIT" 2>/dev/null || true
    if [[ -f $unit ]] && is_managed "$unit"; then
        run rm -f -- "$unit"
        autostart_available && run systemctl --user daemon-reload 2>/dev/null || true
    fi
}

# ------------------------------------------------- local → remote mapping ----
R_HOST=""
R_PATH=""
R_ERR=""

# resolve_local PATH — maps a path under the sshfs mount to R_HOST / R_PATH.
# The host and remote root come from the live mount, so the answer is always what you see in Files.
resolve_local() {
    local cand mnt kind found=0
    for kind in lexical real; do
        if [[ $kind == lexical ]]; then
            cand=$(realpath -m -s -- "$1"); mnt=$LOCAL_MOUNT
        else
            cand=$(realpath -m -- "$1");    mnt=$(realpath -m -- "$LOCAL_MOUNT")
        fi
        if [[ $cand == "$mnt" || $cand == "$mnt"/* ]]; then found=1; break; fi
    done
    if ((!found)); then
        local all f
        all=$(while IFS= read -r f; do realpath -m -s -- "$(server_field "$f" LOCAL_MOUNT)"; done < <(server_files) | paste -sd, - | sed 's/,/, /g')
        if [[ -z $RDK_SERVER_WANT && $all == *,* ]]; then R_ERR="'$1' is outside the mount points of your servers ($all)"
        else R_ERR="'$1' is outside the mount point $LOCAL_MOUNT"; fi
        return 1
    fi
    if ! is_mounted; then
        local mcmd="remote-dev mount" df=""
        if (($(server_files | wc -l) > 1)); then
            df=$(default_server_file 2>/dev/null) || df=""
            [[ $RDK_CONFIG == "$df" ]] || mcmd="remote-dev --server $SSH_HOST mount"
        fi
        R_ERR="$LOCAL_MOUNT is not mounted — run: $mcmd"
        return 1
    fi
    if [[ $MNT_SOURCE != *:/* ]]; then R_ERR="Cannot read the remote path from the mount source '$MNT_SOURCE'"; return 1; fi
    local root=${MNT_SOURCE#*:}
    R_HOST=${MNT_SOURCE%%:*}
    root=${root%/}
    R_PATH="$root${cand#"$mnt"}"
    [[ -n $R_PATH ]] || R_PATH=/
}

# resolve_default — the configured default project (works even when nothing is mounted).
resolve_default() {
    R_HOST=$SSH_HOST
    R_PATH="${REMOTE_ROOT%/}${PROJECT:+/$PROJECT}"
    [[ -n $R_PATH ]] || R_PATH=/
}

# url_decode "%2Fhome%2Fme%20x" → "/home/me x"
url_decode() {
    local s=${1//\\/\\\\}
    printf '%b' "${s//%/\\x}"
}

# ------------------------------------------------------------ ssh config ----
ssh_config_has_host() {
    [[ -f $RDK_SSH_CONFIG ]] || return 1
    awk -v a="$1" 'tolower($1)=="host"{for(i=2;i<=NF;i++) if($i==a) f=1} END{exit (f ? 0 : 1)}' "$RDK_SSH_CONFIG"
}

ssh_config_hosts() {
    [[ -f $RDK_SSH_CONFIG ]] || return 0
    awk 'tolower($1)=="host"{for(i=2;i<=NF;i++) if($i !~ /[*?!]/) print $i}' "$RDK_SSH_CONFIG"
}

ssh_config_backup() {
    [[ -f $RDK_SSH_CONFIG ]] || return 0
    local b
    b="$RDK_SSH_CONFIG.bak-$RDK_NAME-$(date +%Y%m%d-%H%M%S)"
    run cp -p -- "$RDK_SSH_CONFIG" "$b"
    [[ "$DRY_RUN" == 1 ]] || info "Backed up $RDK_SSH_CONFIG → $b"
}

# ssh_config_add_block ALIAS HOSTNAME USER PORT KEY
ssh_config_add_block() {
    local alias=$1 hostname=$2 user=$3 port=$4 key=$5 tmp
    key=${key/#"$HOME"/\~}
    if [[ "$DRY_RUN" == 1 ]]; then
        printf '%s[dry-run]%s append Host %s (%s@%s:%s) to %s\n' "$C_DIM" "$C_RST" "$alias" "$user" "$hostname" "$port" "$RDK_SSH_CONFIG"
        return 0
    fi
    mkdir -p -m 700 -- "$RDK_SSH_DIR"
    ssh_config_backup
    tmp=$(mktemp "$RDK_SSH_CONFIG.XXXXXX")
    {
        if [[ -f $RDK_SSH_CONFIG ]]; then cat -- "$RDK_SSH_CONFIG"; fi
        printf '\n# >>> %s: %s >>>\n' "$RDK_NAME" "$alias"
        printf 'Host %s\n' "$alias"
        printf '    HostName %s\n' "$hostname"
        printf '    User %s\n' "$user"
        printf '    Port %s\n' "$port"
        printf '    IdentityFile %s\n' "$key"
        printf '    IdentitiesOnly yes\n'
        printf '    ServerAliveInterval 30\n'
        printf '    ServerAliveCountMax 3\n'
        printf '# <<< %s: %s <<<\n' "$RDK_NAME" "$alias"
    } >"$tmp"
    chmod 600 "$tmp"
    mv -f -- "$tmp" "$RDK_SSH_CONFIG"
    ok "Added Host '$alias' to $RDK_SSH_CONFIG"
}

# ------------------------------------------------ ssh connection sharing ----
# Every new SSH connection costs ~10 round trips (TCP, key exchange, auth, channel, pty…). On a link
# with a high round-trip time that is several seconds EACH, however fast the bandwidth is, and the
# kit, VS Code Remote-SSH and the terminal open many of them. ControlMaster keeps ONE connection
# open and lets every later ssh reuse it: the first costs the handshake, the rest cost one round trip.
RDK_MUX_DIR="$RDK_SSH_DIR/cm"

# 0 when `ssh HOST` will share/reuse a connection (whoever configured it).
ssh_mux_active() {
    ssh -G "$1" 2>/dev/null | awk '
        $1=="controlmaster"{m=$2}
        $1=="controlpath"{p=$2}
        END{exit ((m=="auto"||m=="true"||m=="autoask"||m=="ask") && p!="" && p!="none") ? 0 : 1}'
}

# 0 when the block written by `ssh_config_add_mux` is present for this alias.
ssh_mux_managed() {
    [[ -f $RDK_SSH_CONFIG ]] && grep -qxF "# >>> $RDK_NAME: $1 speed >>>" "$RDK_SSH_CONFIG"
}

# Appends a second, marked `Host ALIAS` block holding only the sharing options. ssh keeps the FIRST value
# it finds for every option, so this merges with the user's own block for the same alias without editing it.
ssh_config_add_mux() {
    local alias=$1 tmp cpath
    cpath="${RDK_MUX_DIR/#"$HOME"/\~}/%C"
    if [[ "$DRY_RUN" == 1 ]]; then
        printf '%s[dry-run]%s append SSH connection sharing for Host %s to %s\n' "$C_DIM" "$C_RST" "$alias" "$RDK_SSH_CONFIG"
        return 0
    fi
    mkdir -p -- "$RDK_SSH_DIR" "$RDK_MUX_DIR"
    chmod 700 -- "$RDK_SSH_DIR" "$RDK_MUX_DIR"
    ssh_config_backup
    tmp=$(mktemp "$RDK_SSH_CONFIG.XXXXXX")
    {
        if [[ -f $RDK_SSH_CONFIG ]]; then cat -- "$RDK_SSH_CONFIG"; fi
        printf '\n# >>> %s: %s speed >>>\n' "$RDK_NAME" "$alias"
        printf 'Host %s\n' "$alias"
        printf '    ControlMaster auto\n'
        printf '    ControlPath %s\n' "$cpath"
        printf '    ControlPersist 10m\n'
        printf '# <<< %s: %s speed <<<\n' "$RDK_NAME" "$alias"
    } >"$tmp"
    chmod 600 "$tmp"
    mv -f -- "$tmp" "$RDK_SSH_CONFIG"
    ok "SSH connection sharing enabled for '$alias' (one handshake, then every command reuses it)"
}

# Removes only the sharing block of this alias.
ssh_config_remove_mux() {
    local alias=$1 tmp
    ssh_mux_managed "$alias" || return 0
    if [[ "$DRY_RUN" == 1 ]]; then
        printf '%s[dry-run]%s remove SSH connection sharing for Host %s from %s\n' "$C_DIM" "$C_RST" "$alias" "$RDK_SSH_CONFIG"
        return 0
    fi
    ssh_config_backup
    tmp=$(mktemp "$RDK_SSH_CONFIG.XXXXXX")
    # Also drops the one blank line the add step put in front of the block, so on/off cycles leave no trace.
    awk -v s="# >>> $RDK_NAME: $alias speed >>>" -v e="# <<< $RDK_NAME: $alias speed <<<" '
        skip { if (index($0, e) == 1) skip = 0; next }
        index($0, s) == 1 { skip = 1; held = 0; next }
        held { print ""; held = 0 }
        $0 == "" { held = 1; next }
        { print }
        END { if (held) print "" }' "$RDK_SSH_CONFIG" >"$tmp"
    chmod 600 "$tmp"
    mv -f -- "$tmp" "$RDK_SSH_CONFIG"
    ok "SSH connection sharing removed for '$alias'"
}

# Removes every block the installer wrote (and only those).
ssh_config_remove_blocks() {
    [[ -f $RDK_SSH_CONFIG ]] || return 0
    grep -q "^# >>> $RDK_NAME" "$RDK_SSH_CONFIG" || return 0
    if [[ "$DRY_RUN" == 1 ]]; then
        printf '%s[dry-run]%s remove %s blocks from %s\n' "$C_DIM" "$C_RST" "$RDK_NAME" "$RDK_SSH_CONFIG"
        return 0
    fi
    ssh_config_backup
    local tmp
    tmp=$(mktemp "$RDK_SSH_CONFIG.XXXXXX")
    awk -v s="# >>> $RDK_NAME" -v e="# <<< $RDK_NAME" \
        'index($0,s)==1{skip=1} !skip{print} index($0,e)==1{skip=0}' "$RDK_SSH_CONFIG" >"$tmp"
    chmod 600 "$tmp"
    mv -f -- "$tmp" "$RDK_SSH_CONFIG"
    ok "Removed $RDK_NAME blocks from $RDK_SSH_CONFIG"
}

# ------------------------------------------------- server-side permissions ----
# These scripts run ON THE SERVER as root (through the user's own `sudo`, which asks for the user's
# password in the user's terminal — the kit never sees it). They are kept here, as data, so they
# can be tested locally.

# grant: $1=owner(spec) $2=dir $3=recursive(0|1) $4=state dir $5=the normal user
# Saves a manifest of the CURRENT numeric owners first, so `access revoke` can restore them exactly.
IFS= read -r -d '' ACCESS_GRANT_SCRIPT <<'EOS' || true
set -eu
owner=$1; dir=$2; rec=$3; state=$4; me=$5
umask 077
mkdir -p "$state"
m="$state/access-$(date +%Y%m%d-%H%M%S).tsv"
if [ "$rec" = 1 ]; then
    find "$dir" -xdev -printf '%U:%G\t%p\0' >"$m"
else
    find "$dir" -maxdepth 0 -printf '%U:%G\t%p\0' >"$m"
fi
chown -R "$me" "${state%/*}" 2>/dev/null || true
if [ "$rec" = 1 ]; then
    chown -R -h "$owner" -- "$dir"
else
    chown -h "$owner" -- "$dir"
fi
printf 'MANIFEST=%s\n' "$m"
EOS

# revoke: $1=manifest file. Restores the owners recorded by grant (NUL-separated "uid:gid<TAB>path").
IFS= read -r -d '' ACCESS_REVOKE_SCRIPT <<'EOS' || true
set -eu
m=$1
[ -r "$m" ] || { echo "manifest not readable: $m" >&2; exit 2; }
n=0
while IFS=$'\t' read -r -d '' own path; do
    [ -n "$path" ] || continue
    if chown -h "$own" -- "$path" 2>/dev/null; then n=$((n + 1)); else echo "skipped: $path" >&2; fi
done <"$m"
printf 'RESTORED=%s\n' "$n"
EOS

# sudo_ssh_cmd SCRIPT ARGS... — prints the command string to hand to `ssh -tt HOST`: it runs SCRIPT as root
# with `sudo bash -c`. The script travels base64-encoded, so no quoting can break it.
sudo_ssh_cmd() {
    local script=$1 b64 cmd a
    shift
    b64=$(printf '%s' "$script" | base64 -w0)
    printf -v cmd 'sudo bash -c "$(printf %%s %s | base64 -d)" _' "$b64"
    for a in "$@"; do printf -v cmd '%s %q' "$cmd" "$a"; done
    printf '%s' "$cmd"
}

# Directories whose ownership must never be changed by this tool.
access_denied_path() {
    case $1 in
        / | /bin | /boot | /dev | /etc | /home | /lib | /lib32 | /lib64 | /opt | /proc | /root | /run | /sbin | /snap | /sys | /tmp | /usr | /var) return 0 ;;
    esac
    return 1
}

A_PATH=""; A_OWNER=""; A_MODE=""; A_WRITABLE=""; A_USER=""; A_GROUP=""; A_SUDO=""; A_ISDIR=""; A_HOME=""; A_ERR=""

# access_probe HOST DIR — read-only look at DIR on the server. Returns 3 if it does not exist,
# 4 if the answer cannot be understood, the ssh exit code otherwise.
access_probe() {
    local host=$1 dir=$2 probe qdir out rc=0 L=()
    printf -v qdir '%q' "$dir"
    probe='# remote-dev-access-probe
p=$(realpath -e -- __DIR__ 2>/dev/null) || { echo MISSING; exit 3; }
printf "%s\n" "$p" "$(stat -c %U:%G "$p")" "$(stat -c %A "$p")"
if [ -w "$p" ]; then echo yes; else echo no; fi
id -un; id -gn
if sudo -n true 2>/dev/null; then echo passwordless; elif id -nG | tr " " "\n" | grep -qxE "sudo|wheel|admin"; then echo password; else echo no; fi
if [ -d "$p" ]; then echo yes; else echo no; fi
printf "%s\n" "$HOME"'
    probe=${probe//__DIR__/$qdir}
    out=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$host" "$probe" 2>&1) || rc=$?
    if ((rc != 0)); then A_ERR=$out; return "$rc"; fi
    mapfile -t L <<<"$out"
    ((${#L[@]} >= 9)) || { A_ERR="unexpected answer from the server: $out"; return 4; }
    A_PATH=${L[0]}; A_OWNER=${L[1]}; A_MODE=${L[2]}; A_WRITABLE=${L[3]}; A_USER=${L[4]}
    A_GROUP=${L[5]}; A_SUDO=${L[6]}; A_ISDIR=${L[7]}; A_HOME=${L[8]}
}

# ------------------------------------------------------ server memory: swap ----
# A small server with no swap answers memory pressure by SIGKILLing a process — in practice one of the
# VS Code windows ("the first window died when I opened a second project"). A swap file turns that
# into "slower" instead of "killed". Everything here is opt-in and undoable.
# The two scripts run ON THE SERVER as root via the user's own sudo (same mechanism as `access`).
# RDK_FSTAB / RDK_PROC_SWAPS exist only so the tests can run the scripts against fake files.

# add: $1=size in MB  $2=absolute path of the swap file
IFS= read -r -d '' SWAP_ADD_SCRIPT <<'EOS' || true
set -eu
size=$1; path=$2
fstab=${RDK_FSTAB:-/etc/fstab}; swaps=${RDK_PROC_SWAPS:-/proc/swaps}
case $path in /*) ;; *) echo "the swap file path must be absolute" >&2; exit 2 ;; esac
if awk -v p="$path" '$1==p{f=1} END{exit !f}' "$swaps"; then echo "ALREADY_ACTIVE=$path"; exit 0; fi
if [ -e "$path" ]; then echo "$path already exists and is not active swap: refusing to overwrite it" >&2; exit 3; fi
free=$(df -Pm "$(dirname "$path")" | awk 'NR==2{print $4}')
if [ "${free:-0}" -lt $((size + 2048)) ]; then
    echo "not enough free disk in $(dirname "$path"): ${free:-0} MB free, need $size MB plus a 2048 MB safety margin" >&2; exit 4
fi
trap 'rc=$?; if [ $rc -ne 0 ]; then rm -f -- "$path"; fi' EXIT
umask 077
make_swap() {   # every step must succeed, or the whole attempt fails (this runs in an "||" list, where set -e is off)
    rm -f -- "$path"
    if [ "$1" = fast ]; then fallocate -l "${size}M" "$path" || return 1
    else dd if=/dev/zero of="$path" bs=1M count="$size" status=none || return 1; fi
    chmod 600 "$path" && mkswap "$path" >/dev/null && swapon "$path"
}
make_swap fast 2>/dev/null || make_swap slow
if ! grep -qsE "^[[:space:]]*$path[[:space:]]" "$fstab"; then
    cp -p "$fstab" "$fstab.remote-dev-kit.bak"
    printf '%s none swap sw 0 0 # remote-dev-kit\n' "$path" >>"$fstab"
fi
printf 'SWAP=%s\n' "$path"
EOS

# remove: $1=path. Only touches a swap file this tool created (its marked line in fstab).
IFS= read -r -d '' SWAP_REMOVE_SCRIPT <<'EOS' || true
set -eu
path=$1
fstab=${RDK_FSTAB:-/etc/fstab}; swaps=${RDK_PROC_SWAPS:-/proc/swaps}
line="$path none swap sw 0 0 # remote-dev-kit"
grep -qxF "$line" "$fstab" || { echo "$path was not created by remote-dev-kit (no marked line in $fstab): refusing to remove it" >&2; exit 3; }
if awk -v p="$path" '$1==p{f=1} END{exit !f}' "$swaps"; then swapoff "$path"; fi
rm -f -- "$path"
cp -p "$fstab" "$fstab.remote-dev-kit.bak"
grep -vxF "$line" "$fstab" >"$fstab.remote-dev-kit.new" || true
cat "$fstab.remote-dev-kit.new" >"$fstab"
rm -f -- "$fstab.remote-dev-kit.new"
printf 'REMOVED=%s\n' "$path"
EOS

# read-only look at the server's memory and swap: $1=swap file path. Prints one value per line.
IFS= read -r -d '' SWAP_PROBE_SCRIPT <<'EOS' || true
p=$1
m() { awk -v k="$1:" '$1==k{print int($2/1024)}' /proc/meminfo; }
m MemTotal; m MemAvailable; m SwapTotal
if sudo -n true 2>/dev/null; then echo passwordless; elif id -nG | tr " " "\n" | grep -qxE "sudo|wheel|admin"; then echo password; else echo no; fi
d=$(df -Pm "$(dirname "$p")" 2>/dev/null | awk 'NR==2{print $4}'); echo "${d:-0}"
if awk -v p="$p" '$1==p{f=1} END{exit !f}' /proc/swaps; then echo active; elif [ -e "$p" ]; then echo file; else echo absent; fi
n=$(grep -cF '# remote-dev-kit' /etc/fstab 2>/dev/null) || n=0; echo "${n:-0}"
id -un
printf '%s\n' "$HOME"
awk 'NR>1{printf "%s%s", s, $1; s=","} END{print ""}' /proc/swaps
EOS

# swap_size_mb "4G" → "4096" on stdout; fails when invalid or outside 256 MB .. 64 GB.
swap_size_mb() {
    local s=${1,,} n mb
    [[ $s =~ ^([0-9]+)(m|mb|g|gb)?$ ]] || return 1
    n=${BASH_REMATCH[1]}
    case ${BASH_REMATCH[2]} in m | mb) mb=$((10#$n)) ;; *) mb=$((10#$n * 1024)) ;; esac
    ((mb >= 256 && mb <= 65536)) || return 1
    printf '%d' "$mb"
}

S_TOTAL=""; S_AVAIL=""; S_SWAP=""; S_SUDO=""; S_DISK=""; S_PATHSTATE=""; S_MARKED=""; S_USER=""; S_HOME=""; S_ACTIVE=""; S_ERR=""

# swap_probe HOST PATH — fills S_*; returns the ssh exit code, or 4 for an answer it cannot understand.
swap_probe() {
    local host=$1 path=$2 cmd out rc=0 L=() b64
    b64=$(printf '%s' "$SWAP_PROBE_SCRIPT" | base64 -w0)
    printf -v cmd 'bash -c "$(printf %%s %s | base64 -d)" _ %q # remote-dev-swap-probe' "$b64" "$path"
    out=$(ssh -o BatchMode=yes -o ConnectTimeout=20 "$host" "$cmd" 2>&1) || rc=$?
    if ((rc != 0)); then S_ERR=$out; return "$rc"; fi
    mapfile -t L <<<"$out"
    ((${#L[@]} >= 9)) || { S_ERR="unexpected answer from the server: $out"; return 4; }
    [[ ${L[0]} =~ ^[0-9]+$ && ${L[1]} =~ ^[0-9]+$ && ${L[2]} =~ ^[0-9]+$ ]] || { S_ERR="unexpected answer from the server: $out"; return 4; }
    S_TOTAL=${L[0]}; S_AVAIL=${L[1]}; S_SWAP=${L[2]}; S_SUDO=${L[3]}; S_DISK=${L[4]}
    S_PATHSTATE=${L[5]}; S_MARKED=${L[6]}; S_USER=${L[7]}; S_HOME=${L[8]}; S_ACTIVE=${L[9]:-}
}

# is_managed FILE — true if the file carries our marker.
is_managed() { [[ -f $1 ]] && grep -qF -- "$RDK_MARK" "$1" 2>/dev/null; }

# ------------------------------------------------------------- VS Code ----
RDK_GUARD_ID="remote-dev-kit.remote-dev-guard"
REAL_CODE=""

# find_real_code — sets REAL_CODE to the first `code` in PATH that is not our own wrapper.
find_real_code() {
    REAL_CODE=""
    local cand
    while IFS= read -r cand; do
        if [[ "$(head -c2 -- "$cand" 2>/dev/null)" == '#!' ]] && grep -qF -- "$RDK_MARK" "$cand" 2>/dev/null; then
            continue
        fi
        REAL_CODE=$cand
        return 0
    done < <(type -P -a code 2>/dev/null)
    return 1
}

# vscode_profiles — names of the VS Code profiles that exist (needs python3; prints nothing without it).
vscode_profiles() {
    local f="${XDG_CONFIG_HOME:-$HOME/.config}/Code/User/globalStorage/storage.json"
    { [[ -f $f ]] && command -v python3 >/dev/null 2>&1; } || return 0
    python3 -I - "$f" <<'PY' 2>/dev/null || true
import json, sys
for p in json.load(open(sys.argv[1])).get("userDataProfiles", []):
    print(p.get("name", ""))
PY
}

# profile_label NAME — human wording for messages ("" = the default profile).
profile_label() { if [[ -n $1 ]]; then printf "profile '%s'" "$1"; else printf 'default profile'; fi; }

# vscode_profile_exists NAME — needs REAL_CODE. `code --profile` refuses profiles that do not exist.
vscode_profile_exists() { "$REAL_CODE" --list-extensions --profile "$1" >/dev/null 2>&1; }

# build_guard_vsix SRC_DIR OUT.vsix — packages the guard extension. A .vsix is just a zip,
# so no Node tooling is needed (uses `zip`, or python3 as a fallback).
build_guard_vsix() {
    local src=$1 out=$2 tmp version
    version=$(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' "$src/package.json" | head -n1)
    [[ -n $version ]] || return 1
    tmp=$(mktemp -d)
    mkdir -p "$tmp/extension"
    cp -- "$src/package.json" "$src/extension.js" "$tmp/extension/"
    cat >"$tmp/[Content_Types].xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension=".json" ContentType="application/json"/><Default Extension=".vsixmanifest" ContentType="text/xml"/><Default Extension=".js" ContentType="application/javascript"/></Types>
XML
    cat >"$tmp/extension.vsixmanifest" <<XML
<?xml version="1.0" encoding="utf-8"?>
<PackageManifest Version="2.0.0" xmlns="http://schemas.microsoft.com/developer/vsx-schema/2011" xmlns:d="http://schemas.microsoft.com/developer/vsx-schema-design/2011">
  <Metadata>
    <Identity Language="en-US" Id="remote-dev-guard" Version="$version" Publisher="remote-dev-kit"/>
    <DisplayName>Remote Dev Guard</DisplayName>
    <Description xml:space="preserve">Reopens folders that live on your remote server through Remote-SSH.</Description>
    <Categories>Other</Categories>
    <GalleryFlags>Public</GalleryFlags>
    <Properties>
      <Property Id="Microsoft.VisualStudio.Code.Engine" Value="^1.80.0"/>
      <Property Id="Microsoft.VisualStudio.Code.ExtensionKind" Value="ui"/>
    </Properties>
  </Metadata>
  <Installation><InstallationTarget Id="Microsoft.VisualStudio.Code"/></Installation>
  <Dependencies/>
  <Assets><Asset Type="Microsoft.VisualStudio.Code.Manifest" Path="extension/package.json" Addressable="true"/></Assets>
</PackageManifest>
XML
    rm -f -- "$out"
    if command -v zip >/dev/null 2>&1; then
        (cd "$tmp" && zip -qr "$out" .) || { rm -rf -- "$tmp"; return 1; }
    elif command -v python3 >/dev/null 2>&1; then
        python3 -I - "$tmp" "$out" <<'PY' || { rm -rf -- "$tmp"; return 1; }
import os, sys, zipfile
root, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for d, _, files in os.walk(root):
        for f in files:
            full = os.path.join(d, f)
            z.write(full, os.path.relpath(full, root))
PY
    else
        rm -rf -- "$tmp"
        return 1
    fi
    rm -rf -- "$tmp"
}
