# remote-dev-kit — full guide

> Short version (install and the questions it asks): [../README.md](../README.md)

Turn your Ubuntu desktop into a **front-end for a remote development server**.
Open a terminal, VS Code or a folder in Files, and you are working *on the server* — inside your project — without typing a single `ssh`.

```
you@laptop  ──►  Files: ~/DEV-SERVER/apps/myapp ── right-click ──►  VS Code on the server
            ──►  Application menu: "My Server Terminal"            ──►  you@server:/srv/apps/myapp$
            ──►  any terminal: remote-dev run -- docker compose ps    ──►  runs on the server
```

One installer sets everything up, `remote-dev doctor` tells you what is wrong if something breaks, and one uninstaller removes it all again.

> ### بالعربي — ملخص سريع
> * **الفكرة:** جهازك بيبقى واجهة بس. أي حاجة بتشغّلها (terminal، Git، Docker، Python، قواعد البيانات) بتتنفّذ **على السيرفر**.
> * **القاعدة الأهم:** الـ terminal في VS Code بيكون على السيرفر **فقط** في نافذة مكتوب في أسفلها يسار **`SSH: dev-server`**. لو الـ badge ده مش موجود، النافذة *local* حتى لو الملفات جاية من السيرفر (والـ `nvidia-smi` هيعرض كارت جهازك).
> * **التثبيت:** `./install.sh` (فيه wizard بيسألك). لو بتستخدم **VS Code Profile** (زي `my-profile`) لازم تكتب اسمه: `--vscode-profile my-profile`، لأن الإضافات في VS Code منفصلة لكل profile.
> * **الاستخدام:** كليك يمين على فولدر داخل `~/DEV-SERVER` ← Scripts ← **Open in VS Code (Remote)** — أو اكتب `remote-dev code`.
> * **أي مشكلة:** `remote-dev doctor` بيفحص كل حاجة وبيقولك تصلّح إيه.
> * **التأكد إنه شغال:** شوف [Is it really working?](#is-it-really-working).
> * **`Permission denied` وانت بتعمل فولدر أو `git clone` جوّه `~/DEV-SERVER`:** المجلد ده على السيرفر ملك `root` وأنت داخل بمستخدم عادي (مثلاً `ops`)، و`sudo` على لابتوبك مش بيفيد. الحل: `remote-dev access status` ثم `remote-dev access grant` (بيستخدم `sudo` على السيرفر وبيسألك الباسورد هناك). التراجع: `remote-dev access revoke`. التفاصيل في [Write access](#write-access-permission-denied-in-dev-server).

---

## Contents

1. [What you get](#what-you-get)
2. [How it works](#how-it-works)
3. [Keeping VS Code terminals on the server](#keeping-vs-code-terminals-on-the-server)
4. [Is it really working?](#is-it-really-working)
5. [Write access: "Permission denied" in ~/DEV-SERVER](#write-access-permission-denied-in-dev-server)
6. [Slow or timing out on a fast internet connection](#slow-or-timing-out-on-a-fast-internet-connection)
7. [The first window dies when I open another one](#the-first-window-dies-when-i-open-another-one)
8. [Requirements](#requirements)
9. [Quick start](#quick-start)
10. [Installing in detail](#installing-in-detail)
11. [Where things live](#where-things-live)
12. [Daily use](#daily-use)
13. [Command reference](#command-reference)
14. [Configuration](#configuration)
15. [Tips](#tips)
16. [Troubleshooting](#troubleshooting)
17. [Security notes](#security-notes)
18. [Uninstalling](#uninstalling)
19. [Development and tests](#development-and-tests)

---

## What you get

| You do this | What happens |
|---|---|
| Application menu → **`<Label> Terminal`** | A terminal window, already SSH'd into your default project on the server |
| Application menu → **`<Label> VS Code`** | VS Code opens the project on the server (Remote - SSH) |
| Files → right-click a folder → **Scripts → Open in VS Code (Remote)** | VS Code opens *that* folder on the server |
| Files → right-click a folder → **Scripts → Open Remote Terminal Here** | A server terminal in *that* folder |
| Any terminal: `remote-dev code / term / shell / run` | Same thing from the command line, from any directory |
| `code .` in a folder under the mount, or **File → Open Folder** inside VS Code | Opens (or reopens) through Remote-SSH instead of as a local window — see [below](#keeping-vs-code-terminals-on-the-server) |
| `remote-dev doctor` | Checks tools, SSH, the server folder, the mount, the VS Code extensions (per profile) — and says what to fix |

Everything you *run* (Python, Docker, Git, PostgreSQL…) executes on the server. The local machine only shows windows.

## How it works

```
 Local Ubuntu                                         Remote server
 ─────────────                                        ──────────────
 ~/DEV-SERVER  ◄──── sshfs ────────────────────────►  /srv            (REMOTE_ROOT)
   └─ apps/myapp                                └─ apps/myapp
          │
          │  right-click → Scripts → Open in VS Code (Remote)
          ▼
   remote-dev reads the live mount ("dev-server:/srv/") and translates
   ~/DEV-SERVER/apps/myapp  →  /srv/apps/myapp
          │
          ├─► code [--profile P] --new-window --remote ssh-remote+dev-server /srv/apps/myapp
          └─► terminal → ssh -t dev-server 'cd /srv/apps/myapp && exec "$SHELL" -l'
```

* The **sshfs mount** is only a window for browsing, drag-and-drop and right-clicking. The path translation reads the real mount source, so it is always correct, even if you remount a different folder later.
* **VS Code Remote - SSH** runs the editor back-end, terminals, extensions, Git and debuggers *on the server*.
* **Heavy work should never go through the mount.** Don't run `git`, `docker`, `npm install` or a dev server against `~/DEV-SERVER` — run them in a remote terminal or VS Code instead. sshfs is slow for thousands of small files.

## Keeping VS Code terminals on the server

**The one rule:** a VS Code terminal runs on the server *only* in a window connected with **Remote - SSH**.
If you open a folder through the sshfs mount (`~/DEV-SERVER/...`) in a normal window, VS Code sees a plain local folder:
the files come from the server, but the **terminal, Git, Python, Docker and every extension run on your laptop**. The symptom is a prompt like
`you@laptop:~/DEV-SERVER/apps$` — and `nvidia-smi` showing *your* GPU.

**How to tell which kind of window you have**

| | Remote window (what you want) | Local window opened on the mount (the trap) |
|---|---|---|
| Bottom-left corner | badge **`SSH: dev-server`** | no badge |
| Window title | `myapp [SSH: dev-server] - Visual Studio Code` | `myapp - Visual Studio Code` |
| Terminal prompt | `you@my-server:/srv/apps/myapp$` | `you@laptop:~/DEV-SERVER/apps/myapp$` |
| `hostname` | the server | your laptop |

**What the kit does about it** (installed by default, two independent layers):

1. **`code` wrapper** (`~/.local/bin/code`). `code .`, `code ~/DEV-SERVER/apps/myapp`, `code some/file.py` inside the mount are turned into `remote-dev code …`, i.e. Remote-SSH. Everything else (`code --install-extension`, folders on your laptop, `code --wait` as a Git editor, …) goes untouched to the real `code`.
2. **Remote Dev Guard** (a tiny VS Code extension, about 60 lines: [`vscode-guard/extension.js`](../vscode-guard/extension.js)). If a *local* window ends up on a folder inside the mount by any other route — **File → Open Folder**, *Open Recent*, a restored session — it reopens the same folder through Remote-SSH and closes the local window. Remote windows are never touched.

### VS Code profiles — the catch

VS Code keeps a **separate extension list for every profile**. If you work in a named profile (say `my-profile`), an extension installed from the command line lands in the *default* profile only and **does nothing in your windows**. So:

* Tell the installer which profile you use: `--vscode-profile my-profile` (it must already exist; the installer lists the ones it finds). It installs *Remote - SSH* and the guard into the default profile **and** that profile, and opens every remote window with `--profile my-profile`, so your extensions, theme and settings are there.
* Other profiles you use for mount folders: `remote-dev guard install --all` (or `remote-dev guard install Java`). `remote-dev guard status` shows where it is installed; `remote-dev doctor` checks the configured profile.
* No profile configured → VS Code's default behaviour applies (it remembers the profile per workspace).

Settings (VS Code → Settings → "Remote Dev Guard"): `remoteDevGuard.mode` = `reopen` (default) · `ask` · `off`.

**Opening a mount folder locally on purpose** (e.g. a one-off edit of a single file): `REMOTE_DEV_LOCAL=1 code ~/DEV-SERVER/apps/file.py`, or set the guard to `ask`/`off`.

**Skipping it:** `./install.sh --no-code-shim` and/or `--no-guard`.

After installing, **restart VS Code completely once** (extensions load at start), close any window that still shows your laptop's hostname, and reopen the folder with right-click → *Open in VS Code (Remote)*, `remote-dev code`, or `code .`.

## Is it really working?

A two-minute check, from the cheapest to the most convincing:

1. **`remote-dev doctor`** — every line should be ✔ and the last one `All good`.
2. **Open the project:** `remote-dev code`. The window title must contain **`[SSH: dev-server]`** and the bottom-left badge must say `SSH: dev-server`.
3. **Open a terminal in that window** (Terminal → New Terminal). The prompt shows the *server* (`you@my-server:/srv/apps/myapp$`); `hostname` prints the server's name; `nvidia-smi` shows the server's GPU or "command not found" — never your laptop's.
4. **Try to fall into the trap on purpose:** `REMOTE_DEV_LOCAL=1 code --profile my-profile --new-window ~/DEV-SERVER/apps/myapp` (use a folder that is not open yet, and your own profile name) opens a *local* window; the guard then replaces it with an `[SSH: dev-server]` window. Allow a minute or two — most of it is the remote window connecting, and the local window closes while it does. **If nothing happens, open View → Output → "Remote Dev Guard"**: it logs every decision (`activated…`, `inside the mount → remote path …`, `remote window requested…`, or the reason it stayed out of the way).
5. **`cd ~/DEV-SERVER/apps && code .`** must open a `[SSH: dev-server]` window directly (the wrapper), printing a one-line notice in the terminal.

## Write access: "Permission denied" in ~/DEV-SERVER

**Symptom.** Files says *"Error creating directory … Permission denied"*, `git clone` says *"could not create work tree dir … Permission denied"* — when you create something **directly** in `~/DEV-SERVER` (the top of the mount).

**Why.** The mount acts as your SSH user (say `ops`). On the server the mounted folder (`/srv`) belongs to `root` with mode `755`, so `ops` may *read* it but not create anything in it. Only folders `ops` owns (like `/srv/apps/myapp`) are writable.

**`sudo` on your laptop does not help.** `sudo git clone …` only switches your *local* user to root; sshfs still performs every operation as `ops` on the server (and, by default, FUSE does not let local root use your mount either). The fix has to happen **on the server**.

**See what is going on:**
```bash
remote-dev access status
```

**Option 1 — make the mounted folder yours** (the common fix; one folder, nothing inside it changes):
```bash
remote-dev access grant
```
It shows exactly what it will do, asks you to confirm, then runs `sudo chown ops:ops /srv` **on the server** through your own `sudo` — you type the server's sudo password in your terminal; the kit never sees it. It saves the previous owner first, so you can always go back:
```bash
remote-dev access revoke
```

**Option 2 — full control of everything inside** (when you really need it):
```bash
remote-dev access grant --recursive                     # the whole mounted folder
remote-dev access grant ~/DEV-SERVER/apps --recursive   # just one subfolder (preferred)
```
This `chown -R`s the tree. Read the warning it prints: services that run as their *own* user (Postgres, nginx, Docker volumes) can refuse to start when their files change owner — that is why this is never the default, why you have to type the folder path to confirm, and why a manifest of every previous owner is saved (`~/.remote-dev-kit/access/*.tsv` on the server) so `remote-dev access revoke` puts each entry back (only things that existed at the time; new files keep their owner).

**Cloning repositories — do it on the server, not through the mount.** `git clone` through sshfs is slow (thousands of small writes over the network) and is exactly what the mount is *not* for. Run it where the files live, in a folder you can write to:
```bash
remote-dev run -r /srv/apps/myapp -- git clone https://github.com/OWNER/myrepo.git
```
(after Option 1 you can also clone into `/srv` itself: `remote-dev run -r /srv -- git clone …`). The new folder then simply shows up in `~/DEV-SERVER`.

**Private repositories.** If `git clone` stops with *"could not read Username for 'https://github.com'"* (and leaves an empty repo behind), the repository is private and the **server has no GitHub credentials** — it is not a permissions problem. Either give the server credentials (a deploy key, a personal access token in a credential helper, or `gh auth login` there — never paste tokens into chats or scripts), or push from the copy you already have on your laptop, over the SSH that already works and without any GitHub login:
```bash
git -C ~/path/to/myrepo push dev-server:/srv/myrepo main      # sends the committed history only (not untracked data)
remote-dev run -r /srv/myrepo -- git checkout main              # materialise the files
```
(the first push into an existing empty repo works because `main` is not its checked-out branch; for a brand-new folder run `remote-dev run -r /srv -- git init myrepo` first). Uncommitted and untracked files are not part of a push.

**Run `git` on the server, not through the mount.** From the laptop, `git` refuses a repository owned by another user (*"detected dubious ownership"*) — correctly — and it is slow over sshfs anyway. Use `remote-dev run -r /srv/myrepo -- git status`, or a VS Code Remote window.

**Option 3 — avoid the problem:** mount a folder you already own, e.g. `./install.sh --remote-root /home/ops/projects`.

**At install time:** `./install.sh --grant-access` does Option 1 as part of the setup (and the wizard offers it when it finds the folder read-only). `remote-dev doctor` also warns when the folder is read-only.

**Guardrails.** System directories (`/`, `/etc`, `/usr`, `/var`, `/home`, `/root`, `/boot`, …) are refused outright; the user must have `sudo` on the server (otherwise it prints the command to hand to an administrator); `--dry-run` shows the plan without changing anything; ownership is changed with `chown -h` (symlinks themselves, never their targets). Note that `chown -R` clears setuid/setgid bits on files it re-owns. After a grant, Files may take up to ~20 s to notice (sshfs caches attributes).

## Slow or timing out on a fast internet connection

*"My internet is 100 Mbps, why does it say `Connection timed out during banner exchange`, or take ages to connect?"*

**Speed (Mbps) is how much you can move per second. Latency (round-trip time, `ping`) is how long ONE message takes to get there and back.** Opening an SSH connection is not a big transfer, it is a conversation of about ten small messages (TCP, key exchange, authentication, open channel, start the session) and each one waits for the previous answer. With a server far away, or a route that is poor or jittery, every round trip costs 0.3-0.5 s, so each new connection takes **4-10 seconds** whatever your bandwidth is, and sometimes runs into the server's or VS Code's timeout (that is the `timed out during banner exchange` error). VS Code Remote-SSH, the terminal launchers, `remote-dev run`, the sshfs mount and `doctor` each open their own connections, so the delays add up.

Check it yourself:

```bash
ping -c 8 <server-ip>                 # the "avg" figure is the round trip. Above ~150 ms you will feel it
time ssh <alias> true                 # a brand-new connection
remote-dev speed status               # both numbers, and whether sharing is on
```

**The fix is connection sharing** (OpenSSH `ControlMaster`): the first connection pays the handshake and stays open in the background for 10 minutes after the last use; every other `ssh`, terminal and VS Code step reuses it and costs one round trip. Measured on one real server with a 460 ms round trip: a new connection took 4.5-11 s (RTT about 460 ms), a reused one 0.2-0.3 s.

The installer turns it on by default (`--no-multiplex` to skip) by appending a small marked block to `~/.ssh/config`; your own `Host` entry is not edited:

```
# >>> remote-dev-kit: dev-server speed >>>
Host dev-server
    ControlMaster auto
    ControlPath ~/.ssh/cm/%C
    ControlPersist 10m
# <<< remote-dev-kit: dev-server speed <<<
```

```bash
remote-dev speed status     # on/off, and how long a new vs a reused connection takes
remote-dev speed on         # enable (the sshfs mount keeps its old connection until: remote-dev umount && remote-dev mount)
remote-dev speed off        # remove it again (your file goes back byte-for-byte)
remote-dev speed reset      # close the shared connection so the next command opens a fresh one
```

Things to know:

* **After the network changes or the laptop sleeps**, the background connection can hang for up to ~90 s before SSH notices. If a command seems stuck, run `remote-dev speed reset` (or `ssh -O exit <alias>`).
* **One connection is shared**, so a big transfer (for example `git` on the mount) can make a terminal feel laggier for a moment. Do heavy work on the server (`remote-dev run -- git ...`), not through the mount.
* It does **not** lower the round trip itself. Typing in a terminal and every file the mount opens still wait one round trip. If `ping` is very high or jumps around, a closer server region, a different ISP or a VPN with a better route are the only real cures; on a bad route consider a VS Code Remote window (work happens on the server) instead of the mount for anything heavy.
* If you already have `ControlMaster` set for that host, the installer leaves yours alone and `speed off` will not touch it.

---

## The first window dies when I open another one

Symptom: one VS Code window on the server works; you open a second project in a new window, the first one goes dead and VS Code shows `Connecting with SSH timed out` over and over.

What is really happening (confirmed on this project's server): each VS Code window starts its own **extension host** on the server, and every extension you have installed there (Claude Code, Codex, Python, …) runs inside it. On a small server with **no swap**, the second window uses up the last free memory and the Linux kernel kills a process to survive. It picks the first window's extension host: `remoteagent.log` shows `No ptyHost heartbeat after 6 seconds` followed by `Extension Host Process exited with code: null, signal: SIGKILL`. The window then tries to reconnect, but VS Code gives reconnections only about 17 seconds and the starved server cannot answer in time, so you see the timeout. The network is fine and so is the connection sharing.

Check the server (`remote-dev doctor` warns when memory is tight and there is no swap):

```bash
remote-dev run -- free -m                     # "available" under ~1 GB and Swap 0 = trouble
remote-dev run -- ps -eo pid,rss,user,comm --sort=-rss | head     # who uses it
```

What helps, most effective first:

1. **One window, several folders.** File → *Add Folder to Workspace…* in the existing window (and *Save Workspace As…* once). One extension host serves all the folders, so it costs one window instead of two.
2. **Fewer extensions on the server.** In the Extensions view, disable extensions you do not need *on SSH: dev-server* (right-click → *Disable (Workspace)*), especially the big ones you only need locally.
3. **Add swap on the server**, so memory pressure makes things slower instead of killing a window:
   ```bash
   remote-dev swap status             # memory, swap, free disk, whether you have sudo there
   remote-dev swap add --dry-run      # show exactly what would happen, change nothing
   remote-dev swap add                # create a 4G swap file (--size 2G to change it)
   ```
   `swap add` runs a short script **on the server through your own `sudo`**: you type the server's sudo password in your terminal and this tool never sees it. It creates `/swapfile` (mode 600, root), turns it on, and adds one marked line to `/etc/fstab` (a backup is saved next to it) so it survives a reboot. It refuses to overwrite an existing file, refuses when the disk would be left with less than 2 GB free, and removes a half-made file if anything fails. Undo: `remote-dev swap remove` (it only touches a swap file it created). The installer offers this too, only when the server is short of memory (`./install.sh --add-swap`).
   If your user has no sudo on the server, the command prints the four `sudo` lines for an administrator to run.
4. **Give the server more RAM**, or move heavy services (a Docker container without a memory limit, other users' code servers) elsewhere.

To recover a window that is stuck reconnecting: Command Palette → *Remote-SSH: Kill VS Code Server on Host…*, pick the host, then reopen the folder with `remote-dev code`.

---

## Requirements

* Ubuntu (or another GNOME/Linux desktop) with **bash** 4+
* A server you can reach over SSH, with **key-based login** (the installer can set the key up for you)
* On the local machine: `openssh-client`, `sshfs`, `fuse3`, VS Code (`code` in `PATH`), and `zip` *or* `python3` (to package the guard). Optional: `zenity` (error dialogs)
* On the server: `curl` or `wget` (VS Code Server downloads itself with one of them) and free disk space for `~/.vscode-server`
* A terminal emulator — `ptyxis` (Ubuntu's default), `gnome-terminal`, `konsole`, `xfce4-terminal`, `xterm` are detected automatically

The installer can `apt install` the local packages for you (`--install-deps`).

## Quick start

```bash
git clone https://github.com/OsamaM0/remote-dev-kit.git
cd remote-dev-kit
./install.sh --dry-run          # optional: see exactly what it would do (changes nothing)
./install.sh                    # interactive wizard
```

### A brand-new server, step by step

You need three things from your provider: the server's **IP address**, a **user name** that can log in over SSH, and its **password** (or a key you already have). Then:

1. `./install.sh --install-deps` and answer the wizard: host alias (any name you like, e.g. `my-server`), the IP, the user, and say **yes** to creating a key. It asks for the server's password **once**, to copy the key; after that every login is key-based. It also turns on SSH connection sharing, mounts the server's folder under `~/DEV-SERVER`, installs the VS Code extensions and finishes with `remote-dev doctor`.
2. The same thing without questions:
   ```bash
   ./install.sh --install-deps --host my-server --hostname 203.0.113.10 --user ubuntu \
                --setup-key --remote-root /srv --project apps/myapp --label "My Server" --yes
   ```
3. **Small server (4 GB RAM or less, or no swap)?** Add `--add-swap`, or run `remote-dev swap` later. Several VS Code windows on a small server get killed by the kernel without it; see [The first window dies](#the-first-window-dies-when-i-open-another-one).
4. **"Permission denied" when you create folders in `~/DEV-SERVER`?** `remote-dev access grant`; see [Write access](#write-access-permission-denied-in-dev-server).
5. `remote-dev doctor` should end with no ✖. Then `remote-dev code`: the window must say **`SSH: my-server`** in the bottom-left corner.

Changed server later (new IP, new machine)? Run `./install.sh` again with the new `--host`/`--hostname`; it is safe to re-run, and `./uninstall.sh` removes everything it added.

The wizard asks for the SSH host, the remote folder, the local mount point, the default project, the launcher label and your VS Code profile; shows its defaults in brackets; and finishes with `remote-dev doctor`.

Non-interactive, for a server you already have in `~/.ssh/config` (alias `dev-server`, project in `/srv/apps/myapp`, VS Code profile `my-profile`):

```bash
./install.sh --host dev-server --remote-root /srv --project apps/myapp \
             --label "My Server" --vscode-profile my-profile --yes
```

Then restart Files once so it notices the new right-click scripts, and restart VS Code completely once so the guard loads:

```bash
nautilus -q
```

The installer keeps a full copy of the project in `~/.local/share/remote-dev-kit/` (README, tests, installer), so you can delete the folder you downloaded and still re-run `~/.local/share/remote-dev-kit/install.sh` any time.

## Installing in detail

The installer is **idempotent** (safe to re-run; it remembers your previous answers) and **conservative**: it never overwrites a file it did not create, and backs up anything it replaces.

### What it does, in order

| Step | Action |
|---|---|
| 1 | Checks `ssh`, `sshfs`, `fusermount`, `zenity`, `code`. Offers `sudo apt-get install` for missing packages (`--install-deps`). |
| 2 | Uses your existing `~/.ssh/config` alias, or **creates one** (with a timestamped backup of `~/.ssh/config`). Optionally creates an SSH key and copies it to the server (`--setup-key`). Verifies key-based login. Turns on **SSH connection sharing** for the alias (a marked block; skip with `--no-multiplex`). |
| 3 | Asks for the remote folder, local mount point, default project, launcher label and VS Code profile. Checks the remote folder and the profile exist. |
| 4 | Writes `~/.config/remote-dev-kit/config` (mode 600). |
| 5 | Installs the `remote-dev` command and a copy of the project to `~/.local/share/remote-dev-kit/`, links the command into `~/.local/bin/`, and (with `--migrate`) retires the earlier manual scripts into a backup folder. |
| 6 | Creates the two application-menu launchers and the two Files right-click scripts. |
| 7 | Installs the VS Code **Remote - SSH** extension into the default profile and your profile (skip with `--no-vscode`). |
| 8 | Installs the `code` wrapper and the **Remote Dev Guard** extension (default profile and your profile) that keep VS Code terminals on the server (skip with `--no-code-shim` / `--no-guard`). The `.vsix` is built locally from `vscode-guard/` — nothing is downloaded. |
| 9 | Mounts the folder with sshfs **and keeps it mounted after every restart** (a systemd user service; asked once, default yes; skip with `--no-autostart`, or skip mounting entirely with `--no-mount`). Ends with `remote-dev doctor`. |

### Options

| Option | Meaning |
|---|---|
| `--host ALIAS` | SSH alias to use (existing entry, or the one to create) |
| `--hostname ADDR` `--user NAME` `--port N` `--key PATH` | Details for creating a **new** alias |
| `--setup-key` | Create the key if missing and `ssh-copy-id` it (asks for the server password once) |
| `--remote-root DIR` | Remote folder exposed locally (default: the remote `$HOME`) |
| `--local-mount DIR` | Local mount point (default `~/` + the alias in capitals, e.g. `~/MY-SERVER`; must be empty) |
| `--project PATH` | Default project, relative to the remote folder |
| `--label TEXT` | Launcher names: "`<TEXT>` Terminal", "`<TEXT>` VS Code" (default: the alias in capitals) |
| `--vscode-profile NAME` | VS Code profile for remote windows and for the extensions (must already exist; default: none) |
| `--mount-options OPTS` | Extra `sshfs -o` options, comma separated |
| `--install-deps` | `sudo apt-get install` missing packages |
| `--no-vscode` / `--no-mount` | Skip the Remote - SSH extension / the mount |
| `--no-code-shim` / `--no-guard` | Skip the `code` wrapper / the Remote Dev Guard extension |
| `--add-swap` / `--swap-size SIZE` | If the server is short of memory and has no swap, add a swap file there without asking (default 4G; asks for the server's sudo password; undo with `remote-dev swap remove`). Without `--add-swap` the installer asks, and only when it is needed |
| `--no-multiplex` | Don't turn on SSH connection sharing for the host (on by default, see [Slow or timing out](#slow-or-timing-out-on-a-fast-internet-connection)) |
| `--autostart` / `--no-autostart` | Mount at every login through a systemd **user** service. **On by default**, because a plain sshfs mount is gone after a restart and the folder (and its entry in Files) comes back empty. `--no-autostart` mounts once only |
| `--grant-access` | If the SSH user cannot write in the remote folder, make it theirs on the server (asks for the server's sudo password; undo with `remote-dev access revoke`) |
| `--migrate` | Move the older hand-made setup scripts (only if you have them: `nautilus-contabo-open`, `contabo-odoo-terminal`…) into a backup folder. Not needed on a fresh machine |
| `--force` | Replace unmanaged files that have the same name as ours (backed up first) |
| `--dry-run` | Print every action, change nothing |
| `-y`, `--yes` | Never prompt; use flags and defaults |

### Recipes

**You already have an SSH alias** (most common):
```bash
./install.sh --host dev-server --remote-root /srv --project apps/myapp
```

**You work in a named VS Code profile:**
```bash
./install.sh --host dev-server --remote-root /srv --project apps/myapp --vscode-profile my-profile
```

**Brand-new server, nothing configured yet** — creates the alias, the key, and copies it:
```bash
./install.sh --host my-server --hostname 203.0.113.10 --user ops \
             --setup-key --remote-root /srv --project apps/myapp
```

**Mount only now, not at login** (the folder is empty after a restart until `remote-dev mount`). Login mounting is the default and needs a key without a passphrase, or one loaded in the agent:
```bash
./install.sh --host dev-server --remote-root /srv --no-autostart
```

**Already mounted by something else** (fstab, another script):
```bash
./install.sh --host dev-server --remote-root /srv --no-mount
```

## Where things live

| What | Where |
|---|---|
| The command | `~/.local/bin/remote-dev` → `~/.local/share/remote-dev-kit/bin/remote-dev` |
| The `code` wrapper | `~/.local/bin/code` → `~/.local/share/remote-dev-kit/bin/code-shim` (the real VS Code stays at `/snap/bin/code` or wherever it was) |
| Installed copy of the project (README, installer, tests, guard source) | `~/.local/share/remote-dev-kit/` |
| Configuration | `~/.config/remote-dev-kit/config` |
| Application-menu launchers | `~/.local/share/applications/remote-dev-terminal.desktop`, `remote-dev-code.desktop` |
| Files right-click scripts | `~/.local/share/nautilus/scripts/Open in VS Code (Remote)`, `Open Remote Terminal Here` |
| VS Code extension | `remote-dev-kit.remote-dev-guard` in `~/.vscode/extensions/` (enabled in the default profile and the configured one) |
| Login-mount service (optional) | `~/.config/systemd/user/remote-dev-mount.service` |
| SSH alias (only if the installer created it) and the connection-sharing block | `~/.ssh/config`, between `# >>> remote-dev-kit … <<<` markers; backups: `~/.ssh/config.bak-remote-dev-kit-*`. Shared-connection sockets: `~/.ssh/cm/` |
| Backups of the earlier manual setup | `~/.local/share/remote-dev-kit/backup-*` |
| Previous owners saved by `remote-dev access grant` | **on the server**: `~/.remote-dev-kit/access/access-*.tsv` |

## Daily use

### 1. Terminal on the server, in your project
Application menu → **My Server Terminal** (pin it to the dock).
Prompt: `you@my-server:/srv/apps/myapp$` — the real remote identity, so you always know where you are.

### 2. VS Code on the server
Application menu → **My Server VS Code**, or from a terminal:
```bash
remote-dev code                 # the default project
remote-dev code -r /srv/apps    # any folder on the server
```
The integrated terminal (Terminal → New Terminal) runs on the server, starting in the workspace root. The **first** connection installs VS Code Server into `~/.vscode-server` on the server (it needs internet access from the server). Extensions you use (Python, Docker…) must also be installed *on the server side*: open the Extensions panel and click **Install in SSH: dev-server**, or see [Tips](#tips) to automate it.

### 3. From Files (right-click)
Open `~/DEV-SERVER/...` → right-click a folder (or the empty background of the current folder) → **Scripts** → **Open in VS Code (Remote)** or **Open Remote Terminal Here**. Selecting a *file* uses its parent folder.

### 4. From any terminal
```bash
cd ~/DEV-SERVER/apps/myapp
remote-dev term                       # new terminal window on the server, here
remote-dev shell                      # SSH into the server, here, in THIS terminal
remote-dev run -- docker compose ps   # one command on the server
remote-dev run -- git status
remote-dev path                       # → /srv/apps/myapp
code .                                # → opens through Remote-SSH (the wrapper)
```
Outside the mount these commands use the default project from the config.

### 5. When something is off
```bash
remote-dev doctor      # tools, SSH, server folder, extensions per profile, mount — with fixes
remote-dev status      # one-screen summary
remote-dev mount       # (re)mount; also repairs a stale mount
remote-dev guard status
```

## Command reference

```
remote-dev code  [PATH | -r REMOTE_PATH]         VS Code (Remote - SSH) on the folder
remote-dev term  [PATH | -r REMOTE_PATH]         new terminal window on the server
remote-dev shell [PATH | -r REMOTE_PATH]         SSH into the folder in this terminal
remote-dev run   [PATH | -r REMOTE_PATH] -- CMD… run one command on the server in the folder
remote-dev path  [PATH]                          print the remote path a local path maps to
remote-dev mount [--foreground]                  mount (repairs a stale mount)
remote-dev umount                                unmount
remote-dev autostart [status|on|off]             mount at every login (default on); see below
remote-dev guard [status|install|uninstall] [--all | PROFILE...]
                                                 the VS Code guard, per profile
remote-dev access [status|check|grant|revoke] [PATH | -r REMOTE_PATH] [--recursive] [--to USER] [--yes] [--dry-run]
                                                 who owns the mounted folder; make it yours; undo
remote-dev speed [status|on|off|reset]           SSH connection sharing: one handshake, then every command reuses it
remote-dev swap [status|add|remove] [--size 4G] [--path /swapfile] [--yes] [--dry-run]
                                                 swap file on the server, so a full server slows down instead of killing a window
remote-dev project list | new COMPANY/PROJECT [--git URL] [--branch B] [--app [--port N]] | open COMPANY/PROJECT | import | doctor
                                                 the server's projects (needs devhub there: coolify-platform DEV_WORKSTATION=1)
remote-dev ext [status|install [--wait]]         DevHub and the agents' extensions in VS Code on the server
remote-dev status | doctor | config | version | help
remote-dev uninstall [--unmount] [--purge] [--dry-run] [-y]
```

* `PATH` is a **local** path under the mount. A file means "its folder".
* Without `PATH`: the current directory if it is inside the mount, otherwise the default project.
* `-r /abs/path` addresses the **server** directly, no mount needed.
* `run` quotes every argument safely. For pipes or `&&` on the server wrap them: `remote-dev run -- bash -c 'cd x && make | tee log'`.
* `remote-dev doctor` exits non-zero when something is broken, so it also works in scripts.

Environment variables: `REMOTE_DEV_CONFIG` (alternative config file), `REMOTE_DEV_TERMINAL` (terminal emulator to use), `REMOTE_DEV_DRY_RUN=1` (print the launch command instead of running it), `REMOTE_DEV_LOCAL=1` (make the `code` wrapper open a mount folder locally).

## Configuration

`~/.config/remote-dev-kit/config` — plain `KEY="value"` lines (parsed, never executed). See [`examples/config.example`](../examples/config.example).

| Key | Meaning |
|---|---|
| `SSH_HOST` | SSH alias from `~/.ssh/config` |
| `REMOTE_ROOT` | Absolute remote folder exposed through sshfs (no whitespace) |
| `LOCAL_MOUNT` | Local mount point |
| `PROJECT` | Default project, relative to `REMOTE_ROOT` (empty = the root itself) |
| `LABEL` | Launcher title prefix (re-run `./install.sh` after changing it) |
| `VSCODE_PROFILE` | VS Code profile used for remote windows (empty = VS Code's default behaviour). Must exist. |
| `MOUNT_OPTIONS` | Extra `sshfs -o` options |

Right-click actions follow the **live mount** (host and folder are read from the kernel), so they stay correct even if the config and the mount ever disagree; `doctor` warns you when they do.

Several servers: one config per server and `REMOTE_DEV_CONFIG=~/.config/remote-dev-kit/other remote-dev code`. The launchers and right-click scripts serve the main config.

## Tips

* **After a restart.** The server folder is mounted again by itself when you log in (service `remote-dev-mount`, started by the installer). Give it a few seconds on a slow link; `remote-dev autostart status` tells you if it is up. Turn it off with `remote-dev autostart off`.
* **One server at a time.** The application-menu launchers, the default project and `remote-dev code|term|shell` follow the server in `~/.config/remote-dev-kit/config`. Running `./install.sh` for a different alias switches them to that server, starting from generic defaults (remote home, `~/ALIAS` mount, no default project, the alias as label); the old alias in `~/.ssh/config` stays, and the installer tells you the command to unmount the old folder. Answers saved earlier are only reused when you run the installer again for the *same* alias.

**Make the remote prompt unmistakable** (on the server, `~/.bashrc`):
```bash
PS1='\[\e[1;35m\](server)\[\e[0m\] \u@\h:\w\$ '
```
The kit deliberately does not fake the hostname: the prompt always shows the true remote identity.

**Auto-install VS Code extensions on every server** (local VS Code `settings.json`):
```json
"remote.SSH.defaultExtensions": ["ms-python.python", "ms-azuretools.vscode-docker"]
```

**Mount at login without systemd:** add `remote-dev mount` to *Startup Applications* (`remote-dev autostart` needs systemd).

**Keep the connection alive:** the generated SSH block sets `ServerAliveInterval 30`; sshfs uses `reconnect` and keep-alives.

## Troubleshooting

Start with `remote-dev doctor` — it covers most of this table automatically.

| Symptom | Fix |
|---|---|
| `Connection timed out during banner exchange`, or everything takes seconds to start, **although the internet is fast** | Not bandwidth: latency. Each new SSH connection needs ~10 round trips. Turn on connection sharing: `remote-dev speed on` (the installer already does). See [Slow or timing out](#slow-or-timing-out-on-a-fast-internet-connection). |
| A command hangs for a minute after Wi-Fi changed / the laptop slept | The shared connection is dead but SSH has not noticed yet: `remote-dev speed reset`, then `remote-dev mount` if the mount is stale. |
| **The first VS Code window dies when I open another project**, then "Connecting with SSH timed out" loops | Almost always the **server running out of memory**, not the network: every VS Code window runs its own extension host on the server (400-600 MB with extensions such as Claude Code, Codex, Python), and a server with no swap answers by `SIGKILL`ing one of them (`remoteagent.log` on the server says `Extension Host Process exited with code: null, signal: SIGKILL`). `remote-dev doctor` shows the free memory. See [The first window dies when I open another one](#the-first-window-dies-when-i-open-another-one). |
| **`Permission denied`** creating a folder or running `git clone` in `~/DEV-SERVER` (even with `sudo`) | The mounted folder belongs to another user on the server, and local `sudo` cannot change that. `remote-dev access status`, then `remote-dev access grant`. See [Write access](#write-access-permission-denied-in-dev-server). |
| **VS Code terminal shows my laptop** (`you@laptop:~/DEV-SERVER/...`, `nvidia-smi` shows my GPU) | That window is a *local* window on the mount (no `SSH: …` badge). Close it and reopen with `remote-dev code`. To stop it recurring, make sure the wrapper and the guard are active: `remote-dev doctor`. |
| The guard never reopens a local window | 1) It is installed per **profile**: `remote-dev guard status`; if your profile says NOT installed, run `remote-dev guard install --all` and restart VS Code completely. 2) Read View → Output → **Remote Dev Guard** in that window: it says whether it activated and why it did or didn't act. It also works in *Restricted Mode* (untrusted folders), where extensions that don't declare support are silently disabled — the guard declares it. |
| Remote window has none of my extensions / settings / theme | It opened in the wrong profile. Set it: `./install.sh --vscode-profile NAME` (or edit `VSCODE_PROFILE` in the config). |
| `The VS Code profile 'X' does not exist` | Profiles are created inside VS Code (gear icon → Profiles). Fix the name in `~/.config/remote-dev-kit/config`; `code --list-extensions --profile X` must work. |
| `code .` still opens locally | `~/.local/bin` must come **before** `/snap/bin` in `PATH` (`type -a code`). `remote-dev doctor` tells you. |
| `remote-dev: command not found` | `~/.local/bin` is not in `PATH`. Add `export PATH="$HOME/.local/bin:$PATH"` to `~/.profile`, log out and in. |
| No **Scripts** menu in Files | `nautilus -q`, then open Files again. |
| **The folder is empty / gone from Files after a restart** | An sshfs mount does not survive a restart. Run `remote-dev autostart on` (the installer does this by default since 1.2.0): a systemd user service mounts the server again at every login and retries every 10 s until the network and the server answer. Check it with `remote-dev autostart status`; logs: `journalctl --user -u remote-dev-mount`. If the key has a passphrase, load it into the agent (`ssh-add`) or the service cannot log in by itself. |
| "… is not mounted" | `remote-dev mount` |
| `Transport endpoint is not connected` (stale mount after sleep/network loss) | `remote-dev mount` repairs it; manually: `fusermount3 -uz ~/DEV-SERVER` |
| "Mount point … is not empty" | Something is inside the unmounted folder; mounting would hide it. Move it away or pick another `--local-mount`. |
| `Permission denied (publickey)` | `ssh-copy-id <alias>` (or rerun the installer with `--setup-key`). Key has a passphrase? `ssh-add` first — launchers have no way to ask for it. |
| `REMOTE HOST IDENTIFICATION HAS CHANGED` | The server was reinstalled: `ssh-keygen -R <hostname>` and reconnect once to confirm the new fingerprint. |
| VS Code: "Remote - SSH is not installed" | `code --install-extension ms-vscode-remote.remote-ssh` (add `--profile NAME` for a named profile). |
| VS Code can't connect / hangs on "Setting up SSH Host" | The server needs `curl` or `wget`, internet access and free disk space. In VS Code: Command Palette → *Remote-SSH: Kill VS Code Server on Host…* and retry. |
| Terminal window flashes and closes | Should not happen: SSH/`cd` failures keep the window open with the error. If your emulator isn't detected, set `REMOTE_DEV_TERMINAL=<command>`. |
| Right-click does nothing | Run the script by hand to see the error: `NAUTILUS_SCRIPT_SELECTED_FILE_PATHS=$HOME/DEV-SERVER/apps remote-dev nautilus term` |
| Files is slow in a big folder | That's sshfs. Browse with the mount, work in VS Code Remote. |

## DevHub and the AI agents

`./bootstrap.sh` sets this up from an empty server; on a server that already runs coolify-platform, run its
`install.sh` again with `DEV_WORKSTATION=1`, point this kit at `/srv/work` as the `dev` user, then
`remote-dev ext install`.

* **Where things are.** Projects: `/srv/work/<company>/<project>` on the server (`WORK_ROOT`), one git repository
  each; task worktrees: `/srv/work/.worktrees/`. The `dev` user owns them; it has no root rights. The DevHub
  extension runs on the server (a *workspace* extension), next to the files and the agents.
* **The project's `.devhub/` folder** is the source of its AI setup, and you can commit it so your team shares it:
  `rules.md` (rules for every agent), `mcp.json` (extra MCP servers), `agents/*.md` (roles and their prompts),
  `pipeline.json` (which agent plays which role; `default`, `quick`, `careful` to start with). The files written
  from it (`AGENTS.md`, `CLAUDE.md`, `.mcp.json`, `.codex/config.toml`, `.agents/mcp_config.json`,
  `.claude/agents/`) stay out of git; a file you changed by hand is never overwritten.
* **A task run.** Run → a branch `devhub/tN-…` and a worktree → each step's prompt is written to
  `.devhub/runs/TN/` → the step's agent runs in a VS Code terminal → when it exits, its code changes are
  committed on the branch and the next step starts → *review*. The reviewer ends its notes with
  `VERDICT: approve` or `VERDICT: changes`, shown on the task. **Merge** merges the branch with `--no-ff` and
  removes the worktree. A step that fails stops the run (*failed*): look at its terminal, then *Run* again or
  *Discard*. Tasks keep running if you close the window; DevHub picks them up when the project opens again.
* **auto or interactive** (`devhub.autonomy`). *auto*: `claude -p … --permission-mode bypassPermissions`,
  `codex exec --full-auto …`, `agy -p … --dangerously-skip-permissions`: the agents act without asking, as the
  `dev` user, in the task's worktree. *interactive*: each agent opens its own screen with the step's prompt;
  you approve what it does and quit it to move on.
* **Agents splitting work.** Every agent has the project's `devhub` MCP server: `task_add` (with a parent),
  `task_list`, `task_update`, and the app's `app_status`, `app_logs`, `app_deploy`. A planner that finds a task
  too big adds subtasks; they appear on the board.

## Security notes

* The kit uses **key-based SSH only** (`BatchMode`); it never stores or types passwords. `--setup-key` runs `ssh-copy-id`, where *you* type the password once.
* New host keys are accepted on first contact only during installation (`StrictHostKeyChecking=accept-new`) — verify the fingerprint yourself if the network is untrusted. Later connections verify strictly.
* The config file is parsed, not sourced, and values containing quotes, `$`, backticks or backslashes are rejected, so a corrupted config cannot run code.
* Every file the kit creates carries an `X-Managed-By=remote-dev-kit` marker; install/uninstall only ever touch marked files. `~/.ssh/config` is edited only inside clearly delimited `# >>> remote-dev-kit … <<<` blocks and is backed up first.
* The guard extension has no network access and no dependencies: it only runs `~/.local/bin/remote-dev path <folder>` and `remote-dev code <folder>`, and only inside local windows whose folder is in the mount. Its full source is [`vscode-guard/extension.js`](../vscode-guard/extension.js); it is packaged from that file at install time.
* The `code` wrapper only acts on plain "open this folder" calls; any other invocation is `exec`'d unchanged into the real `code`.
* `remote-dev access` never handles passwords: it runs `ssh -tt <host> sudo bash -c …`, so `sudo` prompts you directly. The script that runs as root is fixed text shipped in `lib/common.sh` (sent base64-encoded so no quoting can alter it), it only runs `find` and `chown`, and it refuses system directories.
* The login-mount service runs as **your user** (`systemctl --user`), never as root. Only `--install-deps` uses `sudo`, and only for `apt-get install`.

## Uninstalling

```bash
remote-dev uninstall --dry-run          # preview
remote-dev uninstall                    # remove command, code wrapper, guard extension (default + configured profile), launchers, right-click scripts, service
remote-dev uninstall --unmount --purge  # also unmount, delete the config and the SSH blocks we added (alias + connection sharing)
```

Never removed: your SSH keys, the VS Code *Remote - SSH* extension, files you created, and backups of the earlier manual setup (`~/.local/share/remote-dev-kit/backup-*`). Guard copies in *other* profiles: `remote-dev guard uninstall --all` **before** uninstalling. Run `nautilus -q` afterwards to refresh the Scripts menu.

## Development and tests

```
remote-dev-kit/
├── install.sh            installer / wizard
├── uninstall.sh          uninstaller
├── bin/remote-dev        the CLI (code, term, shell, run, mount, guard, doctor, …)
├── bin/code-shim         the `code` wrapper: mount folders → Remote-SSH, everything else untouched
├── vscode-guard/         the Remote Dev Guard VS Code extension (package.json + extension.js)
├── lib/common.sh         shared helpers: config parsing, mount detection, path mapping, SSH config edits, .vsix packaging
├── examples/config.example
├── README.md             short: install + the questions
├── docs/GUIDE.md         this guide
├── CHANGELOG.md · LICENSE
└── tests/
    ├── run-tests.sh      offline test-suite
    └── guard.test.js     logic tests for the extension (mocked VS Code API)
```

```bash
tests/run-tests.sh
```

The suite runs everything in a throw-away `HOME` with stub `ssh`, `sshfs`, `code`, `findmnt`, terminal and `systemctl`, so it needs no server and touches nothing on your machine. It covers: dry-run safety, fresh install and idempotent re-install, SSH alias creation and backup, input validation, path mapping (spaces, quotes, `..`, files, outside-mount, unmounted), the right-click scripts, CLI quoting (executed through bash to prove arguments survive), mount/unmount/stale/non-empty handling, `doctor`, migration from the manual setup, autostart, the `code` wrapper (redirects, passthroughs, no loops, `--wait`, `REMOTE_DEV_LOCAL`), VS Code profiles (per-profile installs, `--profile` on launch, vanished or unknown profiles, `remote-dev guard`), `remote-dev access` (probe parsing, refusals, plan/dry-run, the exact command sent over ssh executed locally with a fake sudo — including recursive runs, odd file names and restoring from the manifest), the guard extension (packaged, accepted by a real VS Code in a temporary profile, logic tested against a mocked API), and uninstall (including "never delete a file we didn't create").

`RDK_GUI_TESTS=1 tests/run-tests.sh` adds one more test that opens a **real VS Code** for a few seconds, in a throw-away profile with normal Workspace Trust rules, and checks that the guard activates in an untrusted folder, calls `remote-dev`, and that the window really closes. The suite still cannot judge your own running session — that is what [Is it really working?](#is-it-really-working) is for.
