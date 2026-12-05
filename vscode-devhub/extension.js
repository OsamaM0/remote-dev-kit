// DevHub — part of remote-dev-kit. Runs on the server (a workspace extension), next to your projects.
//
//   * Projects: every project under the server's projects folder, grouped by company, with its Coolify app.
//   * AI setup (the harness): opening a project writes what Claude Code, Codex and Antigravity read
//     (AGENTS.md, CLAUDE.md, .mcp.json, .codex/config.toml, .agents/mcp_config.json, subagents) from .devhub/.
//   * Tasks (the orchestrator): each task runs in its own git worktree, step by step (planner -> implementer ->
//     reviewer by default), each step with the agent you chose, in a terminal you can watch; then you look at
//     the diff and merge it, or throw it away.
//
// All project logic lives in the `devhub` command on the server (one source of truth, also usable without
// VS Code); this file only shows it and starts the agents' terminals.
'use strict';

const vscode = require('vscode');
const cp = require('child_process');
const fs = require('fs');
const path = require('path');
const lib = require('./lib');

let out;                     // output channel
let limiter;                 // how many tasks run at once
let projectDir = null;       // the open project (a folder with .devhub/project.json or a task worktree)
let projectsView, tasksView, statusItem;
const runs = new Map();      // task id -> { terminal, cancelled }

function log(msg) { try { out.appendLine(new Date().toISOString().slice(11, 19) + '  ' + msg); } catch (_) { /* never break */ } }
function cfg(key, def) { return vscode.workspace.getConfiguration('devhub').get(key, def); }

// ---------------------------------------------------------------- the devhub command
function devhub(args, opts = {}) {
    const cmd = cfg('command', '') || 'devhub';
    return new Promise((resolve) => {
        cp.execFile(cmd, [...args, '--json'], {
            cwd: opts.cwd || projectDir || undefined, timeout: opts.timeout || 600000, maxBuffer: 32 * 1024 * 1024,
        }, (err, stdout, stderr) => {
            if (err && err.code === 'ENOENT') {
                resolve({ ok: false, error: `'${cmd}' not found on this server. Install the dev workstation: DEV_WORKSTATION=1 ./install.sh (coolify-platform).` });
                return;
            }
            const r = lib.parseOutput(stdout, stderr, err ? (typeof err.code === 'number' ? err.code : 1) : 0);
            if (!r.ok) log(`devhub ${args.join(' ')}: ${r.error}`);
            resolve(r);
        });
    });
}

async function must(promise, what) {
    const r = await promise;
    if (!r.ok) { vscode.window.showErrorMessage(`DevHub: ${what}: ${r.error}`); throw new Error(r.error); }
    return r.data;
}

function withProgress(title, fn) {
    return vscode.window.withProgress({ location: vscode.ProgressLocation.Notification, title: 'DevHub: ' + title }, fn);
}

function findProject() {
    for (const f of vscode.workspace.workspaceFolders || []) {
        if (f.uri.scheme !== 'file') continue;
        const d = f.uri.fsPath;
        if (fs.existsSync(path.join(d, '.devhub', 'project.json')) || fs.existsSync(path.join(d, '.devhub', 'worktree.json'))) return d;
    }
    return null;
}

function mainProject(d) {
    try { return JSON.parse(fs.readFileSync(path.join(d, '.devhub', 'worktree.json'), 'utf8')).worktree_of || d; } catch (_) { return d; }
}

function readTasks() {
    if (!projectDir) return [];
    try { return JSON.parse(fs.readFileSync(path.join(mainProject(projectDir), '.devhub', 'tasks.json'), 'utf8')).tasks || []; } catch (_) { return []; }
}

function projectInfo() {
    if (!projectDir) return null;
    try { return JSON.parse(fs.readFileSync(path.join(mainProject(projectDir), '.devhub', 'project.json'), 'utf8')); } catch (_) { return null; }
}

// ---------------------------------------------------------------- projects view
class ProjectsProvider {
    constructor() { this.emitter = new vscode.EventEmitter(); this.onDidChangeTreeData = this.emitter.event; this.groups = null; }
    refresh(withStatus) {
        devhub(['list'].concat(withStatus ? ['--status'] : [])).then((r) => {
            this.groups = r.ok ? lib.groupByCompany(r.data) : [];
            this.error = r.ok ? null : r.error;
            this.emitter.fire();
            if (!withStatus && r.ok && r.data.some((p) => p.app_uuid)) this.refresh(true);
        });
    }
    getTreeItem(e) { return e; }
    getChildren(e) {
        if (this.groups === null) { this.refresh(false); return []; }
        if (!e) {
            if (this.error) {
                const it = new vscode.TreeItem(this.error);
                it.iconPath = new vscode.ThemeIcon('warning');
                return [it];
            }
            return this.groups.map((g) => {
                const it = new vscode.TreeItem(g.company, vscode.TreeItemCollapsibleState.Expanded);
                it.iconPath = new vscode.ThemeIcon('organization');
                it.group = g;
                it.contextValue = 'company';
                return it;
            });
        }
        return e.group.projects.map((p) => {
            const it = new vscode.TreeItem(p.name);
            const st = lib.appState(p.app_status);
            it.description = [p.app_uuid ? (st.label || 'app') : '', p.tasks_open ? `${p.tasks_open} open tasks` : ''].filter(Boolean).join(' · ');
            it.tooltip = new vscode.MarkdownString(`**${p.company}/${p.name}**\n\n${p.path}` + (p.app_url ? `\n\n${p.app_url}` : '') + (p.git ? `\n\n${p.git}` : ''));
            it.iconPath = new vscode.ThemeIcon(p.app_uuid ? st.icon : 'folder');
            it.contextValue = p.app_uuid ? 'project.app' : 'project';
            it.project = p;
            it.command = { command: 'devhub.openProject', title: 'Open', arguments: [it] };
            return it;
        });
    }
}

// ---------------------------------------------------------------- tasks view
class TasksProvider {
    constructor() { this.emitter = new vscode.EventEmitter(); this.onDidChangeTreeData = this.emitter.event; }
    refresh() { this.emitter.fire(); }
    getTreeItem(e) { return e; }
    getChildren(e) {
        if (!projectDir) return [];
        if (!e) return lib.taskTree(readTasks()).map(taskItem);
        if (!e.task) return [];
        return (e.task.steps || []).map(stepItem).concat(e.node.children.map(taskItem));
    }
}

function taskItem(n) {
    const t = n.task;
    const queued = limiter.isQueued(t.id);
    const it = new vscode.TreeItem(`${t.id}  ${t.title}`, (n.children.length || (t.steps || []).length)
        ? vscode.TreeItemCollapsibleState.Collapsed : vscode.TreeItemCollapsibleState.None);
    it.description = lib.taskDescription(t, queued);
    it.iconPath = new vscode.ThemeIcon(lib.taskIcon(t, queued));
    it.contextValue = 'task.' + (queued ? 'queued' : t.status);
    it.tooltip = new vscode.MarkdownString(`**${t.id} ${t.title}**\n\n${t.body || ''}` +
        ((t.notes || []).length ? '\n\n---\n' + t.notes.map((x) => `- ${x.text}`).join('\n') : ''));
    it.task = t;
    it.node = n;
    return it;
}

function stepItem(s, i) {
    const it = new vscode.TreeItem(`${i + 1}. ${s.role}`);
    it.description = `${lib.AGENT_NAMES[s.agent] || s.agent} · ${s.status}` + (s.exit ? ` (exit ${s.exit})` : '');
    it.iconPath = new vscode.ThemeIcon({ ok: 'check', failed: 'error', running: 'sync~spin', pending: 'circle-outline' }[s.status] || 'circle-outline');
    return it;
}

// ---------------------------------------------------------------- running tasks
function waitForExit(file, taskId) {
    return new Promise((resolve) => {
        const tick = () => {
            const run = runs.get(taskId);
            if (run && run.cancelled) { resolve(null); return; }
            try {
                const code = parseInt(fs.readFileSync(file, 'utf8').trim(), 10);
                if (!Number.isNaN(code)) { resolve(code); return; }
            } catch (_) { /* not yet */ }
            const t = readTasks().find((x) => x.id === taskId);
            if (!t || t.status !== 'running') { resolve(null); return; }   // reset or discarded meanwhile
            setTimeout(tick, 2000);
        };
        tick();
    });
}

async function driveTask(taskId, startArgs) {
    let res = startArgs ? await devhub(['task', 'start', taskId, ...startArgs])
        : await devhub(['task', 'show', taskId]);
    if (!res.ok) { vscode.window.showErrorMessage(`DevHub: ${taskId}: ${res.error}`); return; }
    tasksView.refresh();
    let t = res.data;
    let resumed = !startArgs;      // a task that was running when this window opened: its step may still run
    runs.set(taskId, { cancelled: false });
    while (t && t.status === 'running' && t.current) {
        const cur = t.current;
        const exitFile = lib.exitFileFor(t, cur.index);
        let code;
        if (resumed) {
            // Never start a step twice: wait for the terminal that already runs it (VS Code keeps terminals across
            // reloads). If that terminal is gone, Stop the task and Run it again.
            if (!fs.existsSync(exitFile)) log(`${t.id}: step ${cur.index + 1} still running from before; waiting for it`);
            code = await waitForExit(exitFile, taskId);
        } else {
            try { fs.unlinkSync(exitFile); } catch (_) { /* none */ }
            const term = vscode.window.createTerminal({
                name: `${t.id} · ${cur.role} (${lib.AGENT_NAMES[cur.agent] || cur.agent})`, cwd: cur.cwd,
                iconPath: new vscode.ThemeIcon('hubot'),
            });
            runs.get(taskId).terminal = term;
            term.sendText(lib.stepShellLine(cur, exitFile), true);
            if (cfg('showTerminals', true)) term.show(true);
            log(`${t.id}: step ${cur.index + 1} ${cur.role} with ${cur.agent}`);
            code = await waitForExit(exitFile, taskId);
        }
        resumed = false;
        if (code === null) { log(`${t.id}: stopped`); break; }
        res = await devhub(['task', 'step', taskId, '--index', String(cur.index), '--exit', String(code)]);
        if (!res.ok) { vscode.window.showErrorMessage(`DevHub: ${taskId}: ${res.error}`); break; }
        t = res.data;
        tasksView.refresh();
    }
    runs.delete(taskId);
    tasksView.refresh();
    if (!t) return;
    if (t.status === 'review') {
        const verdict = t.verdict ? ` The reviewer says: ${t.verdict}.` : '';
        const pick = await vscode.window.showInformationMessage(`DevHub: ${t.id} "${t.title}" is ready.${verdict}`, 'Show diff', 'Merge', 'Open worktree');
        if (pick === 'Show diff') showDiff(t.id);
        if (pick === 'Merge') mergeTask(t.id);
        if (pick === 'Open worktree') openFolder(t.worktree);
    } else if (t.status === 'failed') {
        const pick = await vscode.window.showWarningMessage(`DevHub: ${t.id} stopped: ${((t.notes || []).slice(-1)[0] || {}).text || 'a step failed'}`, 'Show diff', 'Run again');
        if (pick === 'Show diff') showDiff(t.id);
        if (pick === 'Run again') runTask({ task: t }, true);
    }
}

function startTask(taskId, startArgs) {
    if (!limiter.run(taskId, () => driveTask(taskId, startArgs))) {
        vscode.window.showInformationMessage(`DevHub: ${taskId} is already running or queued.`);
        return;
    }
    if (limiter.isQueued(taskId)) {
        vscode.window.showInformationMessage(`DevHub: ${taskId} waits: ${limiter.max} tasks run at once (setting devhub.maxParallel).`);
    }
    tasksView.refresh();
}

async function runTask(item, choose) {
    const t = item && item.task;
    if (!t) return;
    let args = ['--pipeline', cfg('defaultPipeline', 'default'), '--autonomy', cfg('autonomy', 'auto')];
    if (choose) {
        const pipelines = readPipelines();
        const picks = Object.entries(pipelines).map(([name, steps]) => ({
            label: '$(list-ordered) ' + name, description: steps.map((s) => `${s.role}: ${lib.AGENT_NAMES[s.agent] || s.agent}`).join(' → '), args: ['--pipeline', name],
        })).concat(Object.keys(lib.AGENT_NAMES).map((a) => ({
            label: '$(hubot) ' + lib.AGENT_NAMES[a] + ' alone', description: 'one step: implementer', args: ['--agent', a],
        })));
        const p = await vscode.window.showQuickPick(picks, { title: `Run ${t.id} with…` });
        if (!p) return;
        const mode = await vscode.window.showQuickPick([
            { label: 'auto', description: 'the agents work without asking (in the task\'s own worktree)' },
            { label: 'interactive', description: 'each agent opens its own screen; you approve and quit it to go on' },
        ], { title: 'How should the agents work?' });
        if (!mode) return;
        args = [...p.args, '--autonomy', mode.label];
    }
    startTask(t.id, args);
}

function readPipelines() {
    try {
        return JSON.parse(fs.readFileSync(path.join(projectDir, '.devhub', 'pipeline.json'), 'utf8')).pipelines;
    } catch (_) {
        return { default: [{ role: 'planner', agent: 'claude' }, { role: 'implementer', agent: 'codex' }, { role: 'reviewer', agent: 'claude' }] };
    }
}

async function showDiff(taskId) {
    const r = await devhub(['task', 'diff', taskId]);
    if (!r.ok) { vscode.window.showErrorMessage('DevHub: ' + r.error); return; }
    const doc = await vscode.workspace.openTextDocument({ language: 'diff', content: r.data.diff || '(no changes)' });
    vscode.window.showTextDocument(doc, { preview: true });
}

async function mergeTask(taskId) {
    const ok = await vscode.window.showWarningMessage(`Merge ${taskId} into the project's current branch?`, { modal: true }, 'Merge');
    if (ok !== 'Merge') return;
    const r = await devhub(['task', 'merge', taskId]);
    if (r.ok) vscode.window.showInformationMessage(`DevHub: ${taskId} merged.`);
    else vscode.window.showErrorMessage('DevHub: ' + r.error);
    tasksView.refresh();
}

function openFolder(folder) {
    // From a workspace extension, a file URI is a path on this same server: VS Code opens it remotely.
    vscode.commands.executeCommand('vscode.openFolder', vscode.Uri.file(folder), { forceNewWindow: true });
}

// ---------------------------------------------------------------- the AI setup, the app, the checks
async function harness(manual) {
    if (!projectDir) { if (manual) vscode.window.showWarningMessage('DevHub: open a project first.'); return; }
    const check = await devhub(['harness', projectDir, '--check']);
    if (check.ok && check.data && !check.data.stale) {
        if (manual) vscode.window.showInformationMessage('DevHub: the AI setup is up to date.' + ((check.data.kept || []).length ? ` Changed by hand (kept): ${check.data.kept.join(', ')}` : ''));
        return;
    }
    const r = await devhub(['harness', projectDir]);
    if (!r.ok) { vscode.window.showErrorMessage('DevHub: AI setup: ' + r.error); return; }
    if ((r.data.changed || []).length) {
        vscode.window.setStatusBarMessage(`$(hubot) DevHub: AI setup written (${r.data.changed.length} files)`, 6000);
        log('AI setup: ' + r.data.changed.join(', '));
    }
}

async function updateStatus() {
    const info = projectInfo();
    if (!info) { statusItem.hide(); return; }
    statusItem.text = `$(server-process) ${info.company}/${info.name}`;
    statusItem.tooltip = 'DevHub: this project';
    statusItem.show();
    const uuid = (info.coolify || {}).app_uuid;
    if (!uuid) return;
    const r = await devhub(['app', 'status']);
    if (r.ok) {
        const st = lib.appState(r.data.status);
        statusItem.text = `$(${st.icon}) ${info.company}/${info.name} · ${st.label || 'app'}`;
        statusItem.tooltip = `Coolify app ${r.data.name}: ${r.data.status}\n${(r.data.fqdn || '').split(',')[0]}`;
        statusItem.appUrl = (r.data.fqdn || '').split(',')[0];
    }
}

async function projectMenu() {
    const info = projectInfo();
    const hasApp = info && info.coolify && info.coolify.app_uuid;
    const items = [
        { label: '$(add) New task', cmd: 'devhub.addTask' },
        { label: '$(hubot) Rewrite the AI setup', cmd: 'devhub.harness' },
    ].concat(hasApp ? [
        { label: '$(rocket) Deploy', cmd: 'devhub.deploy' },
        { label: '$(output) App logs', cmd: 'devhub.logs' },
        { label: '$(link-external) Open the app', cmd: 'devhub.openApp' },
    ] : [{ label: '$(link) Link to a Coolify app…', cmd: 'devhub.link' }]).concat([
        { label: '$(checklist) Check the setup (doctor)', cmd: 'devhub.doctor' },
    ]);
    const p = await vscode.window.showQuickPick(items, { title: info ? `${info.company}/${info.name}` : 'DevHub' });
    if (p) vscode.commands.executeCommand(p.cmd);
}

async function doctor(quiet) {
    const r = await devhub(['doctor']);
    if (!r.ok) { if (!quiet) vscode.window.showErrorMessage('DevHub: ' + r.error); return; }
    const bad = r.data.filter((c) => !c.ok);
    out.appendLine('');
    for (const c of r.data) out.appendLine(`${c.ok ? '✔' : '✖'} ${c.name}: ${c.detail}${c.ok || !c.fix ? '' : '   → ' + c.fix}`);
    if (!bad.length) { if (!quiet) vscode.window.showInformationMessage('DevHub: everything is set up.'); return; }
    const pick = await vscode.window.showWarningMessage(`DevHub: ${bad.map((c) => c.name).join(', ')} — ${bad[0].fix}`, 'Details', 'Open terminal');
    if (pick === 'Details') out.show();
    if (pick === 'Open terminal') vscode.window.createTerminal({ name: 'DevHub setup' }).show();
}

// ---------------------------------------------------------------- activation
function activate(context) {
    out = vscode.window.createOutputChannel('DevHub');
    limiter = new lib.Limiter(cfg('maxParallel', 2));
    projectDir = findProject();
    log(`activated (remote: ${vscode.env.remoteName || 'none'}, project: ${projectDir || 'none'})`);

    const projects = new ProjectsProvider();
    tasksView = new TasksProvider();
    projectsView = projects;
    context.subscriptions.push(
        vscode.window.registerTreeDataProvider('devhub.projects', projects),
        vscode.window.registerTreeDataProvider('devhub.tasks', tasksView),
    );
    vscode.commands.executeCommand('setContext', 'devhub.inProject', !!projectDir);
    statusItem = vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Left, 50);
    statusItem.command = 'devhub.projectMenu';
    context.subscriptions.push(statusItem);

    const reg = (id, fn) => context.subscriptions.push(vscode.commands.registerCommand(id, fn));
    reg('devhub.refresh', () => { projects.refresh(true); tasksView.refresh(); updateStatus(); });
    reg('devhub.openProject', (it) => it && it.project && openFolder(it.project.path));
    reg('devhub.projectMenu', projectMenu);
    reg('devhub.harness', () => harness(true));
    reg('devhub.doctor', () => doctor(false));
    reg('devhub.newProject', async () => {
        const name = await vscode.window.showInputBox({ title: 'New project (1/3)', prompt: 'company/project', placeHolder: 'acme/shop-api',
            validateInput: (v) => /^[A-Za-z0-9][\w.-]*\/[A-Za-z0-9][\w.-]*$/.test(v) ? null : 'company/project, letters, digits, - and _' });
        if (!name) return;
        const git = await vscode.window.showInputBox({ title: 'New project (2/3)', prompt: 'Git repository to clone (empty: a new repository)', placeHolder: 'https://github.com/acme/shop-api.git' });
        if (git === undefined) return;
        const args = ['new', name];
        if (git) args.push('--git', git);
        if (git) {
            const app = await vscode.window.showQuickPick([
                { label: 'No app', description: 'just the folder' },
                { label: 'Create a Coolify app', description: 'deploys this repository (Nixpacks), on its own domain' },
            ], { title: 'New project (3/3)' });
            if (!app) return;
            if (app.label.startsWith('Create')) {
                const port = await vscode.window.showInputBox({ prompt: 'Port the app listens on', value: '3000', validateInput: (v) => /^\d{2,5}$/.test(v) ? null : 'a port number' });
                if (!port) return;
                args.push('--app', '--port', port);
            }
        }
        const res = await withProgress(`creating ${name}`, () => devhub(args));
        if (!res.ok) { vscode.window.showErrorMessage('DevHub: ' + res.error); return; }
        projects.refresh(true);
        const pick = await vscode.window.showInformationMessage(`DevHub: ${name} is ready in ${res.data.path}.`, 'Open');
        if (pick === 'Open') openFolder(res.data.path);
    });
    reg('devhub.import', async () => {
        const res = await withProgress('bringing in Coolify\'s apps', () => devhub(['import']));
        if (!res.ok) { vscode.window.showErrorMessage('DevHub: ' + res.error); return; }
        projects.refresh(true);
        vscode.window.showInformationMessage(res.data.length ? `DevHub: ${res.data.length} apps now have a project folder.` : 'DevHub: every Coolify app with a repository already has a folder.');
        res.data.forEach((i) => log(`import ${i.app}: ${i.path} (${i.result})`));
    });
    reg('devhub.link', async () => {
        if (!projectDir) { vscode.window.showWarningMessage('DevHub: open a project first.'); return; }
        const apps = await must(devhub(['apps']), 'Coolify apps').catch(() => null);
        if (!apps) return;
        const p = await vscode.window.showQuickPick(apps.map((a) => ({
            label: a.name, description: `${a.project} · ${lib.appState(a.status).label}`, detail: [a.git, (a.fqdn || '').split(',')[0]].filter(Boolean).join('  ·  '), uuid: a.uuid,
        })), { title: 'Link this project to a Coolify app', matchOnDescription: true, matchOnDetail: true });
        if (!p) return;
        const r = await devhub(['link', projectDir, p.uuid]);
        if (r.ok) { updateStatus(); vscode.window.showInformationMessage(`DevHub: linked to ${p.label}.`); } else vscode.window.showErrorMessage('DevHub: ' + r.error);
    });
    reg('devhub.deploy', async (it) => {
        const cwd = it && it.project ? it.project.path : projectDir;
        const r = await withProgress('deploying', () => devhub(['app', 'deploy'], { cwd }));
        if (r.ok) vscode.window.showInformationMessage('DevHub: deployment queued in Coolify.'); else vscode.window.showErrorMessage('DevHub: ' + r.error);
        setTimeout(updateStatus, 20000);
    });
    reg('devhub.logs', async (it) => {
        const cwd = it && it.project ? it.project.path : projectDir;
        const r = await devhub(['app', 'logs', '--lines', '300'], { cwd });
        if (!r.ok) { vscode.window.showErrorMessage('DevHub: ' + r.error); return; }
        const doc = await vscode.workspace.openTextDocument({ language: 'log', content: r.data.logs || '(no output)' });
        vscode.window.showTextDocument(doc, { preview: true });
    });
    reg('devhub.openApp', () => statusItem.appUrl && vscode.env.openExternal(vscode.Uri.parse(statusItem.appUrl)));
    reg('devhub.addTask', async (it) => {
        if (!projectDir) { vscode.window.showWarningMessage('DevHub: open a project first.'); return; }
        const title = await vscode.window.showInputBox({ title: 'New task', prompt: 'What should be done? (one line)' });
        if (!title) return;
        const body = await vscode.window.showInputBox({ title: 'New task', prompt: 'Details for the agents (optional): acceptance criteria, files, links' });
        if (body === undefined) return;
        const args = ['task', 'add', title];
        if (body) args.push('--body', body);
        if (it && it.task) args.push('--parent', it.task.id);
        const r = await devhub(args);
        if (!r.ok) { vscode.window.showErrorMessage('DevHub: ' + r.error); return; }
        tasksView.refresh();
        const pick = await vscode.window.showInformationMessage(`DevHub: ${r.data.id} added.`, 'Run it', 'Run with…');
        if (pick) runTask({ task: r.data }, pick === 'Run with…');
    });
    reg('devhub.runTask', (it) => runTask(it, false));
    reg('devhub.runTaskWith', (it) => runTask(it, true));
    reg('devhub.showDiff', (it) => it && it.task && showDiff(it.task.id));
    reg('devhub.mergeTask', (it) => it && it.task && mergeTask(it.task.id));
    reg('devhub.openWorktree', (it) => it && it.task && it.task.worktree && openFolder(it.task.worktree));
    reg('devhub.showNotes', async (it) => {
        const t = it && it.task;
        const dir = t && t.worktree && path.join(t.worktree, '.devhub', 'runs', t.id);
        const files = dir && fs.existsSync(dir) ? fs.readdirSync(dir).filter((f) => f.endsWith('.md') && !f.includes('.prompt.')) : [];
        if (!files.length) { vscode.window.showInformationMessage('DevHub: no notes yet (plan.md, implementation.md, review.md appear as the steps run).'); return; }
        for (const f of files) vscode.window.showTextDocument(vscode.Uri.file(path.join(dir, f)), { preview: false });
    });
    reg('devhub.stopTask', async (it) => {
        const t = it && it.task;
        if (!t) return;
        const sure = await vscode.window.showWarningMessage(`Stop ${t.id}? Its agent is stopped, its worktree and branch are deleted, and it goes back to todo.`, { modal: true }, 'Stop');
        if (sure !== 'Stop') return;
        const run = runs.get(t.id);
        if (run) { run.cancelled = true; if (run.terminal) run.terminal.dispose(); }
        const r = await devhub(['task', 'reset', t.id]);
        if (!r.ok) vscode.window.showErrorMessage('DevHub: ' + r.error);
        tasksView.refresh();
    });
    reg('devhub.discardTask', async (it) => {
        const t = it && it.task;
        if (!t) return;
        const ok = await vscode.window.showWarningMessage(`Discard ${t.id}? Its worktree and branch are deleted.`, { modal: true }, 'Discard');
        if (ok !== 'Discard') return;
        const run = runs.get(t.id);
        if (run) { run.cancelled = true; if (run.terminal) run.terminal.dispose(); }
        const r = await devhub(['task', 'discard', t.id]);
        if (!r.ok) vscode.window.showErrorMessage('DevHub: ' + r.error);
        tasksView.refresh();
    });
    reg('devhub.markDone', async (it) => {
        if (!it || !it.task) return;
        await devhub(['task', 'update', it.task.id, '--status', 'done']);
        tasksView.refresh();
    });

    // The board changes when agents add tasks through the devhub MCP server, or from a terminal.
    if (projectDir) {
        const board = path.join(mainProject(projectDir), '.devhub');
        try {
            const w = fs.watch(board, (ev, f) => { if (f === 'tasks.json') tasksView.refresh(); });
            context.subscriptions.push({ dispose: () => w.close() });
        } catch (_) { /* refresh by hand */ }
    }
    context.subscriptions.push(vscode.workspace.onDidChangeConfiguration((e) => {
        if (e.affectsConfiguration('devhub.maxParallel')) limiter.setMax(cfg('maxParallel', 2));
    }));

    // On opening: the AI setup, the status, the tasks still running from before, and (once a day) the checks.
    if (projectDir && cfg('autoHarness', true)) harness(false);
    updateStatus();
    const timer = setInterval(updateStatus, 5 * 60 * 1000);
    context.subscriptions.push({ dispose: () => clearInterval(timer) });
    for (const t of readTasks()) if (t.status === 'running' && !runs.has(t.id)) limiter.run(t.id, () => driveTask(t.id, null));
    const day = new Date().toISOString().slice(0, 10);
    if (context.globalState.get('devhub.doctorDay') !== day) {
        context.globalState.update('devhub.doctorDay', day);
        doctor(true);
    }
}

function deactivate() {}

module.exports = { activate, deactivate };
