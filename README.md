<h1 align="center">
  <img src="docs/images/remote-dev-kit-logo.png" alt="remote-dev-kit" width="420">
</h1>

<p align="center">Browse your server in Ubuntu Files and open your project in VS Code over SSH.</p>

<p align="center"><a href="#install">Install</a> · <a href="docs/GUIDE.md">Full guide</a></p>

![Illustrated Ubuntu Files workflow with mounted servers, a Scripts menu, an open VS Code Remote workspace, and a remote terminal](docs/images/remote-dev-kit-overview.webp)

*Example desktop setup. The installer adds **Open in VS Code (Remote)** and **Open Remote Terminal Here** to the Scripts menu. The Claude Code actions and additional mounts shown are example customizations.*

- Browse the server's folders in Files. Enable login mounting to restore the mount after a restart.
- Right-click a folder → **Scripts** → **Open in VS Code (Remote)** to open that folder on the server.
- Run project commands on the server from the integrated terminal in a VS Code window marked `SSH: <host>`.

To use Antigravity IDE, set up Remote SSH in the IDE. The launcher supports the `antigravity-ide` command and the `antigravity-ide-snap` package. Right-click a folder in the server mount and choose **Scripts → Open in Antigravity (Remote)**.

VS Code installs its server component on the first Remote-SSH connection.

## Install

You need Ubuntu (GNOME), VS Code, and SSH access to the server: its IP, a user, and a password or key.

```bash
git clone https://github.com/OsamaM0/remote-dev-kit.git
cd remote-dev-kit
./install.sh --install-deps
```

The installer asks the questions below. Press **Enter** to accept the value in `[brackets]`.

## The questions

**1. SSH connection**

| Question | What to answer |
|---|---|
| `Install them now with sudo apt-get?` | `y`. Only asked if `ssh`, `sshfs`, `fuse3` or `zenity` is missing. |
| `SSH host alias` | A short name you choose for this server, e.g. `my-server`. |

If the alias is new, it also asks:

| Question | What to answer |
|---|---|
| `Server address (IP or DNS name)` | e.g. `203.0.113.10` |
| `Remote user` | The user you log in with on the server, e.g. `root` or `ubuntu`. |
| `SSH port` | Enter (`22`), unless your server uses another port. |
| `Private key` | Enter. It uses `~/.ssh/id_ed25519` and creates it if missing. |
| `Create a key and copy it to the server now?` | `y`. It asks for the server's password once; after that you log in with the key. |

**2. Layout**

| Question | What to answer |
|---|---|
| `Remote folder to expose locally` | The server folder you want in Files, e.g. `/srv`. Enter = `/srv`. |
| `Local mount point` | Enter. It is `~/` plus the alias in capitals, e.g. `~/MY-SERVER`. Must be empty. |
| `Default project` | A folder inside the one above to open from the application menu, e.g. `myapp`. Enter = the folder itself. |
| `Name used in launcher titles` | Enter. It becomes "MY-SERVER Terminal" and "MY-SERVER VS Code" in the application menu. |
| `Extra sshfs options` | Enter (none). |
| `VS Code profile to use` | Enter, or the name of your VS Code profile if you use one. |

**3. Mount**

| Question | What to answer |
|---|---|
| `Mount the server folder automatically at every login?` | `y`, so the folder is back after a restart. |

**Only asked when needed**

| Question | What to answer |
|---|---|
| `Make '/srv' yours on the server now?` | `y` if creating folders in the mounted folder gives "Permission denied". Uses `sudo` on the server; you type its password. |
| `Add a 4G swap file on the server now?` | `y` if the server has little RAM and no swap. Uses `sudo` on the server; you type its password. |

## Skip the questions

```bash
./install.sh --yes --install-deps --host my-server --hostname 203.0.113.10 --user ubuntu --setup-key
```

It uses the defaults above. `./install.sh --help` lists every option.

## More than one server

Run `./install.sh` again and give a different **SSH host alias** for each server. Every server gets its own local folder (e.g. `~/SERVER-A`, `~/SERVER-B`), application-menu launchers, and login mount.

```bash
remote-dev servers            # list all configured servers (* = default)
remote-dev --server NAME code # open a specific server
remote-dev default NAME       # change the default server
remote-dev forget NAME        # remove a server from this machine
```

Inside any mounted folder (`cd ~/SERVER-B/myapp`), `remote-dev` and `code .` automatically pick that server.

## When it finishes

`remote-dev doctor` runs at the end and says what, if anything, to fix. Then:

```bash
remote-dev antigravity  # open the project in Antigravity IDE over SSH
remote-dev code     # open the project in VS Code, on the server
remote-dev help     # every command
```

<details>
<summary>Compare manual SSH with the Ubuntu Files workflow</summary>

![Side-by-side illustration of manual SSH setup and the Ubuntu Files right-click workflow](docs/images/manual-and-ubuntu-files-workflows.webp)

</details>

More: [full guide](docs/GUIDE.md) · uninstall with `./uninstall.sh`
