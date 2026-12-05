// DevHub — the parts without `vscode`, so they can be tested with plain Node (tests/devhub.test.js).
'use strict';

const path = require('path');

const AGENT_NAMES = { claude: 'Claude Code', codex: 'Codex', agy: 'Antigravity CLI' };

// devhub prints JSON with --json; on failure it prints {"error": "..."} and exits 1.
function parseOutput(stdout, stderr, code) {
    let data = null;
    try { data = JSON.parse(stdout); } catch (_) { /* not JSON */ }
    if (data && typeof data === 'object' && !Array.isArray(data) && data.error) {
        return { ok: false, error: String(data.error) };
    }
    if (code !== 0 && code !== null && code !== undefined && data === null) {
        return { ok: false, error: (stderr || stdout || 'devhub exited with ' + code).trim().slice(-600) };
    }
    return { ok: true, data };
}

function groupByCompany(projects) {
    const map = new Map();
    for (const p of projects || []) {
        if (!map.has(p.company)) map.set(p.company, []);
        map.get(p.company).push(p);
    }
    return [...map.entries()].sort((a, b) => a[0].localeCompare(b[0]))
        .map(([company, list]) => ({ company, projects: list.sort((a, b) => a.name.localeCompare(b.name)) }));
}

function appState(status) {
    const s = String(status || '').toLowerCase();
    if (!s) return { label: '', icon: 'circle-outline' };
    if (s.startsWith('running') && s.includes('unhealthy')) return { label: 'unhealthy', icon: 'warning' };
    if (s.startsWith('running')) return { label: 'running', icon: 'pass-filled' };
    if (s.startsWith('exited') || s.startsWith('stopped')) return { label: 'stopped', icon: 'circle-slash' };
    if (s.includes('restarting')) return { label: 'restarting', icon: 'sync' };
    return { label: s.split(':')[0], icon: 'question' };
}

const TASK_ICONS = {
    todo: 'circle-large-outline', running: 'sync~spin', review: 'eye', done: 'pass-filled',
    failed: 'error', cancelled: 'circle-slash', queued: 'clock',
};

function taskIcon(t, queued) {
    if (queued) return TASK_ICONS.queued;
    return TASK_ICONS[t.status] || 'circle-large-outline';
}

function taskDescription(t, queued) {
    if (queued) return 'queued';
    const steps = t.steps || [];
    if (t.status === 'running') {
        const i = steps.findIndex((s) => s.status === 'running');
        if (i >= 0) return `running · ${steps[i].role} (${AGENT_NAMES[steps[i].agent] || steps[i].agent}) ${i + 1}/${steps.length}`;
    }
    if (t.status === 'review') return 'review' + (t.verdict ? ` · reviewer: ${t.verdict}` : '');
    return t.status;
}

// Sub-tasks under their parent; a parent that is missing (or deleted) leaves them at the top.
function taskTree(tasks) {
    const byId = new Map((tasks || []).map((t) => [t.id, { task: t, children: [] }]));
    const roots = [];
    for (const node of byId.values()) {
        const p = node.task.parent && byId.get(node.task.parent);
        if (p && p !== node) p.children.push(node); else roots.push(node);
    }
    const order = { running: 0, review: 1, failed: 2, todo: 3, done: 4, cancelled: 5 };
    const sort = (list) => list.sort((a, b) => (order[a.task.status] ?? 9) - (order[b.task.status] ?? 9)
        || Number(a.task.id.slice(1)) - Number(b.task.id.slice(1)));
    const walk = (list) => { sort(list); list.forEach((n) => walk(n.children)); return list; };
    return walk(roots);
}

// Runs at most `max` jobs at once; the rest wait in order. Jobs are async functions that resolve when done.
class Limiter {
    constructor(max) { this.max = Math.max(1, max || 1); this.active = new Set(); this.waiting = []; }
    has(key) { return this.active.has(key) || this.waiting.some((w) => w.key === key); }
    isQueued(key) { return this.waiting.some((w) => w.key === key); }
    run(key, job) {
        if (this.has(key)) return false;
        this.waiting.push({ key, job });
        this.pump();
        return true;
    }
    pump() {
        while (this.active.size < this.max && this.waiting.length) {
            const { key, job } = this.waiting.shift();
            this.active.add(key);
            Promise.resolve().then(job).catch(() => {}).finally(() => { this.active.delete(key); this.pump(); });
        }
    }
    setMax(max) { this.max = Math.max(1, max || 1); this.pump(); }
}

// The shell line a task step runs in its terminal: the step's own command, then its exit code into a file the
// extension watches (the terminal stays open, so you can read what the agent did).
function stepShellLine(current, exitFile) {
    const q = (s) => "'" + String(s).replace(/'/g, "'\\''") + "'";
    return `cd ${q(current.cwd)} && { ${current.command}; }; echo $? > ${q(exitFile)}`;
}

function exitFileFor(task, index) {
    return path.join(task.worktree, '.devhub', 'runs', task.id, `step${index + 1}.exit`);
}

module.exports = {
    AGENT_NAMES, parseOutput, groupByCompany, appState, taskIcon, taskDescription, taskTree, Limiter,
    stepShellLine, exitFileFor,
};
