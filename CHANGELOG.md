# Changelog

## 1.1.0 — 2026-11-29 (first public edition)

### Added
- **SSH connection sharing** (`ControlMaster`/`ControlPersist`) turned on by the installer for the host alias, in a marked block of `~/.ssh/config`. One handshake, then every `ssh`, terminal and VS Code step reuses it; fixes "Connecting with SSH timed out" on high-latency links even when the bandwidth is fine. Skip with `--no-multiplex`. Manage with `remote-dev speed status|on|off|reset`.
- **Swap on the server**: `remote-dev swap status|check|add|remove`, and the installer asks (or `--add-swap`, `--swap-size`) when the server is short of memory and has no swap. Uses `sudo` on the server; the password is typed in your terminal and never seen by the kit. Only a swap file the kit created can be removed.
- `remote-dev doctor` reports the server's free memory and swap, and whether connection sharing is on.
- README: new-server step by step, "Slow or timing out on a fast internet connection", "The first window dies when I open another one".
- LICENSE, CHANGELOG, and a GitHub Actions workflow that runs the test-suite.

### Changed
- Examples, defaults and documentation no longer assume any particular server, user or project.
- Offline test-suite: 252 checks (stub `ssh`/`sshfs`/`code`, throw-away `HOME`; no server needed).

## 1.0.0 — 2026-11-29

- Installer/wizard, `remote-dev` CLI (`code`, `term`, `shell`, `run`, `path`, `mount`, `umount`, `doctor`), sshfs mount, Files (Nautilus) right-click actions, application-menu launchers.
- Remote Dev Guard VS Code extension and the `code` wrapper: folders under the mount always open through Remote-SSH, so the integrated terminal runs on the server.
- `remote-dev access` to make a read-only mounted folder writable (needs `sudo` on the server), with undo.
- Uninstaller that removes only what the kit created.
