// Valida un HTML en Edge headless via CDP: captura console.error, exceptionThrown y verifica <canvas> no negro
const { spawn } = require('child_process');
const http = require('http');
const fs = require('fs');
const path = require('path');

const htmlPath = process.argv[2];
const edgePath = 'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe';
if (!htmlPath || !fs.existsSync(htmlPath) || !fs.existsSync(edgePath)) {
    console.log(JSON.stringify({ ok: false, reason: 'missing_file_or_edge' }));
    process.exit(0);
}

const port = 9333 + Math.floor(Math.random() * 500);
const userDir = path.join(require('os').tmpdir(), 'edge_bench_chk_' + port);

const proc = spawn(edgePath, [
    '--headless=new',
    `--remote-debugging-port=${port}`,
    `--user-data-dir=${userDir}`,
    '--enable-webgl',
    '--use-angle=swiftshader',
    '--enable-unsafe-swiftshader',
    '--no-first-run',
    '--disable-gpu-sandbox',
    'about:blank'
], { stdio: 'ignore' });

function getJson(url) {
    return new Promise((resolve, reject) => {
        http.get(url, res => {
            let d = '';
            res.on('data', c => d += c);
            res.on('end', () => { try { resolve(JSON.parse(d)); } catch (e) { reject(e); } });
        }).on('error', reject);
    });
}

(async () => {
    let targets = null;
    for (let i = 0; i < 25; i++) {
        try {
            targets = await getJson(`http://127.0.0.1:${port}/json/list`);
            if (targets && targets.length > 0) break;
        } catch {}
        await new Promise(r => setTimeout(r, 200));
    }
    if (!targets || !targets.length) {
        console.log(JSON.stringify({ ok: false, reason: 'edge_cdp_timeout' }));
        proc.kill();
        process.exit(0);
    }

    const pageTarget = targets.find(t => t.type === 'page') || targets[0];
    const ws = new WebSocket(pageTarget.webSocketDebuggerUrl);
    let msgId = 1;
    const pending = new Map();
    const errors = [];

    function send(method, params = {}) {
        return new Promise((resolve) => {
            const id = msgId++;
            pending.set(id, resolve);
            ws.send(JSON.stringify({ id, method, params }));
        });
    }

    ws.onmessage = (ev) => {
        const msg = JSON.parse(ev.data);
        if (msg.id && pending.has(msg.id)) {
            pending.get(msg.id)(msg.result);
            pending.delete(msg.id);
        } else if (msg.method === 'Runtime.exceptionThrown') {
            const ex = msg.params.exceptionDetails;
            errors.push(ex.exception ? (ex.exception.description || ex.text) : ex.text);
        } else if (msg.method === 'Runtime.consoleAPICalled' && msg.params.type === 'error') {
            errors.push(msg.params.args.map(a => a.value || a.description || '').join(' '));
        }
    };

    await new Promise(r => ws.onopen = r);
    await send('Runtime.enable');
    await send('Page.enable');
    await send('Log.enable');
    const fileUrl = 'file:///' + htmlPath.replace(/\\/g, '/');
    await send('Page.navigate', { url: fileUrl });
    await new Promise(r => setTimeout(r, 3500));

    const evalRes = await send('Runtime.evaluate', {
        expression: `(() => {
            const c = document.querySelector('canvas');
            const title = document.title;
            const bodyLen = document.body ? document.body.innerHTML.length : 0;
            if (!c) return { hasCanvas: false, title, bodyLen, w: 0, h: 0, nonBlack: 0 };
            let nonBlack = 0;
            try {
                const d = c.toDataURL('image/png');
                nonBlack = d.length > 5000 ? 100 : 0;
                const gl = c.getContext('webgl2') || c.getContext('webgl');
                if (gl) {
                    const w = Math.min(c.width, 64), h = Math.min(c.height, 64);
                    const px = new Uint8Array(w * h * 4);
                    gl.readPixels(Math.floor(c.width/2 - w/2), Math.floor(c.height/2 - h/2), w, h, gl.RGBA, gl.UNSIGNED_BYTE, px);
                    let cnt = 0;
                    for (let i = 0; i < px.length; i += 4) {
                        if (px[i] > 15 || px[i+1] > 15 || px[i+2] > 15) cnt++;
                    }
                    if (cnt > 0) nonBlack = cnt;
                }
            } catch (e) {}
            return { hasCanvas: true, title, bodyLen, w: c.width, h: c.height, nonBlack };
        })()`,
        returnByValue: true
    });

    const val = (evalRes && evalRes.result && evalRes.result.value) ? evalRes.result.value : { hasCanvas: false };
    const ok = val.hasCanvas && errors.length === 0 && (val.nonBlack > 0);
    console.log(JSON.stringify({ ok, hasCanvas: val.hasCanvas, w: val.w, h: val.h, nonBlack: val.nonBlack, errors: errors.slice(0, 5) }));
    ws.close();
    proc.kill();
    try { fs.rmSync(userDir, { recursive: true, force: true }); } catch {}
    process.exit(0);
})();
