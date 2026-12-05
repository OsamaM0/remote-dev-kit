# Changelog

## 1.3.0 — 2026-12-05

### Added
- **`bootstrap.sh`**: from an empty server to a working setup in one run. It asks for the server's address, user,
  password (hidden, used once to copy your SSH key, never stored) and your e-mail; installs coolify-platform on
  the server with its dev workstation (a `dev` user without root rights, projects in `/srv/work`, devhub, the
  Claude Code, Codex and Antigravity CLIs, Windmill); then sets up this machine and DevHub in VS Code.
- **DevHub**, a VS Code extension that runs on the server: projects by company with their Coolify apps; each
  project's AI setup written when it opens; a task board that runs the agents step by step (planner,
  implementer, reviewer, any agent per step) in git worktrees, with diff, merge and discard; deploy and logs.
- `remote-dev project list|new|open|import|doctor` and `remote-dev ext status|install`.
- 15 more tests (304 in total), including a whole task driven by the extension against the real devhub.

### Changed
- The vsix packaging builds any of the kit's extensions (`build_vsix`).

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
