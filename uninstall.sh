#!/usr/bin/env bash
# remote-dev-kit uninstaller. Only removes files that carry the remote-dev-kit marker.
set -euo pipefail

SRC_DIR=$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd)
if [[ -r $SRC_DIR/lib/common.sh ]]; then
    # shellcheck source=lib/common.sh
    source "$SRC_DIR/lib/common.sh"
else
    echo "uninstall: cannot find lib/common.sh next to this script" >&2
    exit 1
fi

PURGE=0 UNMOUNT=0

usage() {
    cat <<'EOF'
Usage: ./uninstall.sh [options]        (or: remote-dev uninstall [options])

Removes the remote-dev command, the `code` wrapper, the VS Code guard extension, launchers,
right-click actions and the login-mount service.
Files that were not created by remote-dev-kit are never touched.

  --unmount    also unmount the sshfs folder
  --purge      also delete the config file and the SSH host blocks the installer added
               (~/.ssh/config is backed up first)
  --dry-run    show what would be removed
  -y, --yes    don't ask
  -h, --help   this text

Not removed: the VS Code "Remote - SSH" extension, your SSH keys, backups of the earlier manual setup.
EOF
}

while (($#)); do
    case $1 in
        --unmount) UNMOUNT=1 ;;
        --purge)   PURGE=1 ;;
        --dry-run) DRY_RUN=1 ;;
        -y | --yes) ASSUME_YES=1 ;;
        -h | --help) usage; exit 0 ;;
        *) die "Unknown option: $1 (try --help)" ;;
    esac
    shift
done

if [[ $ASSUME_YES != 1 && $DRY_RUN != 1 ]] && is_tty; then
    want ASSUME_YES "Remove $RDK_NAME from this machine?" n || { info "Cancelled."; exit 0; }
fi

remove_managed() { # PATH
    if is_managed "$1"; then
        run rm -f -- "$1"
        ok "Removed $1"
    elif [[ -e $1 ]]; then
        warn "Kept $1 (not created by $RDK_NAME)"
    fi
}

step "Stopping the login-mount service"
unit="$RDK_SYSTEMD_DIR/remote-dev-mount.service"
if [[ -f $unit ]] && is_managed "$unit"; then
    if command -v systemctl >/dev/null 2>&1; then
        run systemctl --user disable --now remote-dev-mount.service 2>/dev/null || true
    fi
    run rm -f -- "$unit"
    command -v systemctl >/dev/null 2>&1 && run systemctl --user daemon-reload 2>/dev/null || true
    ok "Removed $unit"
else
    info "No service installed"
fi

if [[ $UNMOUNT == 1 ]]; then
    step "Unmounting"
    if [[ -f $RDK_CONFIG ]]; then
        load_config
        if is_mounted; then
            fuse_umount || fuse_umount z
            ok "Unmounted $LOCAL_MOUNT"
        else
            info "Not mounted"
        fi
    fi
fi

step "Removing launchers and right-click actions"
remove_managed "$RDK_APPS_DIR/remote-dev-terminal.desktop"
remove_managed "$RDK_APPS_DIR/remote-dev-code.desktop"
remove_managed "$RDK_NAUTILUS_DIR/Open in VS Code (Remote)"
remove_managed "$RDK_NAUTILUS_DIR/Open Remote Terminal Here"
command -v update-desktop-database >/dev/null 2>&1 && run update-desktop-database "$RDK_APPS_DIR" 2>/dev/null || true

step "Removing the VS Code protection"
shim="$RDK_BIN_DIR/code"
if [[ -L $shim && "$(readlink -f -- "$shim" 2>/dev/null || true)" == "$RDK_SHARE/bin/code-shim" ]]; then
    run rm -f -- "$shim"
    ok "Removed the code wrapper $shim"
elif [[ -e $shim ]]; then
    warn "Kept $shim (not ours)"
fi
if find_real_code; then
    CFG_VSCODE_PROFILE=""
    [[ ! -f $RDK_CONFIG ]] || read_config "$RDK_CONFIG" CFG_
    targets=("")
    [[ -z $CFG_VSCODE_PROFILE ]] || targets+=("$CFG_VSCODE_PROFILE")
    for t in "${targets[@]}"; do
        pa=(); [[ -z $t ]] || pa=(--profile "$t")
        exts=$("$REAL_CODE" --list-extensions "${pa[@]}" 2>/dev/null || true)
        if grep -qix -- "$RDK_GUARD_ID" <<<"$exts"; then
            run "$REAL_CODE" --uninstall-extension "$RDK_GUARD_ID" "${pa[@]}" >/dev/null 2>&1 || true
            ok "Removed the VS Code extension $RDK_GUARD_ID ($(profile_label "$t"))"
        fi
    done
fi

step "Removing the remote-dev command"
link="$RDK_BIN_DIR/remote-dev"
if [[ -L $link && "$(readlink -f -- "$link" 2>/dev/null || true)" == "$RDK_SHARE"/* ]]; then
    run rm -f -- "$link"
    ok "Removed $link"
elif [[ -e $link ]]; then
    warn "Kept $link (not ours)"
fi
if [[ -d $RDK_SHARE ]]; then
    # Keep backups of the earlier manual setup.
    run find "$RDK_SHARE" -mindepth 1 -maxdepth 1 ! -name 'backup-*' -exec rm -rf -- {} +
    run rmdir --ignore-fail-on-non-empty -- "$RDK_SHARE"
    ls -d "$RDK_SHARE"/backup-* >/dev/null 2>&1 && info "Backups kept in $RDK_SHARE"
fi

if [[ $PURGE == 1 ]]; then
    step "Purging configuration"
    if [[ -f $RDK_CONFIG ]]; then
        run rm -f -- "$RDK_CONFIG"
        run rmdir --ignore-fail-on-non-empty -- "$(dirname -- "$RDK_CONFIG")"
        ok "Removed $RDK_CONFIG"
    fi
    ssh_config_remove_blocks
else
    info "Config kept at $RDK_CONFIG (use --purge to delete it and the SSH host blocks)."
fi

echo
[[ $DRY_RUN == 1 ]] && info "Dry run — nothing was removed." || ok "Uninstalled. Restart Files to refresh its Scripts menu: nautilus -q"
exit 0
