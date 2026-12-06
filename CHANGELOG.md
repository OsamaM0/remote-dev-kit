# Changelog

## 1.3.0 — 2026-12-06

### Added
- **Unlimited servers side by side**: re-run `./install.sh` with a new SSH alias to add another server alongside existing ones. Each server gets its own config (`~/.config/remote-dev-kit/servers/<alias>.conf`), local mount point, application-menu launchers (`<Label> Terminal` / `<Label> VS Code`), and systemd login-mount service (`remote-dev-mount-<alias>.service`).
- **Automatic server selection**: commands inside a mount (`cd ~/SERVER-B/...`, `code .`, Files right-click scripts, `remote-dev path|code|term|shell|run`) automatically pick the server for that folder. Outside a mount, `--server NAME` (or `REMOTE_DEV_SERVER=NAME`) selects a server by alias or label, or it uses the default server.
- New commands: `remote-dev servers` (list servers, mount status, login mount, default), `remote-dev default [NAME]` (show/set default server), `remote-dev forget NAME [--yes]` (remove one server cleanly), and `--all` on `mount`, `umount`, `status`, and `doctor`.
- `--default` flag on `./install.sh` to make the installed server the default immediately.
- Seamless automatic upgrade from the v1.2 single-server layout (`config`, `remote-dev-mount.service`, `remote-dev-*.desktop`) when re-running `./install.sh` or adding a second server.

### Fixed
- Added `TimeoutStopSec=10` to the systemd login-mount unit so stopping or restarting a mount service does not wait 90 seconds on a lingering SSH ControlMaster socket.

## 1.2.1 — 2026-12-02

### Changed
- `README.md` is now short: how to install, and every question the installer asks with what to answer. The long guide (how it works, troubleshooting, command reference) moved to `docs/GUIDE.md`.

## 1.2.0 — 2026-12-01

### Fixed
- **The mounted folder disappeared after a restart** (and with it its entry in Files). A sshfs mount does not survive a reboot, and the login service was opt-in. The installer now sets it up by default: a systemd user service mounts the server at every login, retries every 10 s until the network and the server answer, and unmounts cleanly at logout. Opt out with `--no-autostart`.
- The installer waits for the mount to appear and says so if it does not, with the commands to look at the service.

### Added
- `remote-dev autostart [status|on|off]` to turn the login mount on or off later without re-running the installer. It never overwrites or removes a service file it did not create.
- `remote-dev doctor` reports whether the folder is mounted again after a restart, and the fix when it is not.
- 23 more tests (290 in total); the new ones fail on the previous code.

## 1.1.1 — 2026-11-29

### Fixed
- Installing for a **different server** no longer offers the previous server's alias, mount point, project and launcher label as defaults. A new server starts from generic defaults (the remote home folder, `~/ALIAS` as mount point, no default project, the alias as launcher label). Saved answers are reused only when the same alias is installed again, and the installer says when it is switching servers.
- The SSH alias question has no default in interactive mode, so pressing Enter can no longer re-select the previous server.
- The host list no longer shows an alias twice (the connection-sharing block repeats it).
- A y/n question now asks again on any other answer (for example a key typed with the wrong keyboard language) instead of treating it as "no".
- `remote-dev doctor` explains how to fix a missing default folder.

## 1.1.0 — 2026-11-29 (first public edition)

### Added
- **SSH connection sharing** (`ControlMaster`/`ControlPersist`) turned on by the installer for the host alias, in a marked block of `~/.ssh/config`. One handshake, then every `ssh`, terminal and VS Code step reuses it; fixes "Connecting with SSH timed out" on high-latency links even when the bandwidth is fine. Skip with `--no-multiplex`. Manage with `remote-dev speed status|on|off|reset`.
- **Swap on the server**: `remote-dev swap status|check|add|remove`, and the installer asks (or `--add-swap`, `--swap-size`) when the server is short of memory and has no swap. Uses `sudo` on the server; the password is typed in your terminal and never seen by the kit. Only a swap file the kit created can be removed.
- `remote-dev doctor` reports the server's free memory and swap, and whether connection sharing is on.
- README: new-server step by step, "Slow or timing out on a fast internet connection", "The first window dies when I open another one".
- LICENSE and CHANGELOG.

### Changed
- Examples, defaults and documentation no longer assume any particular server, user or project.
- Offline test-suite: 252 checks (stub `ssh`/`sshfs`/`code`, throw-away `HOME`; no server needed).

## 1.0.0 — 2026-11-29

- Installer/wizard, `remote-dev` CLI (`code`, `term`, `shell`, `run`, `path`, `mount`, `umount`, `doctor`), sshfs mount, Files (Nautilus) right-click actions, application-menu launchers.
- Remote Dev Guard VS Code extension and the `code` wrapper: folders under the mount always open through Remote-SSH, so the integrated terminal runs on the server.
- `remote-dev access` to make a read-only mounted folder writable (needs `sudo` on the server), with undo.
- Uninstaller that removes only what the kit created.
