// Tests for vscode-devhub: the pure helpers (lib.js), and the extension driving a whole task with a mocked
// `vscode` against the real `devhub` command when it is around (DEVHUB_BIN, or ../coolify-platform/devhub).
// Run with Node:  node tests/devhub.test.js
'use strict';

const Module = require('module');
const path = require('path');
const fs = require('fs');
const os = require('os');
const cp = require('child_process');
const lib = require('../vscode-devhub/lib');

let pass = 0;
let fail = 0;
const ok = (name, cond) => {
    if (cond) { pass++; console.log('  ✔ ' + name); } else { fail++; console.log('  ✖ ' + name); }
};

// ---------------------------------------------------------------- lib
ok('parseOutput: JSON', lib.parseOutput('{"a":1}', '', 0).data.a === 1);
ok('parseOutput: devhub error object', lib.parseOutput('{"error":"no task T9"}', '', 1).error === 'no task T9');
ok('parseOutput: crash without JSON', lib.parseOutput('', 'Traceback boom', 1).ok === false);
const g = lib.groupByCompany([{ company: 'b', name: 'z' }, { company: 'a', name: 'y' }, { company: 'b', name: 'c' }]);
ok('groupByCompany: sorted companies and projects', g[0].company === 'a' && g[1].projects.map((p) => p.name).join() === 'c,z');
ok('appState: running:healthy', lib.appState('running:healthy').label === 'running');
ok('appState: running:unhealthy', lib.appState('running:unhealthy').label === 'unhealthy');
ok('appState: exited', lib.appState('exited:unhealthy').label === 'stopped');
ok('appState: empty', lib.appState('').label === '');
const tasks = [
    { id: 'T1', status: 'todo', parent: '' }, { id: 'T2', status: 'running', parent: 'T1' },
    { id: 'T3', status: 'running', parent: '' }, { id: 'T4', status: 'done', parent: 'T99' },
];
const tree = lib.taskTree(tasks);
ok('taskTree: running first, children under parents, orphans at the top', tree.map((n) => n.task.id).join() === 'T3,T1,T4'
    && tree[1].children[0].task.id === 'T2');
ok('taskDescription: running step', lib.taskDescription({ status: 'running', steps: [{ role: 'planner', agent: 'claude', status: 'ok' },
    { role: 'implementer', agent: 'codex', status: 'running' }] }) === 'running · implementer (Codex) 2/2');
ok('taskDescription: review with verdict', lib.taskDescription({ status: 'review', verdict: 'approve' }) === 'review · reviewer: approve');
ok('taskDescription: queued', lib.taskDescription({ status: 'todo' }, true) === 'queued');
const line = lib.stepShellLine({ cwd: "/srv/work/a b/it's", command: 'echo hi' }, '/tmp/x.exit');
ok('stepShellLine: quotes the folder and records the exit code', line === `cd '/srv/work/a b/it'\\''s' && { echo hi; }; echo $? > '/tmp/x.exit'`);
ok('exitFileFor', lib.exitFileFor({ id: 'T3', worktree: '/w' }, 1) === '/w/.devhub/runs/T3/step2.exit');

async function limiterTest() {
    const l = new lib.Limiter(2);
    const order = [];
    const job = (k, ms) => () => new Promise((r) => setTimeout(() => { order.push(k); r(); }, ms));
    l.run('a', job('a', 40)); l.run('b', job('b', 10)); l.run('c', job('c', 5));
    ok('Limiter: third job waits', l.isQueued('c') && !l.isQueued('a'));
    ok('Limiter: the same key twice is refused', l.run('a', job('a', 1)) === false);
    await new Promise((r) => setTimeout(r, 120));
    ok('Limiter: all ran, at most two at once', order.join() === 'b,c,a');
}

// ---------------------------------------------------------------- the extension with a mocked vscode
function findDevhub() {
    const c = [process.env.DEVHUB_BIN, path.resolve(__dirname, '../../coolify-platform/devhub')].filter(Boolean);
    return c.find((p) => fs.existsSync(p));
}

function mockVscode(folder, devhubBin, answers) {
    const calls = { commands: {}, info: [], errors: [], warnings: [], terminals: [], docs: [] };
    class EventEmitter { constructor() { this.l = []; this.event = (f) => this.l.push(f); } fire(x) { this.l.forEach((f) => f(x)); } }
    class TreeItem { constructor(label, state) { this.label = label; this.collapsibleState = state; } }
    const vscode = {
        EventEmitter, TreeItem,
        TreeItemCollapsibleState: { None: 0, Collapsed: 1, Expanded: 2 },
        ThemeIcon: class { constructor(id) { this.id = id; } },
        MarkdownString: class { constructor(v) { this.value = v; } },
        StatusBarAlignment: { Left: 1 }, ProgressLocation: { Notification: 15 },
        Uri: { file: (p) => ({ scheme: 'file', fsPath: p }), parse: (u) => ({ u }) },
        env: { remoteName: 'ssh-remote', openExternal: () => {} },
        workspace: {
            workspaceFolders: [{ uri: { scheme: 'file', fsPath: folder } }],
            getConfiguration: () => ({ get: (k, d) => (k === 'command' ? devhubBin : k === 'maxParallel' ? 2 : d) }),
            onDidChangeConfiguration: () => ({ dispose() {} }),
            openTextDocument: (o) => { calls.docs.push(o); return Promise.resolve(o); },
        },
        window: {
            createOutputChannel: () => ({ appendLine: () => {}, show: () => {} }),
            registerTreeDataProvider: (id, p) => { calls[id] = p; return { dispose() {} }; },
            createStatusBarItem: () => ({ show() {}, hide() {}, dispose() {} }),
            showInformationMessage: (m) => { calls.info.push(m); return Promise.resolve(answers.shift()); },
            showWarningMessage: (m) => { calls.warnings.push(m); return Promise.resolve(answers.shift()); },
            showErrorMessage: (m) => { calls.errors.push(m); return Promise.resolve(); },
            setStatusBarMessage: () => {},
            showTextDocument: () => {},
            showInputBox: () => Promise.resolve(answers.shift()),
            showQuickPick: (items) => Promise.resolve(answers.shift()),
            withProgress: (o, fn) => fn(),
            createTerminal: (o) => {
                const t = { opts: o, sent: [], show() {}, dispose() {},
                    // A real terminal runs the line in a shell; so does this one (with the fake agents on PATH).
                    sendText(text) { t.sent.push(text); cp.exec(text, { shell: '/bin/bash' }); } };
                calls.terminals.push(t);
                return t;
            },
        },
        commands: {
            registerCommand: (id, fn) => { calls.commands[id] = fn; return { dispose() {} }; },
            executeCommand: () => Promise.resolve(),
        },
    };
    return { vscode, calls };
}

async function extensionTest() {
    const devhubBin = findDevhub();
    if (!devhubBin) { console.log('  - skipped: devhub not found (set DEVHUB_BIN)'); return; }
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'devhub-ext-'));
    const bin = path.join(tmp, 'bin');
    fs.mkdirSync(bin);
    const w = (f, s) => { fs.writeFileSync(path.join(bin, f), s); fs.chmodSync(path.join(bin, f), 0o755); };
    w('coolify-platform', '#!/bin/bash\ncase "$1 $2" in "company list") echo "[]";; "app list") echo "[]";; *) exit 1;; esac\n');
    // Fake agents: the planner and reviewer write their notes, the implementer changes the code.
    w('claude', '#!/bin/bash\np="$2"\nf=$(grep -o "\\.devhub/runs/[^ ]*\\(plan\\|review\\)\\.md" <<<"$p" | tail -1)\n' +
        'case "$p" in *"You are the planner"*) f=$(grep -o "\\.devhub/runs/[^ ]*plan\\.md" <<<"$p"|head -1); mkdir -p "$(dirname "$f")"; echo plan > "$f";;\n' +
        ' *"You are the reviewer"*) f=$(grep -o "\\.devhub/runs/[^ ]*review\\.md" <<<"$p"|head -1); mkdir -p "$(dirname "$f")"; printf "ok\\nVERDICT: approve\\n" > "$f";; esac\n');
    w('codex', '#!/bin/bash\necho done > feature.txt\n');
    process.env.PATH = bin + ':' + path.dirname(devhubBin) + ':' + process.env.PATH;
    process.env.DEVHUB_ROOT = path.join(tmp, 'work');
    process.env.HOME = path.join(tmp, 'home');
    fs.mkdirSync(process.env.HOME);
    cp.execFileSync(devhubBin, ['new', 'acme/shop'], { env: process.env });
    const proj = path.join(tmp, 'work', 'acme', 'shop');
    fs.unlinkSync(path.join(proj, 'AGENTS.md'));       // out of date: the extension must write it on opening

    const answers = [];
    const { vscode, calls } = mockVscode(proj, devhubBin, answers);
    const orig = Module._load;
    Module._load = function (req, ...rest) { return req === 'vscode' ? vscode : orig.call(this, req, ...rest); };
    const extPath = path.resolve(__dirname, '../vscode-devhub/extension.js');
    delete require.cache[extPath];
    const ext = require(extPath);
    Module._load = orig;
    const context = { subscriptions: [], globalState: { get: () => new Date().toISOString().slice(0, 10), update() {} } };
    ext.activate(context);
    ok('activate: registers the commands', ['devhub.newProject', 'devhub.runTask', 'devhub.mergeTask', 'devhub.harness'].every((c) => calls.commands[c]));
    await new Promise((r) => setTimeout(r, 1500));
    ok('opening the project writes its AI setup (AGENTS.md)', fs.existsSync(path.join(proj, 'AGENTS.md')));

    answers.push('Add a feature file', 'Create feature.txt', undefined);   // title, body, then dismiss "Run it"
    await calls.commands['devhub.addTask']();
    const board = () => JSON.parse(fs.readFileSync(path.join(proj, '.devhub', 'tasks.json'), 'utf8')).tasks;
    ok('addTask: on the board', board().length === 1 && board()[0].title === 'Add a feature file');
    const items = calls['devhub.tasks'].getChildren();
    ok('tasks view shows it', items.length === 1 && items[0].contextValue === 'task.todo');

    answers.push(undefined);   // dismiss the "ready" message
    await calls.commands['devhub.runTask'](items[0]);
    for (let i = 0; i < 60 && board()[0].status === 'running' || (i < 3); i++) await new Promise((r) => setTimeout(r, 500));
    const t = board()[0];
    ok('runTask: three steps in three terminals', calls.terminals.length === 3 && /planner/.test(calls.terminals[0].opts.name) && /implementer/.test(calls.terminals[1].opts.name));
    ok('runTask: every step ok, task ready for review, reviewer approves', t.status === 'review' && t.steps.every((s) => s.status === 'ok') && t.verdict === 'approve');
    ok('the ready message offers the diff', calls.info.some((m) => /is ready/.test(m)));
    await calls.commands['devhub.showDiff']({ task: t });
    ok('showDiff: the implementer\'s change', calls.docs.some((d) => /feature\.txt/.test(d.content || '')));
    answers.push('Merge');
    await calls.commands['devhub.mergeTask']({ task: t });
    ok('mergeTask: merged into the project', fs.existsSync(path.join(proj, 'feature.txt')) && board()[0].status === 'done');
    ok('no errors shown', calls.errors.length === 0 || (console.log(calls.errors), false));
    context.subscriptions.forEach((s) => s.dispose && s.dispose());
}

(async () => {
    await limiterTest();
    await extensionTest();
    console.log(`\n${pass} passed, ${fail} failed`);
    process.exit(fail ? 1 : 0);
})();
