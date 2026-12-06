#!/usr/bin/env bash
# Offline test-suite. Everything runs in a throw-away HOME with stub versions of
# ssh / sshfs / code / findmnt / the terminal, so it never touches your machine or any server.
#   Usage: tests/run-tests.sh
set -uo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
PASS=0
FAIL=0
T=""

green() { printf '\e[32m%s\e[0m' "$1"; }
red()   { printf '\e[31m%s\e[0m' "$1"; }

check() { # check "name" condition-exit-code
    if [[ $2 -eq 0 ]]; then PASS=$((PASS + 1)); printf '  %s %s\n' "$(green ✔)" "$1"
    else FAIL=$((FAIL + 1)); printf '  %s %s\n' "$(red ✖)" "$1"; fi
}
has()     { grep -qF -- "$2" "$1" 2>/dev/null; }                  # has FILE TEXT
lacks()   { ! grep -qF -- "$2" "$1" 2>/dev/null; }
qs()      { printf '%q ' "$@"; }                                   # how stubs log arguments

# ------------------------------------------------------------ sandbox ----
new_sandbox() {
    T=$(mktemp -d)
    mkdir -p "$T/home/.ssh" "$T/stubs"
    : >"$T/log"; : >"$T/mounts"; : >"$T/exts"; : >"$T/profiles"
    printf 'ops\nvmi123\n/home/ops\nyes\nyes\nyes\n' >"$T/probe"
    printf '/srv\nops:ops\ndrwxr-xr-x\nyes\nops\nops\npassword\nyes\n/home/ops\n' >"$T/access"
    printf '7941\n4000\n0\npassword\n50000\nabsent\n0\nops\n/home/ops\n\n' >"$T/swap"

    local s
    s() { printf '#!/usr/bin/env bash\n%s\n' "$2" >"$T/stubs/$1"; chmod +x "$T/stubs/$1"; }
    s ssh 'case "$1" in -G) if grep -qi "^ *ControlMaster auto" "$HOME/.ssh/config" 2>/dev/null; then echo "controlmaster auto"; echo "controlpath /x/cm"; else echo "controlmaster false"; fi; exit 0;; esac
echo "ssh $(printf "%q " "$@")" >>"$STUB_LOG"
printf %s "${@: -1}" >"$STUB_LOG.last"
case " $* " in *" -tt "*) printf %s "${@: -1}" >"$STUB_LOG.sudo";; esac
case "$*" in
  *remote-dev-access-probe*) cat "$STUB_ACCESS";;
  *remote-dev-swap-probe*) cat "$STUB_SWAP";;
  *"id -un"*) cat "$STUB_PROBE";;
  *"\$HOME"*) printf %s /home/ops;;
esac
exit "${STUB_SSH_RC:-0}"'
    s ssh-copy-id 'echo "ssh-copy-id $(printf "%q " "$@")" >>"$STUB_LOG"'
    s code 'echo "code $(printf "%q " "$@")" >>"$STUB_LOG"
file=$STUB_EXTS; prev=""
for a in "$@"; do
  if [[ $prev == --profile ]]; then
    grep -qxF "$a" "$STUB_PROFILES" 2>/dev/null || { echo "Profile $a not found." >&2; exit 1; }
    file="$STUB_EXTS.$a"; touch "$file"
  fi
  prev=$a
done
case "$1" in
  --list-extensions) cat "$file";;
  --install-extension) case "$2" in *.vsix) echo remote-dev-kit.remote-dev-guard >>"$file";; *) echo "$2" >>"$file";; esac;;
  --uninstall-extension) grep -vxF "$2" "$file" >"$file.new"; mv "$file.new" "$file";;
esac'
    s antigravity-ide 'echo "${0##*/} $(printf "%q " "$@")" >>"$STUB_LOG"'
    s ptyxis 'echo "ptyxis $(printf "%q " "$@")" >>"$STUB_LOG"'
    s zenity 'echo "zenity $(printf "%q " "$@")" >>"$STUB_LOG"'
    s systemctl 'echo "systemctl $(printf "%q " "$@")" >>"$STUB_LOG"
u=${@: -1}
case "$*" in
  *is-enabled*) [[ -f "$STUB_LOG.enabled.$u" ]] && { echo enabled; exit 0; }; echo disabled; exit 1;;
  *"enable --now"*) : >"$STUB_LOG.enabled.$u";;
  *"disable --now"*) rm -f "$STUB_LOG.enabled.$u";;
esac'
    s sshfs 'echo "sshfs $(printf "%q " "$@")" >>"$STUB_LOG"
echo "$1 fuse.sshfs $2" >>"$STUB_MOUNTS"'
    s fusermount3 'echo "fusermount3 $(printf "%q " "$@")" >>"$STUB_LOG"
mp=${2:-}; grep -vF " $mp" "$STUB_MOUNTS" >"$STUB_MOUNTS.new"; mv "$STUB_MOUNTS.new" "$STUB_MOUNTS"'
    s findmnt 'while (($#)); do case $1 in -M) mp=$2; shift 2;; *) shift;; esac; done
while read -r src fs m; do [[ $m == "$mp" ]] && { echo "$src $fs"; exit 0; }; done <"$STUB_MOUNTS"
exit 1'
    s update-desktop-database 'true'
}

# rdk [VAR=val ...] command args...  — runs with a clean environment inside the sandbox.
rdk() {
    env -i HOME="$T/home" PATH="$T/stubs:/usr/bin:/bin" TERM=dumb \
        STUB_LOG="$T/log" STUB_MOUNTS="$T/mounts" STUB_EXTS="$T/exts" STUB_PROBE="$T/probe" STUB_PROFILES="$T/profiles" STUB_ACCESS="$T/access" STUB_SWAP="$T/swap" RDK_MOUNT_WAIT=0 \
        "$@"
}

mount_stub() { echo "dev-server:/srv/ fuse.sshfs $T/home/DEV-SERVER" >"$T/mounts"; mkdir -p "$T/home/DEV-SERVER/odoo/custom-addons"; }
installed_ok() { rdk "$ROOT/install.sh" --yes --host dev-server --remote-root /srv --project odoo/custom-addons --label "Contabo Odoo" --no-autostart "$@" >"$T/install.out" 2>&1; }
snapshot() { (cd "$T/home" && find . -mindepth 1 | LC_ALL=C sort); }
cleanup() { [[ -n $T && -d $T ]] && rm -rf "$T"; }
trap cleanup EXIT

SSH_CFG_EXISTING='Host dev-server
    HostName 10.0.0.1
    User ops
'

# ================================================================== tests ==
echo "Syntax"
for f in install.sh uninstall.sh bin/remote-dev bin/code-shim lib/common.sh tests/run-tests.sh; do
    bash -n "$ROOT/$f"; check "bash -n $f" $?
done

echo "Install: dry run changes nothing"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"
before=$(snapshot)
rdk "$ROOT/install.sh" --yes --dry-run --host dev-server --remote-root /srv --project odoo/custom-addons >"$T/out" 2>&1; rc=$?
check "exit 0" $rc
check "home tree is unchanged" "$([[ $before == "$(snapshot)" ]]; echo $?)"
check "reports it is a dry run" "$(has "$T/out" 'Dry run'; echo $?)"
check "no extension was installed" "$(lacks "$T/log" '--install-extension'; echo $?)"
check "no code wrapper was created" "$([[ ! -e $T/home/.local/bin/code && ! -L $T/home/.local/bin/code ]]; echo $?)"
check "no sshfs mount ran" "$(lacks "$T/log" 'sshfs '; echo $?)"

echo "Install: real run with an existing SSH alias"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"
installed_ok; rc=$?
check "exit 0" $rc
H=$T/home
check "config written"                    "$(has "$H/.config/remote-dev-kit/servers/dev-server.conf" 'REMOTE_ROOT="/srv"'; echo $?)"
check "config is private (600)"           "$([[ $(stat -c %a "$H/.config/remote-dev-kit/servers/dev-server.conf") == 600 ]]; echo $?)"
check "remote-dev symlink exists"         "$([[ -L $H/.local/bin/remote-dev ]]; echo $?)"
check "Nautilus 'code' script is +x"      "$([[ -x "$H/.local/share/nautilus/scripts/Open in VS Code (Remote)" ]]; echo $?)"
check "Nautilus 'terminal' script is +x"  "$([[ -x "$H/.local/share/nautilus/scripts/Open Remote Terminal Here" ]]; echo $?)"
check "terminal launcher named from label" "$(has "$H/.local/share/applications/remote-dev-dev-server-terminal.desktop" 'Name=Contabo Odoo Terminal'; echo $?)"
check "launchers carry the marker"        "$(has "$H/.local/share/applications/remote-dev-dev-server-code.desktop" 'X-Managed-By=remote-dev-kit'; echo $?)"
check "VS Code extension installed"       "$(has "$T/exts" 'ms-vscode-remote.remote-ssh'; echo $?)"
check "code wrapper installed (symlink to our shim)" "$([[ "$(readlink -f "$H/.local/bin/code")" == "$H/.local/share/remote-dev-kit/bin/code-shim" ]]; echo $?)"
check "guard extension built and installed from a .vsix" "$(has "$T/log" '.vsix' && has "$T/exts" 'remote-dev-kit.remote-dev-guard'; echo $?)"
check "sshfs mounted dev-server:/srv"     "$(has "$T/log" 'sshfs dev-server:/srv'; echo $?)"
check "the user's own ssh block is untouched (only a marked block is appended)" "$([[ $(head -n 3 "$H/.ssh/config") == "${SSH_CFG_EXISTING%$'\n'}" ]]; echo $?)"

echo "Install: idempotent"
installed_ok; rc=$?
check "second run exits 0" $rc
cp "$T/home/.config/remote-dev-kit/servers/dev-server.conf" "$T/config.before"
rdk "$ROOT/install.sh" --yes --no-mount --no-vscode >"$T/out" 2>&1; rc=$?
check "re-run with no flags reuses the saved answers" "$([[ $rc -eq 0 ]] && cmp -s "$T/config.before" "$T/home/.config/remote-dev-kit/servers/dev-server.conf"; echo $?)"
check "extension not installed twice" "$([[ $(grep -c 'ms-vscode-remote.remote-ssh' "$T/exts") == 1 ]]; echo $?)"

echo "Install: a different server is added alongside and starts from generic defaults"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"
installed_ok --remote-root /opt                # server 1 uses a custom remote root
rdk "$ROOT/install.sh" --yes --no-mount --no-vscode --host box2 --hostname 203.0.113.9 --user dev >"$T/out" 2>&1; rc=$?
C1=$T/home/.config/remote-dev-kit/servers/dev-server.conf
C2=$T/home/.config/remote-dev-kit/servers/box2.conf
check "second server: exit 0" $rc
check "…host is the new one"                     "$(has "$C2" 'SSH_HOST="box2"'; echo $?)"
check "…mount point is named after the alias"    "$(has "$C2" "LOCAL_MOUNT=\"$T/home/BOX2\""; echo $?)"
check "…label is the alias, not the old label"   "$(has "$C2" 'LABEL="BOX2"'; echo $?)"
check "…no default project from the old server"  "$(has "$C2" 'PROJECT=""'; echo $?)"
check "…remote folder defaults to /srv"        "$(has "$C2" 'REMOTE_ROOT="/srv"'; echo $?)"
check "…first server config is preserved"        "$(has "$C1" 'REMOTE_ROOT="/opt"' && has "$C1" 'LABEL="Contabo Odoo"'; echo $?)"
check "…tells the user it is adding alongside"   "$(has "$T/out" "Adding 'box2' alongside: dev-server"; echo $?)"
check "…launchers use the new label (and keep the old)" "$(has "$T/home/.local/share/applications/remote-dev-box2-terminal.desktop" 'BOX2 Terminal' && has "$T/home/.local/share/applications/remote-dev-dev-server-terminal.desktop" 'Contabo Odoo Terminal'; echo $?)"
rdk "$ROOT/install.sh" --yes --no-mount --no-vscode --host box2 >"$T/out" 2>&1
check "…re-running for the same server keeps its answers" "$(has "$C2" 'LABEL="BOX2"' && lacks "$T/out" 'Adding '; echo $?)"

echo "Installer questions: a wrong key press asks again instead of silently meaning 'no'"
ask_want() { # ask_want DEFAULT <<< input   → prints YES/NO, messages on stderr
    ( set +u; source "$ROOT/lib/common.sh"; is_tty() { return 0; }; ASSUME_YES=0
      want WANT_TEST_FLAG "Create a key?" "$1" && echo YES || echo NO ) 2>&1
}
OUT=$(printf 'إ\nx\nyes\n' | ask_want n)
check "'إ' and 'x' are refused, then 'yes' is accepted" "$([[ $OUT == *YES && $(grep -o 'Please type y or n' <<<"$OUT" | wc -l) -eq 2 ]]; echo $?)"
OUT=$(printf 'foo\nN\n' | ask_want y);  check "'N' is a no, even when the default is yes" "$([[ $OUT == *NO ]]; echo $?)"
OUT=$(printf '\n' | ask_want y);         check "Enter takes the default (yes)"            "$([[ $OUT == YES ]]; echo $?)"
OUT=$(printf '\n' | ask_want n);         check "Enter takes the default (no)"             "$([[ $OUT == NO ]]; echo $?)"
OUT=$(printf '' | ask_want n);            check "end of input does not loop forever"       "$([[ $OUT == NO ]]; echo $?)"

echo "Mount comes back after a restart (login service)"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"; H=$T/home; RD=$H/.local/bin/remote-dev
UNIT=$H/.config/systemd/user/remote-dev-mount-dev-server.service
rdk "$ROOT/install.sh" --yes --host dev-server --remote-root /srv >"$T/out" 2>&1; rc=$?
check "default install exits 0" $rc
check "…writes the login service"                  "$([[ -f $UNIT ]]; echo $?)"
check "…the service carries our marker"            "$(has "$UNIT" 'X-Managed-By=remote-dev-kit'; echo $?)"
check "…runs remote-dev mount --foreground"        "$(has "$UNIT" "ExecStart=$H/.local/bin/remote-dev mount --foreground"; echo $?)"
check "…unmounts cleanly when stopped"             "$(has "$UNIT" "ExecStop=$H/.local/bin/remote-dev umount"; echo $?)"
check "…retries until the network and server answer" "$(has "$UNIT" 'Restart=on-failure' && has "$UNIT" 'StartLimitIntervalSec=0'; echo $?)"
check "…enabled and started"                       "$(has "$T/log" 'enable --now remote-dev-mount-dev-server.service'; echo $?)"
check "…instead of a mount that dies at restart"   "$(lacks "$T/log" 'sshfs dev-server'; echo $?)"
check "…warns when the folder is not mounted yet"  "$(has "$T/out" 'not mounted yet'; echo $?)"
rdk "$RD" doctor >"$T/out" 2>&1
check "doctor: login mount is reported as fine"    "$(has "$T/out" 'Mounted again at every login'; echo $?)"
rdk "$RD" autostart status >"$T/out" 2>&1; rc=$?
check "autostart status: enabled, exit 0"          "$([[ $rc -eq 0 ]] && has "$T/out" 'mounted automatically at every login'; echo $?)"
rdk "$RD" autostart off >"$T/out" 2>&1; rc=$?
check "autostart off: disabled and the unit removed" "$([[ $rc -eq 0 && ! -e $UNIT ]] && has "$T/log" 'disable --now remote-dev-mount-dev-server.service'; echo $?)"
rdk "$RD" doctor >"$T/out" 2>&1
check "doctor: says a restart loses the mount, and the fix" "$(has "$T/out" 'NOT mounted again after a restart' && has "$T/out" 'remote-dev autostart on'; echo $?)"
rdk "$RD" autostart status >"$T/out" 2>&1; rc=$?
check "autostart status: disabled → exit 1 with the fix" "$([[ $rc -eq 1 ]] && has "$T/out" 'remote-dev autostart on'; echo $?)"
rdk "$RD" autostart on >"$T/out" 2>&1; rc=$?
check "autostart on: recreates the service" "$([[ $rc -eq 0 && -f $UNIT ]] && has "$T/out" 'every login'; echo $?)"
rdk "$RD" autostart bogus >"$T/out" 2>&1; rc=$?
check "autostart: unknown argument fails" "$([[ $rc -ne 0 ]]; echo $?)"
printf '[Service]\nExecStart=/bin/true\n' >"$UNIT"; : >"$T/log"; rm -f "$T/log.enabled"*
rdk "$RD" autostart on >"$T/out" 2>&1; rc=$?
check "a service file that is not ours is never overwritten" "$([[ $rc -ne 0 ]] && has "$UNIT" 'ExecStart=/bin/true' && lacks "$T/log" 'enable --now'; echo $?)"
rdk "$RD" autostart off >"$T/out" 2>&1
check "…nor removed by autostart off" "$(has "$UNIT" 'ExecStart=/bin/true'; echo $?)"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"; H=$T/home
rdk "$ROOT/install.sh" --yes --host dev-server --remote-root /srv --no-autostart >"$T/out" 2>&1
check "--no-autostart: mounts once, no service" "$(has "$T/log" 'sshfs dev-server:/srv' && lacks "$T/log" 'enable --now' && [[ ! -e $H/.config/systemd/user/remote-dev-mount-dev-server.service ]]; echo $?)"
check "--no-autostart: tells how to mount after a restart" "$(has "$T/out" 'after a restart run: remote-dev mount'; echo $?)"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"; H=$T/home
rdk "$ROOT/install.sh" --yes --host dev-server --remote-root /srv --no-mount >"$T/out" 2>&1
check "--no-mount: no service either" "$(lacks "$T/log" 'enable --now' && [[ ! -e $H/.config/systemd/user/remote-dev-mount-dev-server.service ]]; echo $?)"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"; H=$T/home
rdk "$ROOT/install.sh" --yes --dry-run --host dev-server --remote-root /srv >"$T/out" 2>&1
check "dry run: nothing written, nothing enabled" "$([[ ! -e $H/.config/systemd/user/remote-dev-mount-dev-server.service ]] && lacks "$T/log" 'enable --now'; echo $?)"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"; H=$T/home
rdk "$ROOT/install.sh" --yes --host dev-server --remote-root /srv >"$T/out" 2>&1
rdk "$ROOT/uninstall.sh" --yes >"$T/out" 2>&1
check "uninstall removes the login service" "$([[ ! -e $H/.config/systemd/user/remote-dev-mount-dev-server.service ]] && has "$T/log" 'disable --now remote-dev-mount-dev-server.service'; echo $?)"

echo "Install: creates the SSH alias when missing"
new_sandbox; printf 'Host other\n    HostName 1.2.3.4\n' >"$T/home/.ssh/config"
rdk "$ROOT/install.sh" --yes --no-mount --no-vscode --host newbox --hostname 203.0.113.9 --user dev --port 2222 --key "$T/home/.ssh/k" --remote-root /srv >"$T/out" 2>&1; rc=$?
check "exit 0" $rc
check "block added"          "$(has "$T/home/.ssh/config" 'Host newbox'; echo $?)"
check "hostname/user/port"   "$([[ -n $(grep -A5 'Host newbox' "$T/home/.ssh/config" | grep -E 'HostName 203.0.113.9') && -n $(grep 'Port 2222' "$T/home/.ssh/config") ]]; echo $?)"
check "old entry preserved"  "$(has "$T/home/.ssh/config" 'Host other'; echo $?)"
check "no layout flags: mount and label come from the alias" "$(has "$T/home/.config/remote-dev-kit/servers/newbox.conf" "LOCAL_MOUNT=\"$T/home/NEWBOX\"" && has "$T/home/.config/remote-dev-kit/servers/newbox.conf" 'LABEL="NEWBOX"'; echo $?)"
check "config is private (600)" "$([[ $(stat -c %a "$T/home/.ssh/config") == 600 ]]; echo $?)"
check "a backup was made"    "$([[ -n $(ls "$T/home/.ssh"/config.bak-* 2>/dev/null) ]]; echo $?)"
rdk "$ROOT/install.sh" --yes --no-mount --no-vscode --host newbox --hostname 203.0.113.9 --user dev --remote-root /srv >"$T/out" 2>&1
check "re-run does not duplicate the block" "$([[ $(grep -c 'HostName 203.0.113.9' "$T/home/.ssh/config") == 1 && $(grep -c 'speed >>>' "$T/home/.ssh/config") == 1 ]]; echo $?)"

echo "Install: protection can be skipped / never clobbers a foreign 'code'"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"
rdk "$ROOT/install.sh" --yes --no-mount --no-code-shim --no-guard --host dev-server --remote-root /srv >"$T/out" 2>&1
check "--no-code-shim / --no-guard install neither" "$([[ ! -e $T/home/.local/bin/code ]] && lacks "$T/log" '.vsix'; echo $?)"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"; mkdir -p "$T/home/.local/bin"
printf '#!/bin/sh\necho my own code launcher\n' >"$T/home/.local/bin/code"
rdk "$ROOT/install.sh" --yes --no-mount --host dev-server --remote-root /srv >"$T/out" 2>&1
check "a foreign ~/.local/bin/code is left alone" "$(has "$T/home/.local/bin/code" 'my own code launcher'; echo $?)"
check "…with a warning" "$(has "$T/out" 'not managed by remote-dev-kit'; echo $?)"

echo "Install: refuses bad input"
new_sandbox
rdk "$ROOT/install.sh" --yes --no-mount --no-vscode --host dev-server >"$T/out" 2>&1; check "unknown alias without --hostname fails" "$([[ $? -ne 0 ]]; echo $?)"
rdk "$ROOT/install.sh" --yes --no-mount --no-vscode --host 'a b' >"$T/out" 2>&1; check "bad alias fails" "$([[ $? -ne 0 ]]; echo $?)"
printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"
rdk "$ROOT/install.sh" --yes --no-mount --no-vscode --host dev-server --remote-root relative >"$T/out" 2>&1; check "relative remote root fails" "$([[ $? -ne 0 ]]; echo $?)"
rdk "$ROOT/install.sh" --yes --no-mount --no-vscode --host dev-server --remote-root /srv --project '../etc' >"$T/out" 2>&1; check "project with .. fails" "$([[ $? -ne 0 ]]; echo $?)"
rdk "$ROOT/install.sh" --yes --no-mount --no-vscode --host dev-server --remote-root /srv --label 'x$(id)' >"$T/out" 2>&1; check "label with \$ fails" "$([[ $? -ne 0 ]]; echo $?)"
STUB=1 rdk STUB_SSH_RC=255 "$ROOT/install.sh" --yes --no-mount --no-vscode --host dev-server --remote-root /srv >"$T/out" 2>&1; check "unreachable server fails" "$([[ $? -ne 0 ]]; echo $?)"

echo "SSH connection sharing (a high-latency link makes every new ssh connection slow)"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"; H=$T/home; RD=$H/.local/bin/remote-dev
installed_ok
check "install adds a marked sharing block" "$(has "$H/.ssh/config" '# >>> remote-dev-kit: dev-server speed >>>' && has "$H/.ssh/config" 'ControlMaster auto' && has "$H/.ssh/config" 'ControlPersist 10m'; echo $?)"
check "control socket path is short (~/.ssh/cm/%C)" "$(has "$H/.ssh/config" 'ControlPath ~/.ssh/cm/%C'; echo $?)"
check "socket dir is private (700)" "$([[ $(stat -c %a "$H/.ssh/cm") == 700 ]]; echo $?)"
check "installer is idempotent (one block)" "$(installed_ok; [[ $(grep -c 'speed >>>' "$H/.ssh/config") == 1 ]]; echo $?)"
rdk "$RD" speed status >"$T/out" 2>&1; rc=$?
check "speed status: ON, with timings" "$([[ $rc -eq 0 ]] && has "$T/out" 'Connection sharing is ON' && has "$T/out" 'brand-new SSH connection takes' && has "$T/out" 'Reusing the shared connection'; echo $?)"
rdk "$RD" doctor >"$T/out" 2>&1
check "doctor: sharing is on" "$(has "$T/out" 'SSH connection sharing is on'; echo $?)"
: >"$T/log"; rdk "$RD" speed off >"$T/out" 2>&1; rc=$?
check "speed off: closes the live connection first, then removes the block" "$([[ $rc -eq 0 ]] && has "$T/log" '-O exit dev-server' && lacks "$H/.ssh/config" 'ControlMaster'; echo $?)"
check "…and the file is byte-for-byte what the user had" "$([[ $(cat "$H/.ssh/config") == "${SSH_CFG_EXISTING%$'\n'}" ]]; echo $?)"
rdk "$RD" speed status >"$T/out" 2>&1
check "speed status: OFF, with the fix" "$(has "$T/out" 'Connection sharing is OFF' && has "$T/out" 'remote-dev speed on'; echo $?)"
rdk "$RD" doctor >"$T/out" 2>&1
check "doctor: warns when sharing is off" "$(has "$T/out" 'connection sharing is off' && has "$T/out" 'remote-dev speed on'; echo $?)"
cp "$H/.ssh/config" "$T/cfg.before"; rdk REMOTE_DEV_DRY_RUN=1 "$RD" speed on >"$T/out" 2>&1
check "speed on --dry-run changes nothing" "$(cmp -s "$T/cfg.before" "$H/.ssh/config" && has "$T/out" 'dry-run'; echo $?)"
rdk "$RD" speed on >"$T/out" 2>&1; rdk "$RD" speed on >"$T/out2" 2>&1
check "speed on: adds the block, and a second call does nothing" "$([[ $(grep -c 'speed >>>' "$H/.ssh/config") == 1 ]] && has "$T/out2" 'already on'; echo $?)"
: >"$T/log"; rdk "$RD" speed reset >"$T/out" 2>&1
check "speed reset: asks the shared connection to exit" "$(has "$T/log" '-O exit dev-server'; echo $?)"
rdk "$RD" speed bogus >"$T/out" 2>&1; check "speed with a bad argument fails" "$([[ $? -ne 0 ]]; echo $?)"
for i in 1 2 3; do rdk "$RD" speed off >/dev/null 2>&1; rdk "$RD" speed on >/dev/null 2>&1; done; rdk "$RD" speed off >/dev/null 2>&1
check "repeated on/off cycles leave no stray blank lines" "$([[ $(cat "$H/.ssh/config") == "${SSH_CFG_EXISTING%$'\n'}" ]]; echo $?)"
rdk "$RD" speed on >/dev/null 2>&1; rdk "$ROOT/uninstall.sh" --yes --purge >"$T/out" 2>&1
check "uninstall --purge removes the sharing block too" "$(lacks "$H/.ssh/config" 'ControlMaster'; echo $?)"
# the user's own ControlMaster setup is respected
new_sandbox; printf '%s    ControlMaster auto\n    ControlPath ~/.ssh/mine-%%C\n' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"; H=$T/home; RD=$H/.local/bin/remote-dev
installed_ok; cp "$H/.ssh/config" "$T/cfg.mine"
check "own sharing config: the installer adds nothing" "$([[ $(grep -c 'ControlMaster' "$H/.ssh/config") == 1 ]] && lacks "$H/.ssh/config" 'speed >>>' && has "$T/install.out" 'already on'; echo $?)"
rdk "$RD" speed off >"$T/out" 2>&1
check "own sharing config: 'speed off' refuses to touch it" "$(cmp -s "$T/cfg.mine" "$H/.ssh/config" && has "$T/out" 'not touching'; echo $?)"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"
installed_ok --no-multiplex
check "--no-multiplex: nothing is added" "$(lacks "$T/home/.ssh/config" 'ControlMaster'; echo $?)"

echo "Doctor: server memory (a swapless, full server SIGKILLs VS Code windows)"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"; installed_ok; mount_stub; H=$T/home; RD=$H/.local/bin/remote-dev
echo ms-vscode-remote.remote-ssh >"$T/exts"
printf 'ops\nvmi123\n/home/ops\nyes\nyes\nyes\n300000\n8000000\n0\n' >"$T/probe"
rdk "$RD" doctor >"$T/out" 2>&1; rc=$?
check "low memory + no swap: warns (not an error)" "$([[ $rc -eq 0 ]] && has "$T/out" 'Server memory is tight' && has "$T/out" 'NO swap' && has "$T/out" 'Add Folder to Workspace'; echo $?)"
check "…and reports the numbers in MB" "$(has "$T/out" '292 MB available of 7812 MB'; echo $?)"
printf 'ops\nvmi123\n/home/ops\nyes\nyes\nyes\n300000\n8000000\n4194304\n' >"$T/probe"
rdk "$RD" doctor >"$T/out" 2>&1
check "low memory but with swap: no warning" "$(lacks "$T/out" 'Server memory is tight' && has "$T/out" 'swap 4096 MB'; echo $?)"
printf 'ops\nvmi123\n/home/ops\nyes\nyes\nyes\n6000000\n8000000\n0\n' >"$T/probe"
rdk "$RD" doctor >"$T/out" 2>&1
check "plenty of memory: reported, no warning" "$(lacks "$T/out" 'Server memory is tight' && has "$T/out" 'Server memory: 5859 MB available'; echo $?)"
printf 'ops\nvmi123\n/home/ops\nyes\nyes\nyes\n' >"$T/probe"
rdk "$RD" doctor >"$T/out" 2>&1
check "server that reports no memory info: check is skipped quietly" "$([[ $? -eq 0 ]] && lacks "$T/out" 'Server memory'; echo $?)"
check "the probe asks the server for MemAvailable/MemTotal/SwapTotal" "$(has "$T/log" 'MemAvailable'; echo $?)"
printf 'ops\nvmi123\n/home/ops\nyes\nyes\nyes\n' >"$T/probe"

echo "Path mapping (Files → server)"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"; installed_ok; mount_stub
RD=$H/.local/bin/remote-dev
H=$T/home; RD=$H/.local/bin/remote-dev
check "folder → /srv/odoo/custom-addons" "$([[ $(rdk "$RD" path "$H/DEV-SERVER/odoo/custom-addons") == /srv/odoo/custom-addons ]]; echo $?)"
check "mount root → /srv"                 "$([[ $(rdk "$RD" path "$H/DEV-SERVER") == /srv ]]; echo $?)"
touch "$H/DEV-SERVER/odoo/file.py"
check "a file maps to its parent folder"  "$([[ $(rdk "$RD" path "$H/DEV-SERVER/odoo/file.py") == /srv/odoo ]]; echo $?)"
check "'..' segments are normalised"      "$([[ $(rdk "$RD" path "$H/DEV-SERVER/odoo/custom-addons/../custom-addons") == /srv/odoo/custom-addons ]]; echo $?)"
mkdir -p "$H/DEV-SERVER/my addons/it's"
check "spaces and quotes survive"         "$([[ $(rdk "$RD" path "$H/DEV-SERVER/my addons/it's") == "/srv/my addons/it's" ]]; echo $?)"
rdk "$RD" path "$T" >"$T/out" 2>&1; check "outside the mount is rejected" "$([[ $? -ne 0 ]]; echo $?)"
check "…with a clear message"             "$(has "$T/out" 'outside the mount point'; echo $?)"
check "no argument + not in mount → default project" "$([[ $(cd "$T" && rdk "$RD" path) == /srv/odoo/custom-addons ]]; echo $?)"
check "no argument inside mount → current dir" "$([[ $(cd "$H/DEV-SERVER/odoo" && rdk "$RD" path) == /srv/odoo ]]; echo $?)"
: >"$T/mounts"
rdk "$RD" path "$H/DEV-SERVER/odoo" >"$T/out" 2>&1; check "unmounted mount point is reported" "$(has "$T/out" 'not mounted'; echo $?)"
mount_stub

echo "Right-click actions (Nautilus)"
S="$H/.local/share/nautilus/scripts"
mv "$T/stubs/antigravity-ide" "$T/stubs/antigravity-ide-snap.antigravity-ide"
: >"$T/log"
rdk NAUTILUS_SCRIPT_SELECTED_FILE_PATHS="$H/DEV-SERVER/odoo/custom-addons"$'\n' "$S/Open in Antigravity (Remote)" >"$T/out" 2>&1; rc=$?
check "Antigravity Snap opens the selected folder over SSH" "$([[ $rc == 0 ]] && has "$T/log" "$(qs antigravity-ide-snap.antigravity-ide --new-window --remote ssh-remote+dev-server /srv/odoo/custom-addons)"; echo $?)"
mv "$T/stubs/antigravity-ide-snap.antigravity-ide" "$T/stubs/antigravity-ide"
: >"$T/log"
rdk NAUTILUS_SCRIPT_SELECTED_FILE_PATHS="$H/DEV-SERVER/odoo/custom-addons"$'\n' "$S/Open in VS Code (Remote)" >"$T/out" 2>&1
check "code: opens Remote-SSH on the right folder" "$(has "$T/log" "$(qs code --new-window --remote ssh-remote+dev-server /srv/odoo/custom-addons)"; echo $?)"
: >"$T/log"
rdk NAUTILUS_SCRIPT_SELECTED_FILE_PATHS="$H/DEV-SERVER/odoo/custom-addons"$'\n' "$S/Open Remote Terminal Here" >"$T/out" 2>&1
check "terminal: launches ptyxis"        "$(has "$T/log" 'ptyxis -- bash -c'; echo $?)"
check "terminal: ssh to the right host"  "$(has "$T/log" 'remote-dev dev-server'; echo $?)"
check "terminal: cd to the right folder" "$(has "$T/log" 'cd\ --\ /srv/odoo/custom-addons'; echo $?)"
: >"$T/log"
rdk NAUTILUS_SCRIPT_CURRENT_URI="file://$H/DEV-SERVER/my%20addons" "$S/Open in VS Code (Remote)" >"$T/out" 2>&1
check "empty selection uses the open folder (URI-decoded)" "$(has "$T/log" "$(qs code --new-window --remote ssh-remote+dev-server '/srv/my addons')"; echo $?)"
: >"$T/log"
rdk NAUTILUS_SCRIPT_SELECTED_FILE_PATHS="$T"$'\n' "$S/Open in VS Code (Remote)" >"$T/out" 2>&1; rc=$?
check "outside the mount: fails, nothing launched" "$([[ $rc -ne 0 ]] && lacks "$T/log" '--remote'; echo $?)"
check "…and shows an error dialog"       "$(has "$T/log" 'zenity --error'; echo $?)"
: >"$T/log"; : >"$T/exts"
rdk NAUTILUS_SCRIPT_SELECTED_FILE_PATHS="$H/DEV-SERVER"$'\n' "$S/Open in VS Code (Remote)" >"$T/out" 2>&1; rc=$?
check "missing extension is reported, not ignored" "$([[ $rc -ne 0 ]] && has "$T/out" 'Remote - SSH'; echo $?)"

echo "CLI"
: >"$T/log"; echo ms-vscode-remote.remote-ssh >"$T/exts"
rdk "$RD" code >"$T/out" 2>&1
check "code (default project)" "$(has "$T/log" "$(qs code --new-window --remote ssh-remote+dev-server /srv/odoo/custom-addons)"; echo $?)"
: >"$T/log"
rdk "$RD" code -r /srv/odoo >"$T/out" 2>&1
check "code -r REMOTE_PATH" "$(has "$T/log" "$(qs code --new-window --remote ssh-remote+dev-server /srv/odoo)"; echo $?)"
rdk "$RD" code -r relative >"$T/out" 2>&1; check "-r needs an absolute path" "$([[ $? -ne 0 ]]; echo $?)"
: >"$T/log"
rdk "$RD" run -- docker compose ps >"$T/out" 2>&1
check "run: cd + command, quoted" "$(has "$T/log" "$(qs dev-server 'cd -- /srv/odoo/custom-addons && docker compose ps ')"; echo $?)"
: >"$T/log"
mkdir -p "$T/work dir"
rdk "$RD" run -r "$T/work dir" -- printf '%s|' 'a b' 'c;d' '$HOME' "it's" >"$T/out" 2>&1
check "run: sent command executes with arguments intact" "$([[ $(cd / && bash -c "$(cat "$T/log.last")") == 'a b|c;d|$HOME|it'"'"'s|' ]]; echo $?)"
check "run: it ran inside the requested folder" "$([[ $(rdk "$RD" run -r "$T/work dir" -- pwd >/dev/null 2>&1; cd / && bash -c "$(cat "$T/log.last")") == "$T/work dir" ]]; echo $?)"
rdk "$RD" run >"$T/out" 2>&1; check "run without a command fails" "$([[ $? -ne 0 ]]; echo $?)"
rdk "$RD" bogus >"$T/out" 2>&1; check "unknown command exits 2" "$([[ $? -eq 2 ]]; echo $?)"
check "REMOTE_DEV_DRY_RUN prints instead of launching" "$(: >"$T/log"; rdk REMOTE_DEV_DRY_RUN=1 "$RD" term >"$T/out" 2>&1; has "$T/out" '[dry-run]' && lacks "$T/log" ptyxis; echo $?)"
check "REMOTE_DEV_TERMINAL overrides the terminal" "$(printf '#!/bin/sh\necho "xterm $*" >>"$STUB_LOG"\n' >"$T/stubs/xterm"; chmod +x "$T/stubs/xterm"; : >"$T/log"; rdk REMOTE_DEV_TERMINAL=xterm "$RD" term >"$T/out" 2>&1; has "$T/log" 'xterm -e bash -c'; echo $?)"
check "version" "$([[ $(rdk "$RD" version) == remote-dev-kit* ]]; echo $?)"

echo "code wrapper (a folder from the mount must never open as a LOCAL window)"
echo ms-vscode-remote.remote-ssh >"$T/exts"
CODE=$H/.local/bin/code
shim() { rdk PATH="$H/.local/bin:$T/stubs:/usr/bin:/bin" "$@"; }
WANT=$(qs code --new-window --remote ssh-remote+dev-server /srv/odoo/custom-addons)
: >"$T/log"; shim "$CODE" "$H/DEV-SERVER/odoo/custom-addons" >"$T/out" 2>&1
check "code <mount folder> → Remote-SSH" "$(has "$T/log" "$WANT"; echo $?)"
check "…exactly once (no wrapper loop)" "$([[ $(grep -c -- '--remote' "$T/log") == 1 ]]; echo $?)"
check "…and explains what happened" "$(has "$T/out" 'opening it through Remote-SSH'; echo $?)"
: >"$T/log"; (cd "$H/DEV-SERVER/odoo/custom-addons" && shim "$CODE" . >"$T/out" 2>&1)
check "code .  inside the mount → Remote-SSH" "$(has "$T/log" "$WANT"; echo $?)"
: >"$T/log"; shim "$CODE" --new-window "$H/DEV-SERVER/odoo/custom-addons" >"$T/out" 2>&1
check "harmless flags (--new-window) don't change that" "$(has "$T/log" "$WANT"; echo $?)"
: >"$T/log"; shim "$CODE" "$H/DEV-SERVER/odoo/file.py" >"$T/out" 2>&1
check "a file in the mount opens its folder remotely" "$(has "$T/log" "$(qs code --new-window --remote ssh-remote+dev-server /srv/odoo)"; echo $?)"
mkdir -p "$T/elsewhere"
: >"$T/log"; shim "$CODE" "$T/elsewhere" >"$T/out" 2>&1
check "a folder outside the mount goes straight to the real code" "$([[ $(grep -c '^code ' "$T/log") == 1 ]] && has "$T/log" "$(qs code "$T/elsewhere")" && lacks "$T/log" '--remote'; echo $?)"
: >"$T/log"; shim "$CODE" "$H/DEV-SERVER/odoo" "$T/elsewhere" >"$T/out" 2>&1
check "mixed arguments are passed through untouched" "$(lacks "$T/log" '--remote'; echo $?)"
: >"$T/log"; shim REMOTE_DEV_LOCAL=1 "$CODE" "$H/DEV-SERVER/odoo" >"$T/out" 2>&1
check "REMOTE_DEV_LOCAL=1 opens locally on purpose" "$(has "$T/log" "$(qs code "$H/DEV-SERVER/odoo")" && lacks "$T/log" '--remote'; echo $?)"
: >"$T/log"; shim "$CODE" --wait "$H/DEV-SERVER/odoo" >"$T/out" 2>&1
check "--wait (git editor use) stays local" "$(lacks "$T/log" '--remote'; echo $?)"
: >"$T/log"; shim "$CODE" --install-extension foo.bar >"$T/out" 2>&1
check "extension management is passed through" "$(has "$T/log" "$(qs code --install-extension foo.bar)"; echo $?)"
: >"$T/log"; shim "$CODE" --diff "$H/DEV-SERVER/odoo/a" "$H/DEV-SERVER/odoo/b" >"$T/out" 2>&1
check "--diff is passed through" "$(lacks "$T/log" '--remote'; echo $?)"
: >"$T/mounts"
: >"$T/log"; shim "$CODE" "$H/DEV-SERVER/odoo" >"$T/out" 2>&1
check "mount not active: plain local path, passed through" "$(lacks "$T/log" '--remote'; echo $?)"
mount_stub
: >"$T/log"; rdk "$RD" doctor >"$T/out" 2>&1
check "doctor warns the wrapper isn't first in PATH" "$(has "$T/out" 'wrapper is not first in PATH'; echo $?)"
rdk PATH="$H/.local/bin:$T/stubs:/usr/bin:/bin" "$RD" doctor >"$T/out" 2>&1
check "doctor confirms the wrapper when it is first" "$(has "$T/out" 'wrapper active'; echo $?)"

echo "Mount / unmount"
: >"$T/mounts"; : >"$T/log"; rm -rf "$H/DEV-SERVER"; mkdir -p "$H/DEV-SERVER"
rdk "$RD" mount >"$T/out" 2>&1; rc=$?
check "mount exits 0" $rc
check "sshfs called with reconnect + keepalive" "$(has "$T/log" 'reconnect' && has "$T/log" 'ServerAliveInterval=15' && has "$T/log" 'ServerAliveCountMax=3'; echo $?)"
: >"$T/log"
rdk "$RD" mount >"$T/out" 2>&1
check "mounting twice is a no-op" "$(lacks "$T/log" 'sshfs '; echo $?)"
rdk "$RD" umount >"$T/out" 2>&1; check "umount exits 0" $?
check "umount calls fusermount3 -u" "$(has "$T/log" 'fusermount3 -u'; echo $?)"
rm -rf "$H/DEV-SERVER"; mkdir -p "$H/DEV-SERVER"; echo "stray" >"$H/DEV-SERVER/stray.txt"; : >"$T/mounts"; : >"$T/log"
rdk "$RD" mount >"$T/out" 2>&1; rc=$?
check "non-empty mount point is refused" "$([[ $rc -ne 0 ]] && lacks "$T/log" 'sshfs '; echo $?)"
rm -f "$H/DEV-SERVER/stray.txt"
: >"$T/log"
rdk "$RD" mount --foreground >"$T/out" 2>&1
check "--foreground adds -f and BatchMode" "$([[ -n $(grep -F ' -f' "$T/log") ]] && has "$T/log" 'BatchMode=yes'; echo $?)"

echo "Doctor"
mount_stub; echo ms-vscode-remote.remote-ssh >"$T/exts"
rdk "$RD" doctor >"$T/out" 2>&1; rc=$?
check "healthy setup passes" $rc
check "…and says so" "$(has "$T/out" 'All good'; echo $?)"
rdk STUB_SSH_RC=255 "$RD" doctor >"$T/out" 2>&1; rc=$?
check "unreachable server fails" "$([[ $rc -ne 0 ]]; echo $?)"
check "…with a hint" "$(has "$T/out" 'ssh-copy-id'; echo $?)"
printf 'ops\nvmi123\n/home/ops\nno\nno\n' >"$T/probe"
rdk "$RD" doctor >"$T/out" 2>&1; rc=$?
check "missing folder / curl are reported" "$([[ $rc -ne 0 ]] && has "$T/out" 'folder missing' && has "$T/out" 'Neither curl nor wget'; echo $?)"
printf 'ops\nvmi123\n/home/ops\nyes\nyes\n' >"$T/probe"
: >"$T/exts"
rdk "$RD" doctor >"$T/out" 2>&1; check "missing VS Code extension is reported" "$(has "$T/out" 'extension missing'; echo $?)"

echo "Migration from the earlier manual setup"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"; H=$T/home
mkdir -p "$H/.local/bin" "$H/.local/share/nautilus/scripts" "$H/.local/share/applications"
printf '#!/usr/bin/env bash\n# nautilus-contabo-open old\n' >"$H/.local/bin/nautilus-contabo-open"
printf '#!/usr/bin/env bash\n# Opens a terminal window that is already SSHd into the Odoo custom-addons\nSSH_HOST="dev-server"\n' >"$H/.local/bin/contabo-odoo-terminal"
printf '#!/bin/sh\necho my own tool\n' >"$H/.local/bin/unrelated-tool"
printf '#!/usr/bin/env bash\nexec "$HOME/.local/bin/nautilus-contabo-open" code\n' >"$H/.local/share/nautilus/scripts/Open in VS Code (Remote)"
printf '#!/bin/sh\n# somebody else'"'"'s script\n' >"$H/.local/share/nautilus/scripts/Open Remote Terminal Here"
installed_ok --no-mount
check "without --migrate the old nautilus script is skipped" "$(has "$H/.local/share/nautilus/scripts/Open in VS Code (Remote)" 'nautilus-contabo-open'; echo $?)"
check "…and it says how to migrate" "$(has "$T/install.out" '--migrate'; echo $?)"
installed_ok --no-mount --migrate
check "--migrate replaces the old script" "$(has "$H/.local/share/nautilus/scripts/Open in VS Code (Remote)" 'X-Managed-By=remote-dev-kit'; echo $?)"
check "old helper moved to a backup folder" "$([[ ! -e $H/.local/bin/nautilus-contabo-open && -n $(find "$H/.local/share/remote-dev-kit" -name nautilus-contabo-open) ]]; echo $?)"
check "old terminal helper (no filename hint in content) also moved" "$([[ ! -e $H/.local/bin/contabo-odoo-terminal && -n $(find "$H/.local/share/remote-dev-kit" -name contabo-odoo-terminal) ]]; echo $?)"
check "unrelated files in ~/.local/bin untouched" "$([[ -f $H/.local/bin/unrelated-tool ]]; echo $?)"
check "a foreign script is NOT overwritten without --force" "$(has "$H/.local/share/nautilus/scripts/Open Remote Terminal Here" "somebody else"; echo $?)"
installed_ok --no-mount --force
check "--force replaces it (backed up)" "$(has "$H/.local/share/nautilus/scripts/Open Remote Terminal Here" 'X-Managed-By=remote-dev-kit'; echo $?)"

echo "Autostart"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"; H=$T/home
rdk "$ROOT/install.sh" --yes --host dev-server --remote-root /srv --project odoo/custom-addons --label "Contabo Odoo" --autostart >"$T/install.out" 2>&1
check "unit written" "$(has "$H/.config/systemd/user/remote-dev-mount-dev-server.service" 'mount --foreground'; echo $?)"
check "systemctl enable --now called" "$(has "$T/log" 'enable --now remote-dev-mount-dev-server.service'; echo $?)"
check "no direct mount when autostart is used" "$(lacks "$T/log" 'sshfs '; echo $?)"

echo "Uninstall"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"; H=$T/home
rdk "$ROOT/install.sh" --yes --no-mount --no-vscode --host box2 --hostname 203.0.113.9 --user dev --remote-root /srv >"$T/out" 2>&1
printf '#!/bin/sh\n# mine\n' >"$H/.local/share/nautilus/scripts/My Own Script"
rdk "$H/.local/bin/remote-dev" uninstall --yes >"$T/out" 2>&1; rc=$?
check "exit 0" $rc
check "symlink removed"          "$([[ ! -e $H/.local/bin/remote-dev && ! -L $H/.local/bin/remote-dev ]]; echo $?)"
check "code wrapper removed"     "$([[ ! -e $H/.local/bin/code && ! -L $H/.local/bin/code ]]; echo $?)"
check "guard extension uninstalled" "$(has "$T/log" '--uninstall-extension remote-dev-kit.remote-dev-guard' && lacks "$T/exts" 'remote-dev-guard'; echo $?)"
check "launchers removed"        "$([[ ! -e $H/.local/share/applications/remote-dev-box2-terminal.desktop ]]; echo $?)"
check "right-click scripts removed" "$([[ ! -e "$H/.local/share/nautilus/scripts/Open in VS Code (Remote)" ]]; echo $?)"
check "someone else's script kept" "$([[ -f "$H/.local/share/nautilus/scripts/My Own Script" ]]; echo $?)"
check "config kept without --purge" "$([[ -f $H/.config/remote-dev-kit/servers/box2.conf ]]; echo $?)"
check "ssh host block kept without --purge" "$(has "$H/.ssh/config" 'Host box2'; echo $?)"
rdk "$ROOT/uninstall.sh" --yes --purge >"$T/out" 2>&1
check "--purge removes the config"     "$([[ ! -e $H/.config/remote-dev-kit/servers/box2.conf && ! -e $H/.config/remote-dev-kit/default ]]; echo $?)"
check "--purge removes only our SSH block" "$(lacks "$H/.ssh/config" 'Host box2'; echo $?)"
check "…and keeps the user's own entry"   "$(has "$H/.ssh/config" 'Host dev-server'; echo $?)"

echo "VS Code profiles (extensions are per profile; the guard must be where the user works)"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"; H=$T/home; RD=$H/.local/bin/remote-dev
echo vs-profile >"$T/profiles"
installed_ok --vscode-profile vs-profile; rc=$?
check "install with --vscode-profile exits 0" $rc
check "config stores the profile"                 "$(has "$H/.config/remote-dev-kit/servers/dev-server.conf" 'VSCODE_PROFILE="vs-profile"'; echo $?)"
check "Remote-SSH installed into the profile"     "$(has "$T/exts.vs-profile" 'ms-vscode-remote.remote-ssh'; echo $?)"
check "guard installed into the profile"          "$(has "$T/exts.vs-profile" 'remote-dev-kit.remote-dev-guard'; echo $?)"
check "guard installed into the default profile too" "$(has "$T/exts" 'remote-dev-kit.remote-dev-guard'; echo $?)"
mount_stub
: >"$T/log"; rdk "$RD" code >"$T/out" 2>&1
check "remote-dev code opens in that profile" "$(has "$T/log" "$(qs code --profile vs-profile --new-window --remote ssh-remote+dev-server /srv/odoo/custom-addons)"; echo $?)"
: >"$T/log"; rdk PATH="$H/.local/bin:$T/stubs:/usr/bin:/bin" "$H/.local/bin/code" "$H/DEV-SERVER/odoo" >"$T/out" 2>&1
check "the code wrapper uses the profile too" "$(has "$T/log" "$(qs code --profile vs-profile --new-window --remote ssh-remote+dev-server /srv/odoo)"; echo $?)"
rdk "$RD" doctor >"$T/out" 2>&1; rc=$?
check "doctor is happy" $rc
check "…and reports the guard in that profile" "$(has "$T/out" "Remote Dev Guard extension (profile 'vs-profile')"; echo $?)"
: >"$T/exts.vs-profile"
rdk "$RD" doctor >"$T/out" 2>&1; rc=$?
check "doctor flags Remote-SSH missing in the profile" "$([[ $rc -ne 0 ]] && has "$T/out" "missing in the profile 'vs-profile'"; echo $?)"
: >"$T/profiles"
rdk "$RD" code >"$T/out" 2>&1; rc=$?
check "a vanished profile is reported clearly" "$([[ $rc -ne 0 ]] && has "$T/out" 'does not exist'; echo $?)"
echo vs-profile >"$T/profiles"; echo ms-vscode-remote.remote-ssh >"$T/exts.vs-profile"; echo remote-dev-kit.remote-dev-guard >>"$T/exts.vs-profile"
: >"$T/log"; rdk "$RD" uninstall --yes >"$T/out" 2>&1
check "uninstall removes the guard from the profile" "$(has "$T/log" '--uninstall-extension remote-dev-kit.remote-dev-guard --profile vs-profile' && lacks "$T/exts.vs-profile" 'remote-dev-guard'; echo $?)"
echo "VS Code profiles: remote-dev guard"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"; H=$T/home; RD=$H/.local/bin/remote-dev
mkdir -p "$H/.config/Code/User/globalStorage"
printf '{"userDataProfiles":[{"name":"vs-profile","location":"a"},{"name":"Java","location":"b"}]}' >"$H/.config/Code/User/globalStorage/storage.json"
printf 'vs-profile\nJava\n' >"$T/profiles"
installed_ok --no-mount --vscode-profile vs-profile
rdk "$RD" guard status >"$T/out" 2>&1
check "guard status: installed in default + configured profile" "$(has "$T/out" "default profile" && has "$T/out" "profile 'vs-profile'" && lacks "$T/out" "NOT installed"; echo $?)"
: >"$T/log"; rdk "$RD" guard install --all >"$T/out" 2>&1; rc=$?
check "guard install --all exits 0" $rc
check "…installed into every existing profile" "$(has "$T/exts.Java" 'remote-dev-kit.remote-dev-guard' && has "$T/exts.vs-profile" 'remote-dev-kit.remote-dev-guard'; echo $?)"
rdk "$RD" guard install ghost >"$T/out" 2>&1
check "a profile that does not exist is skipped with a warning" "$(has "$T/out" "does not exist"; echo $?)"
rdk "$RD" guard uninstall Java >"$T/out" 2>&1
check "guard uninstall NAME removes it only there" "$(lacks "$T/exts.Java" 'remote-dev-guard' && has "$T/exts.vs-profile" 'remote-dev-guard'; echo $?)"
rdk "$RD" guard status >"$T/out" 2>&1; check "status still reports the other profile as installed" "$(has "$T/out" "Guard installed in the profile 'vs-profile'"; echo $?)"
rdk "$RD" guard bogus >"$T/out" 2>&1; check "unknown guard action fails" "$([[ $? -ne 0 ]]; echo $?)"

new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"
installed_ok --vscode-profile nope >"$T/x" 2>&1; rc=$?
check "an unknown profile makes the installer stop" "$([[ $rc -ne 0 ]] && has "$T/install.out" 'does not exist'; echo $?)"
installed_ok --vscode-profile 'a$b' >"$T/x" 2>&1; check "a profile name with \$ is rejected" "$([[ $? -ne 0 ]]; echo $?)"

echo "Write access on the server (Permission denied in ~/DEV-SERVER)"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"; H=$T/home; RD=$H/.local/bin/remote-dev
installed_ok >/dev/null 2>&1; mount_stub
acc() { printf '%s\n' "$@" >"$T/access"; }
ME=$(id -un); MG=$(id -gn)
acc /srv root:root drwxr-xr-x no ops ops password yes /home/ops
rdk "$RD" access status >"$T/out" 2>&1; rc=$?
check "status: reports a read-only folder and its owner" "$([[ $rc -eq 0 ]] && has "$T/out" 'can NOT write' && has "$T/out" 'root:root'; echo $?)"
check "…and says how to fix it" "$(has "$T/out" 'remote-dev access grant'; echo $?)"
rdk "$RD" access check >/dev/null 2>&1; check "check: exit 1 when read-only" "$([[ $? -eq 1 ]]; echo $?)"
acc /srv ops:ops drwxr-xr-x yes ops ops password yes /home/ops
rdk "$RD" access check >/dev/null 2>&1; check "check: exit 0 when writable" $?
rdk "$RD" access status >"$T/out" 2>&1; check "status: reports a writable folder" "$(has "$T/out" 'can write here'; echo $?)"
: >"$T/access"; rdk "$RD" access check >/dev/null 2>&1; check "check: exit 2 when the server's answer is unusable" "$([[ $? -eq 2 ]]; echo $?)"

acc /srv root:root drwxr-xr-x no ops ops password yes /home/ops
: >"$T/log"; rdk "$RD" access grant --dry-run >"$T/out" 2>&1; rc=$?
check "grant --dry-run: shows the plan, changes nothing" "$([[ $rc -eq 0 ]] && has "$T/out" 'About to change the OWNER' && lacks "$T/log" 'ssh -tt'; echo $?)"
check "…the plan names the undo" "$(has "$T/out" 'remote-dev access revoke'; echo $?)"
: >"$T/log"; rdk "$RD" access grant --yes >"$T/out" 2>&1; rc=$?
check "sudo needs a password but there is no terminal: refuses, runs nothing" "$([[ $rc -ne 0 ]] && has "$T/out" 'interactive terminal' && lacks "$T/log" 'ssh -tt'; echo $?)"
acc /srv root:root drwxr-xr-x no ops ops no yes /home/ops
rdk "$RD" access grant --yes >"$T/out" 2>&1; rc=$?
check "no sudo for the user: refuses and tells the admin command (without -R)" "$([[ $rc -ne 0 ]] && has "$T/out" 'sudo chown ops:ops /srv' && lacks "$T/out" 'chown -R'; echo $?)"
rdk "$RD" access grant --yes --recursive >"$T/out" 2>&1
check "…and with --recursive the advice does include -R" "$(has "$T/out" 'sudo chown -R ops:ops /srv'; echo $?)"
acc /etc root:root drwxr-xr-x no ops ops passwordless yes /home/ops
rdk "$RD" access grant --yes >"$T/out" 2>&1; rc=$?
check "system directory (/etc) is refused" "$([[ $rc -ne 0 ]] && has "$T/out" 'system directory'; echo $?)"
acc / root:root drwxr-xr-x no ops ops passwordless yes /home/ops
rdk "$RD" access grant --recursive --yes >"$T/out" 2>&1; check "/ is refused even with --recursive" "$([[ $? -ne 0 ]]; echo $?)"
acc /srv ops:ops drwxr-xr-x yes ops ops passwordless yes /home/ops
: >"$T/log"; rdk "$RD" access grant --yes >"$T/out" 2>&1
check "already owned and writable: nothing to do, no sudo" "$(has "$T/out" 'Nothing to do' && lacks "$T/log" 'ssh -tt'; echo $?)"
acc /srv root:root drwxr-xr-x no ops ops passwordless no /home/ops
rdk "$RD" access grant --yes >"$T/out" 2>&1; check "a file instead of a folder is refused" "$([[ $? -ne 0 ]]; echo $?)"
rdk "$RD" access bogus >"$T/out" 2>&1; check "unknown access action fails" "$([[ $? -ne 0 ]]; echo $?)"

# --- run the REAL server-side script locally (fake sudo that just runs the command) ---
mkdir -p "$T/fakebin" "$T/work/sub dir" "$T/state"; printf '#!/bin/sh\nexec "$@"\n' >"$T/fakebin/sudo"; chmod +x "$T/fakebin/sudo"
touch "$T/work/a b" "$T/work/sub dir/c" "$T/work/$(printf 'new\nline')"
acc "$T/work" "$ME:$MG" drwxr-xr-x no "$ME" "$MG" passwordless yes "$T/state"
: >"$T/log"; rdk "$RD" access grant --yes -r "$T/work" >"$T/out" 2>&1; rc=$?
check "grant (passwordless sudo): sends ssh -tt + sudo bash -c" "$([[ $rc -eq 0 ]] && has "$T/log" 'ssh -tt dev-server' && has "$T/log" 'sudo'; echo $?)"
SENT=$(cat "$T/log.sudo")
check "…the command carries the script as base64 (no quoting can break it)" "$(grep -q 'base64 -d' <<<"$SENT" && grep -q 'work' <<<"$SENT"; echo $?)"
OUT=$(PATH="$T/fakebin:$PATH" bash -c "$SENT" 2>&1); rc=$?
check "…and executing that exact command works end to end" "$([[ $rc -eq 0 && $OUT == *MANIFEST=* ]]; echo $?)"
M=$(sed -n 's/.*MANIFEST=//p' <<<"$OUT" | tr -d '\r' | head -n1)
check "…it saved a manifest of the previous owners (this folder only)" "$([[ -s $M && $(tr -cd '\0' <"$M" | wc -c) -eq 1 ]]; echo $?)"
mkdir -p "$T/fakebin2"; cp "$T/fakebin/sudo" "$T/fakebin2/sudo"
printf '#!/bin/sh\necho "chown $*" >>"%s/chown.log"\n' "$T" >"$T/fakebin2/chown"; chmod +x "$T/fakebin2/chown"
: >"$T/chown.log"; PATH="$T/fakebin2:$PATH" bash -c "$SENT" >/dev/null 2>&1
check "non-recursive grant: chown WITHOUT -R on the folder" "$(grep -qF -- "chown -h $ME:$MG -- $T/work" "$T/chown.log" && ! grep -qF -- "-R -h $ME:$MG" "$T/chown.log"; echo $?)"
: >"$T/log"; rdk "$RD" access grant --yes --recursive -r "$T/work" >"$T/out" 2>&1; rc=$?
SENT=$(cat "$T/log.sudo")
OUT=$(PATH="$T/fakebin:$PATH" bash -c "$SENT" 2>&1); rc2=$?
M2=$(sed -n 's/.*MANIFEST=//p' <<<"$OUT" | tr -d '\r' | head -n1)
: >"$T/chown.log"; PATH="$T/fakebin2:$PATH" bash -c "$SENT" >/dev/null 2>&1
check "recursive grant: chown -R on the folder" "$(grep -qF -- "chown -R -h $ME:$MG -- $T/work" "$T/chown.log"; echo $?)"
check "recursive grant runs and warns about services" "$([[ $rc -eq 0 && $rc2 -eq 0 ]] && has "$T/out" 'Services that run as their own user'; echo $?)"
check "recursive manifest lists every entry, odd names included (dir, 'a b', 'sub dir', c, newline file)" "$([[ $(tr -cd '\0' <"$M2" | wc -c) -eq 5 ]]; echo $?)"
: >"$T/log"; rdk "$RD" access revoke --yes --manifest "$M2" >"$T/out" 2>&1; rc=$?
SENT=$(cat "$T/log.sudo"); OUT=$(PATH="$T/fakebin:$PATH" bash -c "$SENT" 2>&1)
check "revoke restores every recorded entry without skipping any" "$([[ $rc -eq 0 && $OUT == *RESTORED=5* && $OUT != *skipped* ]]; echo $?)"
rdk "$RD" access revoke --yes >"$T/out" 2>&1; check "revoke with nothing saved says so instead of guessing" "$([[ $? -ne 0 ]] && has "$T/out" 'nothing to undo'; echo $?)"

printf 'ops\nvmi123\n/home/ops\nyes\nyes\nno\n' >"$T/probe"; mount_stub
rdk "$RD" doctor >"$T/out" 2>&1
check "doctor warns when the server folder is read-only" "$(has "$T/out" "cannot write in /srv" && has "$T/out" 'remote-dev access grant'; echo $?)"
printf 'ops\nvmi123\n/home/ops\nyes\nyes\nyes\n' >"$T/probe"
rdk "$RD" doctor >"$T/out" 2>&1; check "doctor confirms write access when present" "$(has "$T/out" "can write in /srv"; echo $?)"

echo "Installer: write access"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"
installed_ok >/dev/null 2>&1
check "writable folder: the installer just says so" "$(has "$T/install.out" 'can write in'; echo $?)"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"
printf '/srv\nroot:root\ndrwxr-xr-x\nno\nops\nops\npasswordless\nyes\n/home/ops\n' >"$T/access"
: >"$T/log"; installed_ok; rc=$?
check "read-only folder without --grant-access: warns, explains, changes nothing" "$([[ $rc -eq 0 ]] && has "$T/install.out" "Permission denied" && has "$T/install.out" 'remote-dev access grant' && lacks "$T/log" 'ssh -tt'; echo $?)"
check "…and explains that local sudo cannot help" "$(has "$T/install.out" 'sudo on THIS machine cannot help'; echo $?)"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"
printf '/srv\nroot:root\ndrwxr-xr-x\nno\nops\nops\npasswordless\nyes\n/home/ops\n' >"$T/access"
: >"$T/log"; installed_ok --grant-access; rc=$?
check "--grant-access runs the grant over ssh -tt with sudo" "$([[ $rc -eq 0 ]] && has "$T/log" 'ssh -tt dev-server' && has "$T/log" 'sudo'; echo $?)"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"
printf '/srv\nroot:root\ndrwxr-xr-x\nno\nops\nops\npasswordless\nyes\n/home/ops\n' >"$T/access"
: >"$T/log"; rdk "$ROOT/install.sh" --yes --dry-run --grant-access --host dev-server --remote-root /srv >"$T/out" 2>&1
check "dry run never touches permissions" "$(lacks "$T/log" 'ssh -tt'; echo $?)"

echo "Swap on the server (opt-in; a full server without swap SIGKILLs a VS Code window)"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"; H=$T/home; RD=$H/.local/bin/remote-dev
installed_ok >/dev/null 2>&1; mount_stub
sw() { printf '%s\n' "$@" >"$T/swap"; }   # total avail swap sudo disk pathstate marked user home active
sw 7941 531 0 password 50000 absent 0 ops /home/ops ""
rdk "$RD" swap status >"$T/out" 2>&1; rc=$?
check "status: tight memory + no swap is called out, with the fix" "$([[ $rc -eq 0 ]] && has "$T/out" '531 MB available' && has "$T/out" 'NO swap' && has "$T/out" 'remote-dev swap add'; echo $?)"
rdk "$RD" swap check >/dev/null 2>&1; check "check: exit 1 when memory is tight and there is no swap" "$([[ $? -eq 1 ]]; echo $?)"
sw 7941 531 4096 password 50000 active 1 ops /home/ops "/swapfile"
rdk "$RD" swap check >/dev/null 2>&1; check "check: exit 0 when swap exists" $?
rdk "$RD" swap status >"$T/out" 2>&1; check "status: reports the swap that is there" "$(has "$T/out" '4096 MB active (/swapfile)'; echo $?)"
sw 7941 4000 0 password 50000 absent 0 ops /home/ops ""
rdk "$RD" swap check >/dev/null 2>&1; check "check: exit 0 when there is plenty of free memory" $?
rdk STUB_SSH_RC=255 "$RD" swap check >/dev/null 2>&1; check "check: exit 2 when the server cannot be read" "$([[ $? -eq 2 ]]; echo $?)"

sw 7941 531 0 password 50000 absent 0 ops /home/ops ""
: >"$T/log"; rdk "$RD" swap add --dry-run >"$T/out" 2>&1; rc=$?
check "add --dry-run: shows the plan (file, fstab, undo), changes nothing" "$([[ $rc -eq 0 ]] && has "$T/out" 'About to add swap' && has "$T/out" '4096 MB' && has "$T/out" '/etc/fstab' && has "$T/out" 'remote-dev swap remove' && lacks "$T/log" 'ssh -tt'; echo $?)"
: >"$T/log"; rdk "$RD" swap add --yes >"$T/out" 2>&1; rc=$?
check "sudo needs a password but there is no terminal: refuses, runs nothing" "$([[ $rc -ne 0 ]] && has "$T/out" 'interactive terminal' && lacks "$T/log" 'ssh -tt'; echo $?)"
sw 7941 531 0 no 50000 absent 0 ops /home/ops ""
rdk "$RD" swap add --yes >"$T/out" 2>&1; rc=$?
check "no sudo for the user: refuses and gives the admin the exact commands" "$([[ $rc -ne 0 ]] && has "$T/out" 'sudo fallocate -l 4096M /swapfile' && has "$T/out" 'sudo swapon /swapfile'; echo $?)"
sw 7941 531 0 passwordless 3000 absent 0 ops /home/ops ""
rdk "$RD" swap add --yes >"$T/out" 2>&1; check "not enough free disk is refused (needs size + 2 GB margin)" "$([[ $? -ne 0 ]] && has "$T/out" 'Not enough free disk'; echo $?)"
sw 7941 531 0 passwordless 50000 file 0 ops /home/ops ""
rdk "$RD" swap add --yes >"$T/out" 2>&1; check "an existing file at the path is never overwritten" "$([[ $? -ne 0 ]] && has "$T/out" 'already exists'; echo $?)"
sw 7941 531 4096 passwordless 50000 absent 0 ops /home/ops "/other"
: >"$T/log"; rdk "$RD" swap add --yes >"$T/out" 2>&1
check "swap already present: nothing to do, no sudo" "$(has "$T/out" 'nothing to do' && lacks "$T/log" 'ssh -tt'; echo $?)"
sw 7941 531 0 passwordless 50000 absent 0 ops /home/ops ""
for bad in "--size 100M" "--size abc" "--size 0G" "--size 99999G" "--path a/b" "--path /a/../b" "--path /a/b/" "--bogus"; do
    rdk "$RD" swap add --yes --dry-run $bad >"$T/out" 2>&1; check "rejects bad input: swap add $bad" "$([[ $? -ne 0 ]]; echo $?)"
done
rdk "$RD" swap add --yes --dry-run --size 2G --path /var/swap2 >"$T/out" 2>&1
check "accepts --size 2G --path /var/swap2" "$(has "$T/out" '2048 MB' && has "$T/out" '/var/swap2'; echo $?)"
rdk "$RD" swap bogus >"$T/out" 2>&1; check "unknown swap action fails" "$([[ $? -ne 0 ]]; echo $?)"

# --- run the REAL server-side scripts locally against fake files and fake commands ---
FK=$T/fk; mkdir -p "$FK" "$T/sd"
printf '#!/bin/sh\nexec "$@"\n' >"$FK/sudo"
printf '#!/bin/sh\ntruncate -s "$2" "$3"\n' >"$FK/fallocate"
printf '#!/bin/sh\nfor a in "$@"; do case $a in of=*) f=${a#of=};; esac; done; : >"$f"; truncate -s 256M "$f"\n' >"$FK/dd"
printf '#!/bin/sh\nexit 0\n' >"$FK/mkswap"
printf '#!/bin/sh\n[ -e "$1" ] || exit 1\necho "$1 file 262144 0 -2" >>"$RDK_PROC_SWAPS"\n' >"$FK/swapon"
printf '#!/bin/sh\ngrep -vF "$1 " "$RDK_PROC_SWAPS" >"$RDK_PROC_SWAPS.n"; cat "$RDK_PROC_SWAPS.n" >"$RDK_PROC_SWAPS"\n' >"$FK/swapoff"
printf '#!/bin/sh\nprintf "Filesystem 1M-blocks Used Available Capacity Mounted on\\nx 100000 1 %%s 1%% /\\n" "${FAKE_FREE:-99999}"\n' >"$FK/df"
chmod +x "$FK"/*
SWP=$T/sd/swapfile
fresh_files() { printf 'UUID=abc / ext4 defaults 0 1\n' >"$T/fstab"; printf 'Filename Type Size Used Priority\n' >"$T/proc_swaps"; rm -f "$SWP" "$T/fstab.remote-dev-kit.bak"; }
fenv() { env RDK_FSTAB="$T/fstab" RDK_PROC_SWAPS="$T/proc_swaps" PATH="$FK:$PATH" "$@"; }
fresh_files
sw 7941 531 0 passwordless 50000 absent 0 ops /home/ops ""
: >"$T/log"; rdk "$RD" swap add --yes --size 256M --path "$SWP" >"$T/out" 2>&1; rc=$?
SENT=$(cat "$T/log.sudo")
check "add (passwordless sudo): sends ssh -tt + sudo bash -c with the script as base64" "$([[ $rc -eq 0 ]] && has "$T/log" 'ssh -tt dev-server' && grep -q 'sudo bash -c' <<<"$SENT" && grep -q 'base64 -d' <<<"$SENT"; echo $?)"
OUT=$(fenv bash -c "$SENT" 2>&1); rc=$?
check "…executing that exact command creates the swap file (600, 256 MB)" "$([[ $rc -eq 0 && $OUT == *SWAP=* && $(stat -c %a "$SWP") == 600 && $(stat -c %s "$SWP") -eq 268435456 ]]; echo $?)"
check "…activates it and records ONE marked line in fstab, keeping the rest" "$([[ $(grep -c '# remote-dev-kit' "$T/fstab") -eq 1 ]] && grep -qxF "$SWP none swap sw 0 0 # remote-dev-kit" "$T/fstab" && grep -q 'UUID=abc' "$T/fstab" && grep -q "^$SWP " "$T/proc_swaps"; echo $?)"
check "…and saves a backup of fstab first" "$([[ -s $T/fstab.remote-dev-kit.bak ]] && ! grep -q 'remote-dev-kit' "$T/fstab.remote-dev-kit.bak"; echo $?)"
OUT=$(fenv bash -c "$SENT" 2>&1); rc=$?
check "running it again is harmless (already active, still one fstab line)" "$([[ $rc -eq 0 && $OUT == *ALREADY_ACTIVE=* && $(grep -c '# remote-dev-kit' "$T/fstab") -eq 1 ]]; echo $?)"

fresh_files; printf 'precious' >"$SWP"
OUT=$(fenv bash -c "$SENT" 2>&1); rc=$?
check "script refuses to overwrite an existing file and leaves it untouched" "$([[ $rc -ne 0 && $(cat "$SWP") == precious && $(grep -c 'remote-dev-kit' "$T/fstab") -eq 0 ]]; echo $?)"
fresh_files
OUT=$(FAKE_FREE=1000 fenv bash -c "$SENT" 2>&1); rc=$?
check "script refuses when the disk is too small, creating nothing" "$([[ $rc -ne 0 && ! -e $SWP && $OUT == *'not enough free disk'* ]]; echo $?)"
fresh_files; mkdir -p "$T/fk2"; printf '#!/bin/sh\nexit 1\n' >"$T/fk2/swapon"; chmod +x "$T/fk2/swapon"
OUT=$(env RDK_FSTAB="$T/fstab" RDK_PROC_SWAPS="$T/proc_swaps" PATH="$T/fk2:$FK:$PATH" bash -c "$SENT" 2>&1); rc=$?
check "swapon fails: the half-made file is removed and fstab is untouched" "$([[ $rc -ne 0 && ! -e $SWP && $(grep -c 'remote-dev-kit' "$T/fstab") -eq 0 ]]; echo $?)"
fresh_files; mkdir -p "$T/fk3"; printf '#!/bin/sh\nexit 1\n' >"$T/fk3/fallocate"; chmod +x "$T/fk3/fallocate"
OUT=$(env RDK_FSTAB="$T/fstab" RDK_PROC_SWAPS="$T/proc_swaps" PATH="$T/fk3:$FK:$PATH" bash -c "$SENT" 2>&1); rc=$?
check "fallocate unavailable: falls back to dd and still works" "$([[ $rc -eq 0 && -s $SWP ]] && grep -q "^$SWP " "$T/proc_swaps"; echo $?)"

# remove: only what this tool created
sw 7941 531 4096 passwordless 50000 active 1 ops /home/ops "$SWP"
: >"$T/log"; rdk "$RD" swap remove --yes --path "$SWP" >"$T/out" 2>&1; rc=$?
SENTR=$(cat "$T/log.sudo")
check "remove: sends the sudo command" "$([[ $rc -eq 0 ]] && has "$T/log" 'ssh -tt dev-server'; echo $?)"
fenv bash -c "$SENT" >/dev/null 2>&1   # make sure it is there (active + marked) before removing
OUT=$(fenv bash -c "$SENTR" 2>&1); rc=$?
check "…removing deletes the file, deactivates it and drops only the marked fstab line" "$([[ $rc -eq 0 && $OUT == *REMOVED=* && ! -e $SWP ]] && ! grep -q 'remote-dev-kit' "$T/fstab" && grep -q 'UUID=abc' "$T/fstab" && ! grep -q "^$SWP " "$T/proc_swaps"; echo $?)"
fresh_files; printf 'not ours' >"$SWP"; printf '%s none swap sw 0 0\n' "$SWP" >>"$T/fstab"
OUT=$(fenv bash -c "$SENTR" 2>&1); rc=$?
check "remove refuses a swap file this tool did not create (no marker) and keeps it" "$([[ $rc -ne 0 && $(cat "$SWP") == 'not ours' && $OUT == *'not created by remote-dev-kit'* ]]; echo $?)"
sw 7941 531 4096 passwordless 50000 active 0 ops /home/ops "/swapfile"
rdk "$RD" swap remove --yes >"$T/out" 2>&1; check "remove: the CLI refuses when the server has no marked swap" "$([[ $? -ne 0 ]] && has "$T/out" 'did not add any swap'; echo $?)"
rdk "$RD" swap remove --yes --dry-run >"$T/out" 2>&1; check "remove --dry-run on an unmarked server also refuses" "$([[ $? -ne 0 ]]; echo $?)"

# the sizes parser
sizes_ok=1; for pair in "4G:4096" "4g:4096" "2048M:2048" "2048mb:2048" "256M:256" "1:1024" "08G:8192"; do
    got=$(bash -c "source '$ROOT/lib/common.sh'; swap_size_mb '${pair%%:*}'" 2>/dev/null); [[ $got == "${pair##*:}" ]] || { sizes_ok=0; echo "    swap_size_mb ${pair%%:*} gave '$got'"; }
done
check "size parser: 4G 4g 2048M 2048mb 256M 1 08G" "$((1 - sizes_ok))"

echo "Installer: swap"
sw 7941 4000 0 passwordless 50000 absent 0 ops /home/ops ""
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"; H=$T/home
installed_ok; check "plenty of memory: the installer says so and asks nothing" "$(has "$T/install.out" 'enough free memory'; echo $?)"
sw() { printf '%s\n' "$@" >"$T/swap"; }
sw 7941 531 0 passwordless 50000 absent 0 ops /home/ops ""
: >"$T/log"; installed_ok; rc=$?
check "tight + no swap, no flag: warns, does NOT run sudo, tells how to add it later" "$([[ $rc -eq 0 ]] && has "$T/install.out" 'NO swap' && has "$T/install.out" 'remote-dev swap add' && lacks "$T/log" 'ssh -tt'; echo $?)"
: >"$T/log"; installed_ok --add-swap --swap-size 512M; rc=$?
check "--add-swap: asks the server (ssh -tt + sudo) for the requested size" "$([[ $rc -eq 0 ]] && has "$T/log" 'ssh -tt dev-server' && has "$T/log" 'ssh -tt'; echo $?)"
installed_ok --swap-size 100M; check "an invalid --swap-size stops the installer" "$([[ $? -ne 0 ]]; echo $?)"
sw 7941 531 0 password 50000 absent 0 ops /home/ops ""
installed_ok --add-swap; rc=$?
check "--add-swap without a terminal and a sudo password: warns, does not fail the install" "$([[ $rc -eq 0 ]] && has "$T/install.out" 'Not added'; echo $?)"

echo "Multiple servers (unlimited servers side by side)"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"; H=$T/home; RD=$H/.local/bin/remote-dev
printf 'vs-profile\nJava\n' >"$T/profiles"
rdk "$ROOT/install.sh" --yes --host dev-server --remote-root /srv --project odoo/custom-addons --label "Server One" --autostart >"$T/out1" 2>&1; rc1=$?
rdk "$ROOT/install.sh" --yes --host box2 --hostname 203.0.113.9 --user dev --remote-root /opt --project proj/app --label "Box Two" --vscode-profile vs-profile --autostart >"$T/out2" 2>&1; rc2=$?
rdk "$ROOT/install.sh" --yes --host box3 --hostname 203.0.113.10 --user ops --remote-root /var/www --label "Box Three" --vscode-profile Java --no-mount >"$T/out3" 2>&1; rc3=$?
check "three servers install cleanly" "$([[ $rc1 -eq 0 && $rc2 -eq 0 && $rc3 -eq 0 ]]; echo $?)"
check "all three server configs exist" "$([[ -f $H/.config/remote-dev-kit/servers/dev-server.conf && -f $H/.config/remote-dev-kit/servers/box2.conf && -f $H/.config/remote-dev-kit/servers/box3.conf ]]; echo $?)"
check "per-server launchers exist and pass --server" "$(has "$H/.local/share/applications/remote-dev-dev-server-code.desktop" '--server dev-server code' && has "$H/.local/share/applications/remote-dev-box2-terminal.desktop" '--server box2 term' && has "$H/.local/share/applications/remote-dev-box3-code.desktop" '--server box3 code'; echo $?)"
check "per-server login mount units exist" "$([[ -f $H/.config/systemd/user/remote-dev-mount-dev-server.service && -f $H/.config/systemd/user/remote-dev-mount-box2.service ]]; echo $?)"
check "duplicate local mount point across servers is rejected" "$(rdk "$ROOT/install.sh" --yes --host box4 --hostname 203.0.113.11 --user ops --local-mount "$H/BOX2" --no-mount >"$T/dup" 2>&1; [[ $? -ne 0 ]] && has "$T/dup" 'already used by server'; echo $?)"

mount_stub
echo "box2:/opt/ fuse.sshfs $H/BOX2" >>"$T/mounts"
mkdir -p "$H/BOX2/proj/app"
rdk "$RD" servers >"$T/out" 2>&1; rc=$?
check "remote-dev servers lists all 3 and marks default" "$([[ $rc -eq 0 ]] && grep -qE '^\* dev-server ' "$T/out" && grep -qE '^  box2 ' "$T/out" && grep -qE '^  box3 ' "$T/out"; echo $?)"

# Path-based auto-selection & code-shim & Nautilus across servers
check "path inside server 1 mount → server 1" "$([[ $(rdk "$RD" path "$H/DEV-SERVER/odoo/custom-addons") == /srv/odoo/custom-addons ]]; echo $?)"
check "path inside server 2 mount → server 2" "$([[ $(rdk "$RD" path "$H/BOX2/proj/app") == /opt/proj/app ]]; echo $?)"
check "cd inside server 2 mount → server 2" "$([[ $(cd "$H/BOX2/proj" && rdk "$RD" path) == /opt/proj ]]; echo $?)"
: >"$T/log"; rdk PATH="$H/.local/bin:$T/stubs:/usr/bin:/bin" "$H/.local/bin/code" "$H/BOX2/proj/app" >"$T/out" 2>&1
check "code wrapper picks server 2 and its profile" "$(has "$T/log" "$(qs code --profile vs-profile --new-window --remote ssh-remote+box2 /opt/proj/app)"; echo $?)"
S="$H/.local/share/nautilus/scripts"
: >"$T/log"; rdk NAUTILUS_SCRIPT_SELECTED_FILE_PATHS="$H/BOX2/proj/app"$'\n' "$S/Open in VS Code (Remote)" >"$T/out" 2>&1
check "Nautilus opens server 2 with its profile" "$(has "$T/log" "$(qs code --profile vs-profile --new-window --remote ssh-remote+box2 /opt/proj/app)"; echo $?)"
: >"$T/log"; rdk NAUTILUS_SCRIPT_SELECTED_FILE_PATHS="$H/DEV-SERVER/odoo"$'\n' "$S/Open in VS Code (Remote)" >"$T/out" 2>&1
check "Nautilus opens server 1 with default profile" "$(has "$T/log" "$(qs code --new-window --remote ssh-remote+dev-server /srv/odoo)"; echo $?)"

mkdir -p "$H/BOX2/proj/my app"
: >"$T/log"
rdk NAUTILUS_SCRIPT_CURRENT_URI="file://$H/BOX2/proj/my%20app" "$S/Open in Antigravity (Remote)" >"$T/out" 2>&1; rc=$?
check "Nautilus opens Antigravity on server 2 even when the folder has spaces" "$([[ $rc == 0 ]] && has "$T/log" "$(qs antigravity-ide --new-window --remote ssh-remote+box2 '/opt/proj/my app')"; echo $?)"
: >"$T/log"
rdk NAUTILUS_SCRIPT_CURRENT_URI="file://$T" "$S/Open in Antigravity (Remote)" >"$T/out" 2>&1; rc=$?
check "Nautilus rejects Antigravity paths outside the configured mounts" "$([[ $rc != 0 ]] && lacks "$T/log" 'antigravity-ide --new-window'; echo $?)"

# Explicit --server, label matching, REMOTE_DEV_SERVER, unknown server
: >"$T/log"; rdk "$RD" --server box2 code >"$T/out" 2>&1
check "--server by alias works" "$(has "$T/log" "$(qs code --profile vs-profile --new-window --remote ssh-remote+box2 /opt/proj/app)"; echo $?)"
: >"$T/log"; rdk "$RD" --server "box two" code >"$T/out" 2>&1
check "--server by label (case-insensitive) works" "$(has "$T/log" "$(qs code --profile vs-profile --new-window --remote ssh-remote+box2 /opt/proj/app)"; echo $?)"
: >"$T/log"; rdk REMOTE_DEV_SERVER=box3 "$RD" code >"$T/out" 2>&1
check "REMOTE_DEV_SERVER works" "$(has "$T/log" "$(qs code --profile Java --new-window --remote ssh-remote+box3 /var/www)"; echo $?)"
rdk "$RD" --server missing code >"$T/out" 2>&1; check "unknown --server fails clearly" "$([[ $? -ne 0 ]] && has "$T/out" 'No server called'; echo $?)"

# default & --default & guard with no default
check "default prints dev-server" "$([[ $(rdk "$RD" default) == dev-server ]]; echo $?)"
rdk "$RD" default box2 >"$T/out" 2>&1
check "remote-dev default box2 switches default" "$([[ $(rdk "$RD" default) == box2 ]]; echo $?)"
: >"$T/log"; (cd "$T" && rdk "$RD" code >"$T/out" 2>&1)
check "command outside mounts now uses the new default (box2)" "$(has "$T/log" "$(qs code --profile vs-profile --new-window --remote ssh-remote+box2 /opt/proj/app)"; echo $?)"
rdk "$ROOT/install.sh" --yes --host box3 --default --no-mount --no-vscode >"$T/out" 2>&1
check "install.sh --default sets the default" "$([[ $(rdk "$RD" default) == box3 ]]; echo $?)"

# --all operations
: >"$T/log"; rdk "$RD" mount --all >"$T/out" 2>&1; rc=$?
check "mount --all mounts unmounted servers" "$([[ $rc -eq 0 ]] && has "$T/log" 'sshfs box3:/var/www'; echo $?)"
: >"$T/log"; rdk "$RD" umount --all >"$T/out" 2>&1; rc=$?
check "umount --all unmounts all mounted servers" "$([[ $rc -eq 0 ]] && has "$T/log" "fusermount3 -u $H/DEV-SERVER" && has "$T/log" "fusermount3 -u $H/BOX2"; echo $?)"
rdk "$RD" status --all >"$T/out" 2>&1; check "status --all covers all servers" "$(has "$T/out" 'Server dev-server' && has "$T/out" 'Server box2' && has "$T/out" 'Server box3'; echo $?)"
rdk "$RD" doctor --all >"$T/out" 2>&1; rc=$?
check "doctor --all checks all servers" "$([[ $rc -eq 0 ]] && has "$T/out" 'Server dev-server' && has "$T/out" 'Server box2' && has "$T/out" 'Server box3'; echo $?)"

# forget & no-default behavior
rdk "$RD" forget box3 --dry-run >"$T/out" 2>&1
check "forget --dry-run keeps box3" "$([[ -f $H/.config/remote-dev-kit/servers/box3.conf ]] && has "$T/out" 'Dry run'; echo $?)"
rdk "$RD" forget box3 --yes >"$T/out" 2>&1; rc=$?
check "forget --yes removes box3 config and launchers, keeps SSH alias and others" "$([[ $rc -eq 0 && ! -e $H/.config/remote-dev-kit/servers/box3.conf && ! -e $H/.local/share/applications/remote-dev-box3-code.desktop ]] && [[ -f $H/.config/remote-dev-kit/servers/dev-server.conf && -f $H/.config/remote-dev-kit/servers/box2.conf ]] && has "$H/.ssh/config" 'Host box3'; echo $?)"
(cd "$T" && rdk "$RD" code >"$T/out" 2>&1); rc=$?
check "with 2 servers and no default, outside-mount command asks user to pick" "$([[ $rc -ne 0 ]] && has "$T/out" 'remote-dev default'; echo $?)"
mount_stub
: >"$T/log"; (cd "$H/DEV-SERVER/odoo" && rdk "$RD" code >"$T/out" 2>&1)
check "…while inside a server mount it still auto-selects that server" "$(has "$T/log" "$(qs code --new-window --remote ssh-remote+dev-server /srv/odoo)"; echo $?)"
rdk "$RD" guard status >"$T/out" 2>&1; rc=$?
check "guard status succeeds even with multiple servers and no default" "$([[ $rc -eq 0 ]] && has "$T/out" "profile 'vs-profile'"; echo $?)"

# uninstall removes all servers
rdk "$ROOT/uninstall.sh" --yes --unmount --purge >"$T/out" 2>&1; rc=$?
check "uninstall --unmount --purge cleans all multi-server state and keeps user SSH entry" "$([[ $rc -eq 0 && ! -e $H/.config/remote-dev-kit && ! -e $H/.config/systemd/user/remote-dev-mount-dev-server.service && ! -e $H/.config/systemd/user/remote-dev-mount-box2.service && ! -e $H/.local/share/applications/remote-dev-dev-server-code.desktop && ! -e $H/.local/share/applications/remote-dev-box2-code.desktop ]] && has "$H/.ssh/config" 'Host dev-server'; echo $?)"

echo "Upgrade from v1.2 single-server layout"
new_sandbox; printf '%s' "$SSH_CFG_EXISTING" >"$T/home/.ssh/config"; H=$T/home; RD=$H/.local/bin/remote-dev
mkdir -p "$H/.config/remote-dev-kit" "$H/.config/systemd/user" "$H/.local/share/applications" "$H/.local/bin" "$H/.local/share/remote-dev-kit/bin"
cat >"$H/.config/remote-dev-kit/config" <<EOF
SSH_HOST="dev-server"
REMOTE_ROOT="/srv"
LOCAL_MOUNT="$H/DEV-SERVER"
PROJECT="odoo/custom-addons"
LABEL="Legacy Box"
MOUNT_OPTIONS=""
VSCODE_PROFILE=""
EOF
cat >"$H/.config/systemd/user/remote-dev-mount.service" <<EOF
# X-Managed-By=remote-dev-kit
[Service]
ExecStart=$H/.local/bin/remote-dev mount --foreground
EOF
: >"$T/log.enabled.remote-dev-mount.service"
printf '[Desktop Entry]\nName=Legacy Box Terminal\nX-Managed-By=remote-dev-kit\n' >"$H/.local/share/applications/remote-dev-terminal.desktop"
printf '[Desktop Entry]\nName=Legacy Box VS Code\nX-Managed-By=remote-dev-kit\n' >"$H/.local/share/applications/remote-dev-code.desktop"
ln -sfn "$ROOT/bin/remote-dev" "$H/.local/bin/remote-dev"
rdk "$RD" servers >"$T/out" 2>&1; check "legacy layout works read-only in servers" "$(has "$T/out" '* dev-server'; echo $?)"
rdk "$RD" doctor >"$T/out" 2>&1; check "doctor notes legacy format" "$(has "$T/out" 'old one-server format'; echo $?)"
rdk "$ROOT/install.sh" --yes --host box2 --hostname 203.0.113.9 --user dev --remote-root /opt --autostart >"$T/out" 2>&1; rc=$?
check "adding a second server upgrades the v1.2 server automatically" "$([[ $rc -eq 0 && ! -e $H/.config/remote-dev-kit/config && -f $H/.config/remote-dev-kit/servers/dev-server.conf && -f $H/.config/remote-dev-kit/servers/box2.conf ]]; echo $?)"
check "…migrated server keeps default, gets per-server launchers and mount service" "$([[ $(rdk "$RD" default) == dev-server ]] && has "$H/.local/share/applications/remote-dev-dev-server-terminal.desktop" 'Legacy Box Terminal' && [[ ! -e $H/.local/share/applications/remote-dev-terminal.desktop && ! -e $H/.config/systemd/user/remote-dev-mount.service && -f $H/.config/systemd/user/remote-dev-mount-dev-server.service && -f $H/.config/systemd/user/remote-dev-mount-box2.service ]]; echo $?)"

echo "Guard extension: packaging"
V=$(mktemp -d)
( source "$ROOT/lib/common.sh"; build_guard_vsix "$ROOT/vscode-guard" "$V/g.vsix" ) >/dev/null 2>&1; rc=$?
check "vsix is built" $rc
LISTING=$(unzip -Z1 "$V/g.vsix" 2>/dev/null)
for f in '[Content_Types].xml' extension.vsixmanifest extension/package.json extension/extension.js; do
    check "vsix contains $f" "$(grep -qxF -- "$f" <<<"$LISTING"; echo $?)"
done
REALCODE=$( ( source "$ROOT/lib/common.sh"; find_real_code && echo "$REAL_CODE" ) 2>/dev/null )
if [[ -n $REALCODE ]]; then
    timeout 90 "$REALCODE" --install-extension "$V/g.vsix" --extensions-dir "$V/ext" --user-data-dir "$V/ud" >"$V/install.out" 2>&1
    check "real VS Code accepts the vsix (temporary profile)" "$(timeout 60 "$REALCODE" --list-extensions --extensions-dir "$V/ext" --user-data-dir "$V/ud" 2>/dev/null | grep -qx 'remote-dev-kit.remote-dev-guard'; echo $?)"
else
    echo "  - skipped: no 'code' on this machine"
fi
rm -rf "$V"

echo "Guard extension: logic (mocked VS Code API)"
if command -v node >/dev/null 2>&1; then
    node "$ROOT/tests/guard.test.js" | sed '/^$/d'; check "guard.test.js (node)" "${PIPESTATUS[0]}"
elif [[ -x /snap/code/current/usr/share/code/code ]]; then
    ELECTRON_RUN_AS_NODE=1 /snap/code/current/usr/share/code/code "$ROOT/tests/guard.test.js" | sed '/^$/d'; check "guard.test.js (VS Code runtime)" "${PIPESTATUS[0]}"
else
    echo "  - skipped: neither node nor VS Code runtime available"
fi

echo "Guard extension: REAL VS Code in an isolated profile (opt-in: RDK_GUI_TESTS=1 — a window flashes for a few seconds)"
REALCODE=$( ( source "$ROOT/lib/common.sh"; find_real_code && echo "$REAL_CODE" ) 2>/dev/null )
if [[ ${RDK_GUI_TESTS:-0} == 1 && -n $REALCODE && -n ${DISPLAY:-}${WAYLAND_DISPLAY:-} ]]; then
    G=$(mktemp -d); mkdir -p "$G/ud/User" "$G/ext" "$G/folder"
    ( source "$ROOT/lib/common.sh"; build_guard_vsix "$ROOT/vscode-guard" "$G/g.vsix" ) >/dev/null 2>&1
    printf '#!/usr/bin/env bash\necho "stub called: $*" >>"%s/calls.log"\n' "$G" >"$G/stub"; chmod +x "$G/stub"
    printf '{"remoteDevGuard.command": "%s", "security.workspace.trust.enabled": true, "workbench.startupEditor": "none"}' "$G/stub" >"$G/ud/User/settings.json"
    "$REALCODE" --user-data-dir "$G/ud" --extensions-dir "$G/ext" --install-extension "$G/g.vsix" >/dev/null 2>&1
    ( timeout 90 "$REALCODE" --user-data-dir "$G/ud" --extensions-dir "$G/ext" --new-window "$G/folder" >/dev/null 2>&1 & )
    for _ in $(seq 1 30); do sleep 2; [[ -f $G/calls.log ]] && [[ $(wc -l <"$G/calls.log") -ge 2 ]] && break; done
    GLOG=$(find "$G/ud/logs" -iname '*Remote*Dev*Guard*' 2>/dev/null | head -1)
    check "guard activates in an UNTRUSTED (Restricted Mode) workspace" "$([[ -n $GLOG ]] && grep -q 'trusted=false' "$GLOG"; echo $?)"
    check "it asks remote-dev about the folder, then asks it to open it remotely" "$(grep -q "stub called: path $G/folder" "$G/calls.log" 2>/dev/null && grep -q "stub called: code $G/folder" "$G/calls.log"; echo $?)"
    for _ in $(seq 1 20); do pgrep -f "$G/ud" >/dev/null || break; sleep 1; done
    check "the local window really closes itself (the isolated VS Code exits)" "$(! pgrep -f "$G/ud" >/dev/null; echo $?)"
    pkill -f "$G/ud" 2>/dev/null; rm -rf "$G"
else
    echo "  - skipped (needs RDK_GUI_TESTS=1, a display and VS Code)"
fi

# ================================================================ summary ==
echo
if ((FAIL == 0)); then printf '%s %d passed\n' "$(green 'ALL TESTS PASSED:')" "$PASS"; exit 0
else printf '%s %d passed, %d failed\n' "$(red 'FAILURES:')" "$PASS" "$FAIL"; exit 1; fi
