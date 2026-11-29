// Logic tests for vscode-guard/extension.js with a mocked `vscode` module and `child_process`.
// Run with Node, or with VS Code's own runtime:  ELECTRON_RUN_AS_NODE=1 <path-to-code> tests/guard.test.js
'use strict';

const Module = require('module');
const path = require('path');
const extPath = path.resolve(__dirname, '../vscode-guard/extension.js');

let pass = 0;
let fail = 0;
const ok = (name, cond) => {
    if (cond) { pass++; console.log('  ✔ ' + name); } else { fail++; console.log('  ✖ ' + name); }
};

function run({ remoteName, mode = 'reopen', folders = [], execResults = [], choice }) {
    const calls = { exec: [], close: 0, errors: [], warnings: [], status: [], log: [] };
    const vscode = {
        env: { remoteName },
        workspace: {
            workspaceFolders: folders,
            getConfiguration: () => ({ get: (k, d) => (k === 'mode' ? mode : k === 'command' ? '' : d) }),
        },
        window: {
            createOutputChannel: () => ({ appendLine: (l) => calls.log.push(l) }),
            showErrorMessage: (m) => calls.errors.push(m),
            showWarningMessage: (m) => { calls.warnings.push(m); return Promise.resolve(choice); },
            setStatusBarMessage: (m) => calls.status.push(m),
        },
        commands: { executeCommand: (c) => { if (c === 'workbench.action.closeWindow') calls.close++; } },
    };
    const cpMock = {
        execFile: (cmd, args, opts, cb) => {
            calls.exec.push([cmd, ...args]);
            const r = execResults.shift() || {};
            setImmediate(() => cb(r.err || null, '', r.stderr || ''));
        },
    };
    const orig = Module._load;
    Module._load = function (req, ...rest) {
        if (req === 'vscode') return vscode;
        if (req === 'child_process') return cpMock;
        return orig.call(this, req, ...rest);
    };
    delete require.cache[extPath];
    const ext = require(extPath);
    Module._load = orig;
    ext.activate();
    return new Promise((resolve) => setTimeout(() => resolve(calls), 40));
}

const dir = (p) => ({ uri: { scheme: 'file', fsPath: p } });
const MOUNTED = '/home/me/DEV-SERVER/odoo';

(async () => {
    let c;

    c = await run({ remoteName: 'ssh-remote', folders: [dir(MOUNTED)] });
    ok('remote window: does nothing', c.exec.length === 0 && c.close === 0);

    c = await run({ mode: 'off', folders: [dir(MOUNTED)] });
    ok('mode "off": does nothing', c.exec.length === 0);

    c = await run({ folders: [] });
    ok('no folder open: does nothing', c.exec.length === 0);

    c = await run({ folders: [{ uri: { scheme: 'vscode-remote', fsPath: '/srv/x' } }] });
    ok('non-file folder: does nothing', c.exec.length === 0);

    c = await run({ folders: [dir('/home/me/projects/app')], execResults: [{ err: new Error('exit 1') }] });
    ok('folder outside the mount: asks remote-dev once, then stays', c.exec.length === 1 && c.exec[0][1] === 'path' && c.close === 0);

    c = await run({ folders: [dir(MOUNTED)], execResults: [{}, {}] });
    ok('inside the mount: checks the path, then reopens remotely',
        c.exec.length === 2 && c.exec[0][1] === 'path' && c.exec[1][1] === 'code' && c.exec[1][2] === MOUNTED);
    ok('…and closes the local window', c.close === 1);
    ok('…and uses ~/.local/bin/remote-dev by default', c.exec[0][0].endsWith('/.local/bin/remote-dev'));
    ok('…and tells the user', c.status.length === 1);

    c = await run({ folders: [dir(MOUNTED)], execResults: [{}, { err: new Error('boom'), stderr: 'extension missing' }] });
    ok('reopen fails: local window is kept', c.close === 0);
    ok('…and the error is shown with the reason', c.errors.length === 1 && c.errors[0].includes('extension missing'));

    c = await run({ mode: 'ask', folders: [dir(MOUNTED)], execResults: [{}, {}], choice: 'Reopen on the server' });
    ok('mode "ask" + accept: reopens and closes', c.warnings.length === 1 && c.exec.length === 2 && c.close === 1);

    c = await run({ mode: 'ask', folders: [dir(MOUNTED)], execResults: [{}], choice: 'Stay local' });
    ok('mode "ask" + decline: stays local', c.warnings.length === 1 && c.exec.length === 1 && c.close === 0);

    c = await run({ mode: 'ask', folders: [dir(MOUNTED)], execResults: [{}], choice: undefined });
    ok('mode "ask" + dismissed: stays local', c.exec.length === 1 && c.close === 0);

    c = await run({ folders: [dir(MOUNTED)], execResults: [{ err: Object.assign(new Error('x'), { code: 1 }), stderr: 'outside the mount point' }] });
    ok('decisions are logged to the output channel', c.log.length >= 3 && c.log.some((l) => l.includes('outside the mount point')));

    console.log(`\n${pass} passed, ${fail} failed`);
    process.exit(fail ? 1 : 0);
})();
