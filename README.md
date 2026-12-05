# remote-dev-kit

Work on a remote server from your Ubuntu desktop with only VS Code.

- The server's folders show up in Files (and come back after a restart).
- Right-click a folder → **Open in VS Code (Remote)** opens it on the server.
- The VS Code terminal runs on the server, not on your laptop.

Nothing is installed on the server except the VS Code Server that VS Code uploads by itself.

## From an empty server, in one run

`bootstrap.sh` asks for the server's address, its user and password, and your e-mail, then sets up both sides:

```bash
git clone https://github.com/OsamaM0/remote-dev-kit.git
git clone https://github.com/OsamaM0/coolify-platform.git     # next to it
cd remote-dev-kit
./bootstrap.sh
```

1. **Your SSH key on the server.** The password is asked once, hidden, used to copy your key, and never stored.
   The server then turns password logins off.
2. **The server** ([coolify-platform](https://github.com/OsamaM0/coolify-platform)): hardened Coolify, a `dev`
   user without root rights, your projects in `/srv/work/<company>/<project>`, `devhub`, the AI agents' CLIs
   (Claude Code, Codex, Antigravity), and Windmill for scripts (`--no-windmill` to skip it).
3. **This machine:** everything below. The projects folder shows up in Files, and VS Code opens on the server.
4. **DevHub in VS Code** (on the server): your projects by company, each project's AI setup, and a task board
   that runs the agents.

Then sign the agents in once, in a VS Code terminal: `claude`, `codex login`, `agy`. `./bootstrap.sh --help`
lists the options, so nothing is asked: `--host`, `--user`, `--email`, `--domain`, `--agents`, `--plane`.

### DevHub, the VS Code side bar

- **Projects:** every project on the server, by company, with its Coolify app (running, stopped). Click to open.
  **New project** clones a repository (or starts one), writes its AI setup and, if you want, creates the
  Coolify app that deploys it. **Bring in Coolify's apps** gives every app that has a repository a project
  folder linked to it.
- **AI setup (harness):** when a project opens, DevHub writes what each agent reads from the project's
  `.devhub/` folder: `AGENTS.md` (Codex, Antigravity), `CLAUDE.md` and subagents (Claude Code), and the same MCP
  servers for all three (the project's tasks and app, the company's Windmill scripts). Edit `.devhub/rules.md`
  to give every agent your rules.
- **Tasks (orchestrator):** add a task, press Run. It gets its own git worktree and goes step by step: a planner
  (Claude Code) writes the plan, an implementer (Codex) changes the code and runs the tests, a reviewer (Claude
  Code) checks it. Each step runs in a terminal you can watch. Then **Show diff**, **Merge** or **Discard**.
  *Run with…* picks other agents or pipelines; `devhub.maxParallel` (default 2) limits how many run at once, so a
  small server is not overloaded. Nothing runs in the background when no task runs.
- **Status bar:** the project's app; click it to deploy, read its logs, or open it.

From a terminal: `remote-dev project list | new COMPANY/PROJECT [--git URL] [--app] | open | import | doctor`.

## Install (an existing server)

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
| `Remote folder to expose locally` | The server folder you want in Files, e.g. `/srv`. Enter = the user's home folder. |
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

## When it finishes

`remote-dev doctor` runs at the end and says what, if anything, to fix. Then:

```bash
remote-dev code     # open the project in VS Code, on the server
remote-dev help     # every command
```

More: [full guide](docs/GUIDE.md) · uninstall with `./uninstall.sh`
