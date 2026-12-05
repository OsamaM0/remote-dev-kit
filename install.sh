#!/usr/bin/env bash
# remote-dev-kit installer.
# Turns this machine into a front-end for a remote dev server: SSH alias, sshfs mount,
# VS Code Remote-SSH, terminal launcher and Files (Nautilus) right-click actions.
# Safe to re-run. Use --dry-run first if you want to see everything it would do.
set -euo pipefail

SRC_DIR=$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd)
# shellcheck source=lib/common.sh
source "$SRC_DIR/lib/common.sh"

INSTALL_DEPS=0 NO_VSCODE=0 NO_MOUNT=0 AUTOSTART=0 MIGRATE=0 FORCE=0 SETUP_KEY=0 NO_SHIM=0 NO_GUARD=0 GRANT_ACCESS=0 NO_MUX=0 ADD_SWAP=0 SWAP_SIZE=4G NO_AUTOSTART=0
# Option variables are deliberately left UNSET until a flag or a prompt sets them (see ask()):
#   SSH_HOST SSH_HOSTNAME SSH_USER SSH_PORT SSH_KEY REMOTE_ROOT LOCAL_MOUNT PROJECT LABEL MOUNT_OPTIONS

usage() {
    cat <<'EOF'
remote-dev-kit installer

Usage: ./install.sh [options]        (run with no options for an interactive wizard)

Connection
  --host ALIAS          SSH host alias to use: an existing ~/.ssh/config entry, or the one to create
  --hostname ADDR       create the alias, pointing at ADDR (IP or DNS name)
  --user NAME           remote user for the new alias
  --port N              SSH port for the new alias            (default 22)
  --key PATH            private key for the new alias         (default ~/.ssh/id_ed25519)
  --setup-key           create the key if missing and copy it to the server (asks for the password once)

Layout
  --remote-root DIR     remote folder to expose locally       (default: the remote $HOME)
  --local-mount DIR     local mount point                     (default: ~/ plus the alias in capitals, e.g. ~/MY-SERVER)
  --project PATH        default project, relative to the remote folder (opened by the launchers)
  --label TEXT          name used in launcher titles          (default: the alias in capitals)
  --mount-options OPTS  extra sshfs -o options
  --vscode-profile NAME VS Code profile to use for remote windows and for the guard (must already exist;
                        default: VS Code's default profile)

Behaviour
  --install-deps        apt-get install missing packages (openssh-client, sshfs, fuse3, zenity)
  --no-vscode           don't install the VS Code "Remote - SSH" extension
  --no-code-shim        don't install the `code` wrapper (see docs/GUIDE.md: keeping terminals on the server)
  --no-guard            don't install the Remote Dev Guard VS Code extension
  --add-swap            if the server is short of memory and has no swap, add a swap file there without
                        asking (uses sudo THERE, so it asks for the server password in your terminal).
                        Without this flag the installer asks, when it is needed. Undo: remote-dev swap remove
  --swap-size SIZE      size of that swap file, e.g. 2G or 4096M (default 4G)
  --no-multiplex        don't turn on SSH connection sharing (ControlMaster) for the host. It is on by
                        default: one handshake, then every command reuses it. See: remote-dev speed
  --no-mount           don't mount now
  --autostart           mount at every login (systemd user service). This is the default: without it the folder
                        is empty after a restart. Manage later with: remote-dev autostart on|off|status
  --no-autostart        mount once now only (the folder is empty again after a restart until: remote-dev mount)
  --grant-access        if the SSH user cannot write in the remote folder ("Permission denied" when creating
                        folders in the mount), make that folder theirs on the server. Uses sudo THERE, so it
                        asks for the server password in your terminal. Undo: remote-dev access revoke
  --migrate             move files from the earlier manual setup out of the way (kept in a backup folder)
  --force               replace unmanaged files that have the same name as ours (they are backed up)
  --dry-run             print what would happen, change nothing
  -y, --yes             never prompt; use flags and defaults
  -h, --help            this text

Examples:
  ./install.sh                                         # interactive wizard (best for a new server)
  ./install.sh --host my-server --hostname 203.0.113.10 --user ubuntu --setup-key \
               --remote-root /srv --project apps/myapp --label "My Server"
EOF
}

# ------------------------------------------------------------- arguments ----
while (($#)); do
    case $1 in
        --host)          SSH_HOST=${2:?--host needs a value};            shift 2 ;;
        --hostname)      SSH_HOSTNAME=${2:?--hostname needs a value};    shift 2 ;;
        --user)          SSH_USER=${2:?--user needs a value};            shift 2 ;;
        --port)          SSH_PORT=${2:?--port needs a value};            shift 2 ;;
        --key)           SSH_KEY=${2:?--key needs a value};              shift 2 ;;
        --setup-key)     SETUP_KEY=1;      shift ;;
        --remote-root)   REMOTE_ROOT=${2:?--remote-root needs a value}; shift 2 ;;
        --local-mount)   LOCAL_MOUNT=${2:?--local-mount needs a value};  shift 2 ;;
        --project)       PROJECT=${2-};                                  shift 2 ;;
        --label)         LABEL=${2:?--label needs a value};              shift 2 ;;
        --mount-options) MOUNT_OPTIONS=${2-};                            shift 2 ;;
        --vscode-profile) VSCODE_PROFILE=${2-};                          shift 2 ;;
        --install-deps)  INSTALL_DEPS=1;   shift ;;
        --no-vscode)     NO_VSCODE=1;      shift ;;
        --no-code-shim)  NO_SHIM=1;        shift ;;
        --no-guard)      NO_GUARD=1;       shift ;;
        --no-multiplex)  NO_MUX=1;         shift ;;
        --add-swap)      ADD_SWAP=1;       shift ;;
        --swap-size)     SWAP_SIZE=${2-};  shift 2 ;;
        --no-mount)      NO_MOUNT=1;       shift ;;
        --autostart)     AUTOSTART=1;      shift ;;
        --no-autostart)  NO_AUTOSTART=1;   shift ;;
        --grant-access)  GRANT_ACCESS=1;   shift ;;
        --migrate)       MIGRATE=1;        shift ;;
        --force)         FORCE=1;          shift ;;
        --dry-run)       DRY_RUN=1;        shift ;;
        -y | --yes)      ASSUME_YES=1;     shift ;;
        -h | --help)     usage; exit 0 ;;
        *)               die "Unknown option: $1 (try --help)" ;;
    esac
done

REMOTE_HOME=""
LEGACY_BACKUP=""

# Earlier manual setup (from the original how-to) — recognised by content, never by name alone.
is_legacy() { [[ -f $1 ]] && grep -qE 'nautilus-contabo-open|contabo-odoo-terminal|Odoo custom-addons|DEV-SERVER/odoo/custom-addons' -- "$1" 2>/dev/null; }

backup_legacy() {
    : "${LEGACY_BACKUP:=$RDK_SHARE/backup-$(date +%Y%m%d-%H%M%S)}"
    run mkdir -p -- "$LEGACY_BACKUP"
    run mv -f -- "$1" "$LEGACY_BACKUP/$(basename -- "$1")"
    info "Moved $1 → $LEGACY_BACKUP/"
}

# claim PATH — may we write PATH? (absent, ours, legacy + --migrate, or --force)
claim() {
    local p=$1
    [[ -e $p || -L $p ]] || return 0
    if [[ -L $p && "$(readlink -f -- "$p")" == "$RDK_SHARE"/* ]]; then return 0; fi
    if is_managed "$p"; then return 0; fi
    if [[ $MIGRATE == 1 ]] && is_legacy "$p"; then backup_legacy "$p"; return 0; fi
    if [[ $FORCE == 1 ]]; then backup_legacy "$p"; return 0; fi
    warn "Skipping $p — it exists and is not managed by $RDK_NAME (use --migrate for the old manual setup, or --force)."
    return 1
}

ssh_ok() {
    ssh -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new "$SSH_HOST" true >/dev/null 2>&1
}

# ----------------------------------------------------------------- steps ----
step_deps() {
    step "1/9  Checking dependencies"
    local pkgs=() fm
    command -v ssh >/dev/null 2>&1 || pkgs+=(openssh-client)
    command -v sshfs >/dev/null 2>&1 || pkgs+=(sshfs)
    fm=$(command -v fusermount3 || command -v fusermount || true)
    [[ -n $fm ]] || pkgs+=(fuse3)
    command -v zenity >/dev/null 2>&1 || pkgs+=(zenity)
    if ((${#pkgs[@]})); then
        warn "Missing packages: ${pkgs[*]}"
        if want INSTALL_DEPS "Install them now with sudo apt-get?" y; then
            command -v apt-get >/dev/null 2>&1 || die "apt-get not found — install manually: ${pkgs[*]}"
            run sudo apt-get install -y "${pkgs[@]}"
        else
            info "Install later with: sudo apt install ${pkgs[*]}"
        fi
    fi
    if [[ $DRY_RUN != 1 ]]; then
        command -v ssh >/dev/null 2>&1 || die "ssh is required."
        if [[ $NO_MOUNT != 1 ]]; then
            command -v sshfs >/dev/null 2>&1 || die "sshfs is required (sudo apt install sshfs) — or re-run with --no-mount."
        fi
    fi
    if command -v code >/dev/null 2>&1; then ok "VS Code found"; else warn "VS Code ('code') not found — install it from https://code.visualstudio.com, then re-run."; fi
    ok "Dependency check done"
}

step_ssh() {
    step "2/9  SSH connection"
    if [[ -z "${SSH_HOST+x}" ]]; then
        local hosts
        hosts=$(ssh_config_hosts | awk '!seen[$0]++' | paste -sd' ' - || true)
        [[ -z $hosts ]] || info "Hosts already in ~/.ssh/config: $hosts"
        [[ -z ${DEF_SSH_HOST:-} ]] || info "This machine is currently set up for '$DEF_SSH_HOST'. Type that alias to update it, or a different one to switch to another server."
    fi
    # Interactive: no default, so Enter can never silently pick the previous server.
    local def_host=${DEF_SSH_HOST:-}
    if [[ $ASSUME_YES != 1 ]] && is_tty; then def_host=""; fi
    ask SSH_HOST "SSH host alias" "$def_host"
    [[ -n $SSH_HOST ]] || die "No SSH host given (use --host ALIAS)."
    [[ $SSH_HOST =~ ^[A-Za-z0-9._@-]+$ ]] || die "Invalid host alias: $SSH_HOST"

    local created=0
    if ssh_config_has_host "$SSH_HOST"; then
        ok "Using the existing ~/.ssh/config entry '$SSH_HOST'"
        [[ -z "${SSH_HOSTNAME:-}" ]] || warn "--hostname ignored: '$SSH_HOST' already exists in ~/.ssh/config"
    else
        info "'$SSH_HOST' is not in ~/.ssh/config — creating it."
        ask SSH_HOSTNAME "Server address (IP or DNS name)" ""
        ask SSH_USER "Remote user" "${USER:-}"
        ask SSH_PORT "SSH port" "22"
        ask SSH_KEY "Private key" "$HOME/.ssh/id_ed25519"
        [[ -n $SSH_HOSTNAME && -n $SSH_USER ]] || die "A new alias needs --hostname and --user."
        [[ $SSH_PORT =~ ^[0-9]+$ ]] || die "Invalid port: $SSH_PORT"
        [[ $SSH_HOSTNAME =~ ^[A-Za-z0-9.:_-]+$ && $SSH_USER =~ ^[A-Za-z0-9._-]+$ ]] || die "Invalid characters in --hostname or --user."
        SSH_KEY=${SSH_KEY/#\~/$HOME}
        ssh_config_add_block "$SSH_HOST" "$SSH_HOSTNAME" "$SSH_USER" "$SSH_PORT" "$SSH_KEY"
        created=1
    fi

    if [[ $DRY_RUN == 1 && $created == 1 ]]; then
        warn "[dry-run] alias not created, so the connection test is skipped"
        return 0
    fi

    if ssh_ok; then
        ok "Key-based SSH to '$SSH_HOST' works"
    else
        : "${SSH_KEY:=$HOME/.ssh/id_ed25519}"
        if want SETUP_KEY "Key-based SSH to '$SSH_HOST' failed. Create a key and copy it to the server now?" y; then
            if [[ ! -f $SSH_KEY ]]; then run ssh-keygen -t ed25519 -f "$SSH_KEY" -C "$RDK_NAME@$(hostname)"; fi
            run ssh-copy-id -i "$SSH_KEY.pub" "$SSH_HOST"
        fi
        if [[ $DRY_RUN != 1 ]]; then
            ssh_ok || die "Cannot reach '$SSH_HOST' with a key. Check: ssh $SSH_HOST   (use --setup-key to install a key; 'ssh-add' if the key has a passphrase)"
            ok "Key-based SSH to '$SSH_HOST' works"
        fi
    fi
    if [[ $NO_MUX == 1 ]]; then
        info "Skipped SSH connection sharing (--no-multiplex)"
    elif ssh_mux_active "$SSH_HOST"; then
        ok "SSH connection sharing is already on for '$SSH_HOST'"
    else
        info "Every new SSH connection costs several round trips; on a high-latency link that is seconds each, whatever the bandwidth."
        ssh_config_add_mux "$SSH_HOST"
    fi
    REMOTE_HOME=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$SSH_HOST" 'printf %s "$HOME"' 2>/dev/null || true)
}

step_layout() {
    step "3/9  Layout"
    # Saved answers belong to the server they were given for. A different server starts from generic
    # defaults, named after its alias, so nothing from the previous server leaks into it.
    local up=${SSH_HOST^^}
    if [[ -n ${DEF_SSH_HOST:-} && $DEF_SSH_HOST != "$SSH_HOST" ]]; then
        warn "Switching from '$DEF_SSH_HOST' to '$SSH_HOST': the application-menu launchers and the default project now use the new server (remote-dev manages one server at a time). The old SSH alias is untouched."
        if [[ -n ${DEF_LOCAL_MOUNT:-} ]] && findmnt -rn -M "$DEF_LOCAL_MOUNT" >/dev/null 2>&1; then
            info "The old mount ${DEF_LOCAL_MOUNT} is still mounted; remove it with: fusermount3 -u ${DEF_LOCAL_MOUNT}"
        fi
        unset DEF_REMOTE_ROOT DEF_LOCAL_MOUNT DEF_PROJECT DEF_LABEL DEF_MOUNT_OPTIONS
    fi
    ask REMOTE_ROOT "Remote folder to expose locally" "${DEF_REMOTE_ROOT:-${REMOTE_HOME:-/home/${SSH_USER:-user}}}"
    ask LOCAL_MOUNT "Local mount point" "${DEF_LOCAL_MOUNT:-$HOME/$up}"
    ask PROJECT "Default project, relative to the remote folder (empty = the folder itself)" "${DEF_PROJECT:-}"
    ask LABEL "Name used in launcher titles" "${DEF_LABEL:-$up}"
    ask MOUNT_OPTIONS "Extra sshfs options (optional)" "${DEF_MOUNT_OPTIONS:-}"
    if [[ -z "${VSCODE_PROFILE+x}" ]]; then
        local profs
        profs=$(vscode_profiles | paste -sd, - || true)
        [[ -z $profs ]] || info "VS Code profiles found: $profs  — remote windows and the guard must use the profile that holds your extensions"
    fi
    ask VSCODE_PROFILE "VS Code profile to use (empty = default profile)" "${DEF_VSCODE_PROFILE:-}"

    LOCAL_MOUNT=${LOCAL_MOUNT/#\~/$HOME}
    LOCAL_MOUNT=$(realpath -m -s -- "$LOCAL_MOUNT")
    REMOTE_ROOT=${REMOTE_ROOT%/}
    [[ -n $REMOTE_ROOT ]] || REMOTE_ROOT=/
    PROJECT=${PROJECT#/}
    PROJECT=${PROJECT%/}
    validate_config || die "Fix the values above and run again."
    if [[ -n $VSCODE_PROFILE ]] && find_real_code && ! vscode_profile_exists "$VSCODE_PROFILE"; then
        die "VS Code profile '$VSCODE_PROFILE' does not exist. Existing profiles: $(vscode_profiles | paste -sd, -). (Profiles are created inside VS Code: gear icon → Profiles.)"
    fi

    if [[ -n $REMOTE_HOME ]]; then
        local dir probe
        dir="${REMOTE_ROOT%/}${PROJECT:+/$PROJECT}"
        printf -v probe 'test -d %q' "${dir:-/}"
        if ssh -o BatchMode=yes -o ConnectTimeout=10 "$SSH_HOST" "$probe" 2>/dev/null; then
            ok "Remote folder exists: ${dir:-/}"
        else
            warn "Remote folder does not exist (yet): ${dir:-/}"
        fi
    fi
    info "$SSH_HOST:$REMOTE_ROOT  →  $LOCAL_MOUNT   (default project: ${PROJECT:-<root>})"
}

step_config() {
    step "4/9  Writing configuration"
    write_file "$RDK_CONFIG" 600 <<EOF
# remote-dev-kit configuration — safe to edit by hand. Re-run ./install.sh to regenerate launchers after changing LABEL.
SSH_HOST="$SSH_HOST"
REMOTE_ROOT="$REMOTE_ROOT"
LOCAL_MOUNT="$LOCAL_MOUNT"
PROJECT="$PROJECT"
LABEL="$LABEL"
MOUNT_OPTIONS="$MOUNT_OPTIONS"
VSCODE_PROFILE="$VSCODE_PROFILE"
EOF
    ok "Config: $RDK_CONFIG"
}

step_files() {
    step "5/9  Installing the remote-dev command"
    if [[ "$SRC_DIR" != "$RDK_SHARE" ]]; then
        run install -Dm755 "$SRC_DIR/bin/remote-dev" "$RDK_SHARE/bin/remote-dev"
        run install -Dm644 "$SRC_DIR/lib/common.sh" "$RDK_SHARE/lib/common.sh"
        run install -Dm755 "$SRC_DIR/install.sh" "$RDK_SHARE/install.sh"
        run install -Dm755 "$SRC_DIR/uninstall.sh" "$RDK_SHARE/uninstall.sh"
        run install -Dm644 "$SRC_DIR/README.md" "$RDK_SHARE/README.md"
        run install -Dm644 "$SRC_DIR/docs/GUIDE.md" "$RDK_SHARE/docs/GUIDE.md"
        run install -Dm644 "$SRC_DIR/examples/config.example" "$RDK_SHARE/examples/config.example"
        run install -Dm755 "$SRC_DIR/tests/run-tests.sh" "$RDK_SHARE/tests/run-tests.sh"
        run install -Dm644 "$SRC_DIR/tests/guard.test.js" "$RDK_SHARE/tests/guard.test.js"
        run install -Dm755 "$SRC_DIR/bin/code-shim" "$RDK_SHARE/bin/code-shim"
        run install -Dm644 "$SRC_DIR/vscode-guard/package.json" "$RDK_SHARE/vscode-guard/package.json"
        run install -Dm644 "$SRC_DIR/vscode-guard/extension.js" "$RDK_SHARE/vscode-guard/extension.js"
        for f in package.json extension.js lib.js media/devhub.svg; do
            run install -Dm644 "$SRC_DIR/vscode-devhub/$f" "$RDK_SHARE/vscode-devhub/$f"
        done
        run install -Dm755 "$SRC_DIR/bootstrap.sh" "$RDK_SHARE/bootstrap.sh"
    fi
    run mkdir -p -- "$RDK_BIN_DIR"
    if claim "$RDK_BIN_DIR/remote-dev"; then
        run ln -sfn -- "$RDK_SHARE/bin/remote-dev" "$RDK_BIN_DIR/remote-dev"
        ok "Installed $RDK_BIN_DIR/remote-dev"
    fi
    [[ ":$PATH:" == *":$RDK_BIN_DIR:"* ]] || warn "$RDK_BIN_DIR is not in your PATH — add it to ~/.profile and log in again."

    # Leftovers of the earlier manual setup.
    local f found=0
    for f in "$RDK_BIN_DIR/nautilus-contabo-open" "$RDK_BIN_DIR/contabo-odoo-terminal" "$RDK_APPS_DIR/contabo-odoo-terminal.desktop"; do
        [[ -e $f ]] && is_legacy "$f" || continue
        found=1
        if [[ $MIGRATE == 1 ]]; then backup_legacy "$f"; else info "Found $f from the earlier manual setup (re-run with --migrate to retire it)."; fi
    done
    return 0
}

desktop_entry() { # NAME COMMENT EXEC-ARGS ICON
    cat <<EOF
[Desktop Entry]
Version=1.0
Type=Application
Name=$1
Comment=$2
Exec=env REMOTE_DEV_GUI=1 "$RDK_BIN_DIR/remote-dev" $3
Icon=$4
Terminal=false
Categories=Development;
$RDK_MARK
EOF
}

nautilus_script() { # FILE-NAME ACTION
    local path="$RDK_NAUTILUS_DIR/$1" q
    claim "$path" || return 0
    printf -v q '%q' "$RDK_BIN_DIR/remote-dev"
    write_file "$path" 755 <<EOF
#!/usr/bin/env bash
# $RDK_MARK
exec $q nautilus $2
EOF
}

step_launchers() {
    step "6/9  Launchers and right-click actions"
    local p
    p="$RDK_APPS_DIR/remote-dev-terminal.desktop"
    if claim "$p"; then desktop_entry "$LABEL Terminal" "Terminal on $SSH_HOST in the default project" "term" "utilities-terminal" | write_file "$p" 644; fi
    p="$RDK_APPS_DIR/remote-dev-code.desktop"
    if claim "$p"; then desktop_entry "$LABEL VS Code" "VS Code on $SSH_HOST in the default project" "code" "applications-development" | write_file "$p" 644; fi
    nautilus_script "Open in VS Code (Remote)" code
    nautilus_script "Open Remote Terminal Here" term
    command -v update-desktop-database >/dev/null 2>&1 && run update-desktop-database "$RDK_APPS_DIR" 2>/dev/null || true
    ok "Launchers: '$LABEL Terminal', '$LABEL VS Code' (application menu)"
    ok "Files → right-click → Scripts → 'Open in VS Code (Remote)' / 'Open Remote Terminal Here'"
    info "If the Scripts menu doesn't show up yet, restart Files with: nautilus -q"
}

step_vscode() {
    step "7/9  VS Code Remote - SSH extension"
    if [[ $NO_VSCODE == 1 ]]; then info "Skipped (--no-vscode)"; return 0; fi
    find_real_code || { warn "VS Code not found — later run: code --install-extension $RDK_EXT"; return 0; }
    # VS Code keeps a separate extension list per profile, so install into the default one AND the chosen one.
    local targets=("") t pa exts
    [[ -z $VSCODE_PROFILE ]] || targets+=("$VSCODE_PROFILE")
    for t in "${targets[@]}"; do
        pa=(); [[ -z $t ]] || pa=(--profile "$t")
        exts=$("$REAL_CODE" --list-extensions "${pa[@]}" 2>/dev/null || true)
        if grep -qix -- "$RDK_EXT" <<<"$exts"; then
            ok "$RDK_EXT already installed ($(profile_label "$t"))"
        else
            run "$REAL_CODE" --install-extension "$RDK_EXT" "${pa[@]}"
        fi
    done
}

step_guard() {
    step "8/9  Keeping VS Code terminals on the server"
    # A folder opened through the sshfs mount gives a LOCAL VS Code window (local terminal, local Git).
    # Two layers stop that: a `code` wrapper for the command line, and an extension for everything else.
    if [[ $NO_SHIM == 1 ]]; then
        info "Skipped the code wrapper (--no-code-shim)"
    elif claim "$RDK_BIN_DIR/code"; then
        run ln -sfn -- "$RDK_SHARE/bin/code-shim" "$RDK_BIN_DIR/code"
        ok "'code <folder inside ${LOCAL_MOUNT/#"$HOME"/\~}>' now opens through Remote-SSH (REMOTE_DEV_LOCAL=1 code … bypasses it)"
    fi

    if [[ $NO_GUARD == 1 ]]; then
        info "Skipped the guard extension (--no-guard)"
        return 0
    fi
    if ! find_real_code; then
        warn "VS Code not found — the guard extension was not installed."
        return 0
    fi
    # Extensions are per profile: install into the default profile AND the chosen one.
    local targets=("") t pa
    [[ -z $VSCODE_PROFILE ]] || targets+=("$VSCODE_PROFILE")
    if [[ $DRY_RUN == 1 ]]; then
        for t in "${targets[@]}"; do
            pa=(); [[ -z $t ]] || pa=(--profile "$t")
            run "$REAL_CODE" --install-extension "<remote-dev-guard.vsix built from vscode-guard/>" --force "${pa[@]}"
        done
        return 0
    fi
    local tmp
    tmp=$(mktemp -d)
    if build_guard_vsix "$SRC_DIR/vscode-guard" "$tmp/remote-dev-guard.vsix"; then
        for t in "${targets[@]}"; do
            pa=(); [[ -z $t ]] || pa=(--profile "$t")
            if "$REAL_CODE" --install-extension "$tmp/remote-dev-guard.vsix" --force "${pa[@]}" >/dev/null 2>&1; then
                ok "Remote Dev Guard installed ($(profile_label "$t"))"
            else
                warn "Could not install the guard into $(profile_label "$t"). Retry by hand: code --install-extension $tmp/remote-dev-guard.vsix ${pa[*]}"
                return 0
            fi
        done
    else
        warn "Could not package the guard extension (needs zip or python3)."
    fi
    rm -rf -- "$tmp"
}

step_mount() {
    step "9/9  Mounting $LOCAL_MOUNT"
    if [[ $NO_MOUNT == 1 ]]; then info "Skipped (--no-mount). Mount later with: remote-dev mount"; return 0; fi
    # Mounting at every login is the default: a sshfs mount does not survive a restart.
    local auto=0
    if [[ $NO_AUTOSTART == 1 ]]; then auto=0
    elif [[ $AUTOSTART == 1 || $ASSUME_YES == 1 ]] || ! is_tty; then auto=1
    elif want AUTOSTART "Mount the server folder automatically at every login (so it is still there after a restart)?" y; then auto=1
    fi
    if [[ $auto == 1 ]] && ! autostart_on; then auto=0; fi
    if [[ $auto == 1 ]]; then
        [[ $DRY_RUN == 1 ]] && return 0
        local i n=${RDK_MOUNT_WAIT:-20}
        for ((i = 0; i < n; i++)); do is_mounted && mount_healthy && break; sleep 1; done
        if is_mounted && mount_healthy; then
            ok "Mounted $SSH_HOST:$REMOTE_ROOT → $LOCAL_MOUNT, and it comes back at every login (service $RDK_MOUNT_UNIT)"
        else
            warn "Login mount is enabled, but $LOCAL_MOUNT is not mounted yet. It keeps retrying every 10 s. See: systemctl --user status $RDK_MOUNT_UNIT   |   journalctl --user -u $RDK_MOUNT_UNIT"
        fi
    else
        [[ $NO_AUTOSTART != 1 ]] || info "Not mounted at login (--no-autostart): after a restart run: remote-dev mount"
        run "$RDK_BIN_DIR/remote-dev" mount
    fi
}

step_access() {
    step "Write access on the server"
    if [[ $DRY_RUN == 1 ]]; then info "(not checked in a dry run)"; return 0; fi
    local rc=0 where=${LOCAL_MOUNT/#"$HOME"/\~}
    "$RDK_BIN_DIR/remote-dev" access check >/dev/null 2>&1 || rc=$?
    case $rc in
        0) ok "The SSH user can write in '$REMOTE_ROOT': you can create folders and clone repositories in $where"; return 0 ;;
        1) ;;
        *) info "Could not check write access (run: remote-dev access status)"; return 0 ;;
    esac
    warn "The SSH user cannot write in '$REMOTE_ROOT', so creating folders or cloning repositories directly in $where fails with 'Permission denied'. (sudo on THIS machine cannot help: sshfs acts as the SSH user on the server.)"
    if want GRANT_ACCESS "Make '$REMOTE_ROOT' yours on the server now? (uses sudo there; you type its password)" n; then
        local gargs=()
        [[ $ASSUME_YES != 1 ]] || gargs+=(--yes)   # --yes together with --grant-access is consent; sudo still asks for its password
        "$RDK_BIN_DIR/remote-dev" access grant "${gargs[@]}" || warn "Not changed. Try again later: remote-dev access grant"
    else
        info "Later:  remote-dev access grant      (or re-run ./install.sh --grant-access).   Undo: remote-dev access revoke"
    fi
}

step_swap() {
    step "Server memory (swap)"
    if [[ $DRY_RUN == 1 ]]; then info "(not checked in a dry run)"; return 0; fi
    swap_size_mb "$SWAP_SIZE" >/dev/null || die "Invalid --swap-size '$SWAP_SIZE': use a number with M or G, between 256M and 64G."
    local rc=0
    "$RDK_BIN_DIR/remote-dev" swap check >/dev/null 2>&1 || rc=$?
    case $rc in
        0) ok "The server has enough free memory or already has swap"; return 0 ;;
        1) ;;
        *) info "Could not check the server's memory (run: remote-dev swap status)"; return 0 ;;
    esac
    warn "The server is short of memory and has NO swap: a second VS Code window can get the first one killed (SIGKILL by the kernel)."
    if want ADD_SWAP "Add a $SWAP_SIZE swap file on the server now? (uses sudo there; you type its password)" n; then
        local sargs=(--size "$SWAP_SIZE")
        [[ $ASSUME_YES != 1 ]] || sargs+=(--yes)   # --yes together with --add-swap is consent; sudo still asks for its password
        "$RDK_BIN_DIR/remote-dev" swap add "${sargs[@]}" || warn "Not added. Try again later: remote-dev swap add"
    else
        info "Later:  remote-dev swap add      (or re-run ./install.sh --add-swap).   Undo: remote-dev swap remove"
    fi
}

summary() {
    step "Done"
    if [[ $DRY_RUN == 1 ]]; then
        info "Dry run — nothing was changed."
        return 0
    fi
    "$RDK_BIN_DIR/remote-dev" doctor || true
    cat <<EOF

Next steps
  • Application menu → "$LABEL Terminal" → you are on the server, inside the project.
  • Files → ${LOCAL_MOUNT/#"$HOME"/\~} → right-click a folder → Scripts → "Open in VS Code (Remote)".
  • From any terminal:  remote-dev code   |   remote-dev term   |   remote-dev run -- docker ps
  • Inside VS Code the bottom-left corner must say "SSH: $SSH_HOST" — then Ctrl+Shift+\` is a server terminal.
    (After install, close VS Code windows that show your local hostname and reopen the folder.)
  • Something odd?     remote-dev doctor
EOF
}

main() {
    printf '%s%s %s%s\n' "$C_BLD" "$RDK_NAME" "$RDK_VERSION" "$C_RST"
    [[ $DRY_RUN != 1 ]] || info "DRY RUN — nothing will be changed."
    # Defaults come from a previous install, so re-running never loses your choices.
    [[ ! -f $RDK_CONFIG ]] || read_config "$RDK_CONFIG" DEF_
    step_deps
    step_ssh
    step_layout
    step_config
    step_files
    step_launchers
    step_vscode
    step_guard
    step_mount
    step_access
    step_swap
    summary
}

main
