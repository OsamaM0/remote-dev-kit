#!/usr/bin/env bash
# bootstrap.sh — one run from your Ubuntu desktop turns an empty VPS into your development server, and this
# machine into its front-end:
#
#   1. puts your SSH key on the server (the password is asked once, hidden, and never stored);
#   2. installs coolify-platform there: hardened Coolify, a dev user without root rights, a projects folder,
#      devhub, the AI agents' CLIs (Claude Code, Codex, Antigravity) and, if you want, Windmill for scripts;
#   3. sets up this machine with remote-dev-kit: the projects folder in Files, VS Code over SSH, launchers;
#   4. installs DevHub in VS Code on the server: projects, their AI setup, a task board that runs the agents.
#
#   ./bootstrap.sh                                  asks for everything
#   ./bootstrap.sh --host 203.0.113.10 --user root --email you@example.com [--domain example.com]
#
# Safe to run again: every step checks what is already in place. ./bootstrap.sh --help lists the options.
set -euo pipefail

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
source "$HERE/lib/common.sh"

usage() {
    cat <<EOF
Usage: ./bootstrap.sh [options]

  --host ADDR          the server's IP address or DNS name
  --user NAME          the user you log in with today (usually root)
  --port N             SSH port (default 22)
  --email ADDR         your e-mail: the login of Coolify (and Windmill)
  --domain DOMAIN      your domain (dashboard coolify.DOMAIN, apps *.DOMAIN); empty = <ip>.sslip.io names
  --alias NAME         the name of this server on this machine (default: dev-server)
  --dev-user NAME      the server user you and the AI agents work as (default: dev)
  --agents LIST        AI agent CLIs to install there: claude,codex,agy (default all three; "" for none)
  --no-windmill        no Windmill (scripts) on the server
  --plane              also Plane (projects board; about 2.5 GiB of memory)
  --platform DIR       your copy of coolify-platform (default: next to this folder, or cloned from GitHub)
  -y, --yes            ask nothing that has a default
  -h, --help           this text
EOF
}

SSH_PORT=22 ALIAS="" DEV_USER_NAME=dev AGENTS="claude,codex,agy" WINDMILL=1 PLANE=0 PLATFORM=""
HOST="" LOGIN_USER="" EMAIL="" DOMAIN="" DOMAIN_GIVEN=0
while (($#)); do
    case $1 in
        --host)      HOST=${2:?--host needs a value}; shift 2 ;;
        --user)      LOGIN_USER=${2:?--user needs a value}; shift 2 ;;
        --port)      SSH_PORT=${2:?--port needs a value}; shift 2 ;;
        --email)     EMAIL=${2:?--email needs a value}; shift 2 ;;
        --domain)    DOMAIN=${2-}; DOMAIN_GIVEN=1; shift 2 ;;
        --alias)     ALIAS=${2:?--alias needs a value}; shift 2 ;;
        --dev-user)  DEV_USER_NAME=${2:?--dev-user needs a value}; shift 2 ;;
        --agents)    AGENTS=${2-}; shift 2 ;;
        --no-windmill) WINDMILL=0; shift ;;
        --plane)     PLANE=1; shift ;;
        --platform)  PLATFORM=${2:?--platform needs a folder}; shift 2 ;;
        -y | --yes)  ASSUME_YES=1; shift ;;
        -h | --help) usage; exit 0 ;;
        *)           die "Unknown option: $1 (see --help)" ;;
    esac
done
[[ -n $HOST ]] || unset HOST
[[ -n $LOGIN_USER ]] || unset LOGIN_USER
[[ -n $EMAIL ]] || unset EMAIL
[[ -n $ALIAS ]] || unset ALIAS
[[ $DOMAIN_GIVEN == 1 ]] || unset DOMAIN

step "The server"
ask HOST "Server address (IP or DNS name)" ""
ask LOGIN_USER "User you log in with today" "root"
ask EMAIL "Your e-mail (the login of Coolify and Windmill)" ""
ask DOMAIN "Your domain for apps (empty: use <ip>.sslip.io names)" ""
ask ALIAS "A short name for this server on this machine" "dev-server"
[[ $HOST =~ ^[A-Za-z0-9.:-]+$ ]] || die "Not a server address: '$HOST'"
[[ $LOGIN_USER =~ ^[a-z_][a-z0-9_-]*$ ]] || die "Not a user name: '$LOGIN_USER'"
[[ $EMAIL =~ ^[^@[:space:]]+@[^@[:space:]]+\.[a-z]{2,}$ ]] || die "Not an e-mail address: '$EMAIL'"
[[ -z $DOMAIN || $DOMAIN =~ ^([a-z0-9-]+\.)+[a-z]{2,}$ ]] || die "Not a domain: '$DOMAIN'"
[[ $ALIAS =~ ^[A-Za-z0-9._-]+$ ]] || die "The short name may only use letters, digits, '.', '_' and '-'"
[[ $DEV_USER_NAME != "$LOGIN_USER" ]] || die "--dev-user must differ from the user you log in with ($LOGIN_USER)"

for t in ssh ssh-keygen scp rsync; do command -v "$t" >/dev/null || NEED_DEPS=1; done
if [[ ${NEED_DEPS:-0} == 1 ]] || ! command -v sshpass >/dev/null; then
    info "Installing what this needs here: openssh-client rsync sshpass (sudo on this machine)"
    run sudo apt-get install -y -qq openssh-client rsync sshpass >/dev/null
fi

# --------------------------------------------------------------- 1. key ----
step "1/4 Your SSH key on the server"
KEY="$HOME/.ssh/id_ed25519"
[[ -f $KEY ]] || run ssh-keygen -q -t ed25519 -N "" -C "$USER@$(hostname)" -f "$KEY"
TARGET="$LOGIN_USER@$HOST"
SSH_OPTS=(-p "$SSH_PORT" -o StrictHostKeyChecking=accept-new -o ConnectTimeout=15)
if ssh "${SSH_OPTS[@]}" -o BatchMode=yes "$TARGET" true 2>/dev/null; then
    ok "Your key already opens $TARGET"
else
    is_tty || die "Key login to $TARGET does not work yet, and there is no terminal to ask for its password."
    read -r -s -p "Password of $TARGET (used once, to add your key; not stored): " PW; echo
    [[ -n $PW ]] || die "No password given."
    # The password reaches sshpass through its environment, never the command line (ps would show that).
    SSHPASS=$PW sshpass -e ssh-copy-id -i "$KEY.pub" "${SSH_OPTS[@]}" "$TARGET" >/dev/null 2>&1 ||
        { unset PW; die "Could not log in to $TARGET with that password (or copy the key)."; }
    unset PW
    ssh "${SSH_OPTS[@]}" -o BatchMode=yes "$TARGET" true || die "The key was copied, but key login still fails."
    ok "Your key opens $TARGET; from now on no password is needed (the server turns password logins off)"
fi

# ---------------------------------------------------------- 2. the server ----
step "2/4 The server: Coolify, the dev user, devhub, the AI agents (first time: about 15 minutes)"
if [[ -z $PLATFORM ]]; then
    for d in "$HERE/../coolify-platform" "$HOME/coolify-platform"; do
        [[ -f $d/install.sh && -f $d/devhub ]] && { PLATFORM=$(cd "$d" && pwd); break; }
    done
fi
if [[ -z $PLATFORM ]]; then
    PLATFORM="$RDK_SHARE/coolify-platform"
    if [[ -d $PLATFORM/.git ]]; then run git -C "$PLATFORM" pull -q --ff-only
    else run git clone -q https://github.com/OsamaM0/coolify-platform "$PLATFORM" ||
        die "Could not get coolify-platform (a private repository needs your GitHub access here). Clone it next to this folder, or give --platform DIR."
    fi
fi
[[ -f $PLATFORM/install.sh && -f $PLATFORM/devhub ]] || die "$PLATFORM is not coolify-platform with devhub (install.sh, devhub)."
info "coolify-platform from $PLATFORM"
SUDO=""; [[ $LOGIN_USER == root ]] || SUDO="sudo"
REMOTE_DIR=/opt/coolify-platform
[[ $LOGIN_USER == root ]] || REMOTE_DIR="coolify-platform"
run rsync -a --delete --exclude .git -e "ssh ${SSH_OPTS[*]}" "$PLATFORM/" "$TARGET:$REMOTE_DIR/"
ENVV=(ADMIN_EMAIL="$EMAIL" ADMIN_SSH_KEY="$(cat "$KEY.pub")" DEV_WORKSTATION=1 DEV_USER="$DEV_USER_NAME"
      DEV_AGENTS="$AGENTS" DEVHUB="$((WINDMILL || PLANE ? 1 : 0))" HUB_WINDMILL="$WINDMILL" HUB_PLANE="$PLANE")
[[ -z $DOMAIN ]] || ENVV+=(COOLIFY_HOST="coolify.$DOMAIN" APPS_DOMAIN="$DOMAIN")
REMOTE_CMD="$SUDO env"
for kv in "${ENVV[@]}"; do REMOTE_CMD+=" $(printf '%q' "$kv")"; done
REMOTE_CMD+=" bash $REMOTE_DIR/install.sh"
run ssh -t "${SSH_OPTS[@]}" "$TARGET" "$REMOTE_CMD" || die "install.sh stopped on the server (its message is above). Fix the cause and run ./bootstrap.sh again."
ssh "${SSH_OPTS[@]}" -o BatchMode=yes "$DEV_USER_NAME@$HOST" true ||
    die "The dev user '$DEV_USER_NAME' does not accept your key. Look at the end of install.sh's output above."
ok "Server ready; you work there as $DEV_USER_NAME (no root rights)"

# ------------------------------------------------------- 3. this machine ----
step "3/4 This machine: the projects folder in Files, VS Code over SSH, launchers"
WORK_ROOT=$(ssh "${SSH_OPTS[@]}" "$DEV_USER_NAME@$HOST" "sed -n 's/^WORK_ROOT=//p' /etc/devhub.conf" 2>/dev/null)
WORK_ROOT=${WORK_ROOT:-/srv/work}
IARGS=(--host "$ALIAS" --remote-root "$WORK_ROOT" --project "" --label "$ALIAS")
grep -qiE "^[[:space:]]*Host[[:space:]]+$ALIAS([[:space:]]|$)" "$RDK_SSH_CONFIG" 2>/dev/null ||
    IARGS+=(--hostname "$HOST" --user "$DEV_USER_NAME" --port "$SSH_PORT")
[[ $ASSUME_YES == 1 ]] && IARGS+=(--yes)
run "$HERE/install.sh" --install-deps "${IARGS[@]}"
RD="$HOME/.local/bin/remote-dev"

# ---------------------------------------------------------- 4. VS Code ----
step "4/4 DevHub in VS Code (on the server)"
info "Opening VS Code on $ALIAS:$WORK_ROOT; it installs its server there the first time."
run "$RD" code -r "$WORK_ROOT" || warn "VS Code did not open; later: remote-dev code, then remote-dev ext install"
run "$RD" ext install --wait || warn "DevHub is not installed yet; once VS Code has connected: remote-dev ext install"

step "Done"
cat <<EOF
  Server:     ssh $ALIAS   (as $DEV_USER_NAME, projects in $WORK_ROOT; also in Files under the mount above)
  Coolify:    https://coolify.${DOMAIN:-<ip>.sslip.io}   first password: ssh $TARGET ${SUDO:+sudo }cat /etc/coolify-platform/secrets/coolify-admin-password
  VS Code:    reload the window once (Ctrl+Shift+P → Developer: Reload Window); DevHub is in the side bar
  Agents:     sign them in once, in a VS Code terminal on the server: claude · codex login · agy
              then: remote-dev project doctor
  Projects:   remote-dev project new acme/shop --git https://github.com/acme/shop.git [--app]
              remote-dev project import     (every Coolify app with a repository → a project folder)
  A company:  ssh $TARGET ${SUDO:+sudo }coolify-platform company add "Acme"   (its Windmill folder, its network)
EOF
