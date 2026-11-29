// Remote Dev Guard — part of remote-dev-kit.
//
// A VS Code window that opens a folder through the local sshfs mount is a LOCAL window:
// its terminal, Git and extensions run on your laptop. This extension notices that and
// reopens the same folder through Remote-SSH, so everything runs on the server.
//
// All path logic lives in `remote-dev` (one source of truth):
//   remote-dev path <dir>   exits 0 only if <dir> is inside the mounted remote folder
//   remote-dev code <dir>   opens it with Remote-SSH
'use strict';

const vscode = require('vscode');
const cp = require('child_process');
const os = require('os');
const path = require('path');

let channel;
function log(msg) {
    try { channel.appendLine(new Date().toISOString() + '  ' + msg); } catch (_) { /* logging must never break the extension */ }
}

function activate() {
    channel = vscode.window.createOutputChannel('Remote Dev Guard');
    log('activated, remoteName=' + (vscode.env.remoteName || 'none (local window)') +
        ', trusted=' + (vscode.workspace.isTrusted === undefined ? 'n/a' : vscode.workspace.isTrusted));
    // Already a remote window (SSH, WSL, container…): terminals are not local, nothing to do.
    if (vscode.env.remoteName) { log('remote window: nothing to do'); return; }

    const cfg = vscode.workspace.getConfiguration('remoteDevGuard');
    const mode = cfg.get('mode', 'reopen');
    if (mode === 'off') { log('mode is off'); return; }

    const folders = (vscode.workspace.workspaceFolders || []).filter((f) => f.uri.scheme === 'file');
    if (folders.length === 0) { log('no local folder open: nothing to do'); return; }

    const target = folders[0].uri.fsPath;
    const cmd = cfg.get('command') || path.join(os.homedir(), '.local', 'bin', 'remote-dev');

    log('checking ' + target + ' with: ' + cmd + ' path');
    // Is this folder inside the mount? (non-zero exit = no, or the kit is not installed)
    cp.execFile(cmd, ['path', target], { timeout: 8000 }, (err, stdout, stderr) => {
        if (err) {
            log('not reopening: ' + String((stderr || err.message || '')).trim() + ' (exit ' + err.code + ')');
            return;
        }
        log('inside the mount -> remote path ' + String(stdout).trim() + ', mode=' + mode);

        const reopen = () => {
            cp.execFile(cmd, ['code', target], { timeout: 30000 }, (e, _stdout, stderr) => {
                if (e) {
                    log('reopen failed: ' + String(stderr || e.message).trim());
                    vscode.window.showErrorMessage(
                        'Remote Dev Guard: could not reopen on the server. ' + ((stderr || e.message || '') + '').trim()
                    );
                    return;
                }
                // The remote window is opening; retire this local one.
                log('remote window requested; closing this local window');
                vscode.commands.executeCommand('workbench.action.closeWindow');
            });
        };

        if (mode === 'ask') {
            vscode.window
                .showWarningMessage(
                    'This folder lives on your server, but this is a LOCAL window: the terminal, Git and extensions run on your own machine.',
                    'Reopen on the server',
                    'Stay local'
                )
                .then((choice) => {
                    if (choice === 'Reopen on the server') reopen();
                });
            return;
        }

        vscode.window.setStatusBarMessage('Remote Dev Guard: reopening on the server…', 8000);
        reopen();
    });
}

function deactivate() {}

module.exports = { activate, deactivate };
