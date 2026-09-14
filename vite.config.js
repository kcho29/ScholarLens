import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import tailwindcss from '@tailwindcss/vite'
import fs from 'fs'
import path from 'path'
import { spawn } from 'child_process'

// Custom plugin to log API calls to a file
function debugLogger() {
  return {
    name: 'debug-logger',
    configureServer(server) {
      server.middlewares.use('/api/log', (req, res) => {
        if (req.method === 'POST') {
          let body = '';
          req.on('data', chunk => {
            body += chunk.toString();
          });
          req.on('end', () => {
            try {
              const logEntry = `\n--- [${new Date().toISOString()}] LLM API CALL ---\n${body}\n------------------------------------------\n`;
              fs.appendFileSync(path.resolve('llm_debug.log'), logEntry);
              res.statusCode = 200;
              res.end('Logged');
            } catch (err) {
              console.error('Failed to write to log file', err);
              res.statusCode = 500;
              res.end('Error logging');
            }
          });
        } else {
          res.statusCode = 405;
          res.end('Method Not Allowed');
        }
      });
    }
  };
}

// URL Fetch Proxy — fetches web pages server-side to avoid CORS (dev only)
function urlFetchProxy() {
  return {
    name: 'url-fetch-proxy',
    configureServer(server) {
      server.middlewares.use('/api/fetch-url', async (req, res) => {
        if (req.method !== 'GET') {
          res.statusCode = 405;
          res.end(JSON.stringify({ error: 'Method not allowed' }));
          return;
        }
        const parsedUrl = new URL(req.url, 'http://localhost');
        const targetUrl = parsedUrl.searchParams.get('url');
        if (!targetUrl) {
          res.statusCode = 400;
          res.end(JSON.stringify({ error: 'Missing url parameter' }));
          return;
        }
        try {
          const controller = new AbortController();
          const timeout = setTimeout(() => controller.abort(), 10000);
          const response = await fetch(targetUrl, {
            signal: controller.signal,
            headers: {
              'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
              'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
              'Accept-Language': 'en-US,en;q=0.5',
            },
          });
          clearTimeout(timeout);
          const contentType = response.headers.get('content-type') || '';
          const finalUrl = response.url || targetUrl;

          // Handle PDF responses — return binary as base64
          if (contentType.includes('application/pdf')) {
            const buffer = await response.arrayBuffer();
            const base64 = Buffer.from(buffer).toString('base64');
            res.setHeader('Content-Type', 'application/json');
            res.end(JSON.stringify({ pdf: base64, finalUrl, contentType: 'application/pdf' }));
            return;
          }

          if (!contentType.includes('text/html') && !contentType.includes('application/xhtml')) {
            res.statusCode = 422;
            res.setHeader('Content-Type', 'application/json');
            res.end(JSON.stringify({ error: `Unsupported content type: ${contentType}. Only HTML pages and PDFs are supported.` }));
            return;
          }
          const html = await response.text();
          res.setHeader('Content-Type', 'application/json');
          res.end(JSON.stringify({ html, finalUrl }));
        } catch (err) {
          res.statusCode = 502;
          res.setHeader('Content-Type', 'application/json');
          const message = err.name === 'AbortError' ? 'Request timed out (10s)' : err.message || 'Failed to fetch URL';
          res.end(JSON.stringify({ error: message }));
        }
      });
    },
  };
}

// SSH Tunnel Manager — spawns ssh -L for remote LLM inference (dev only)
function sshTunnelPlugin() {
  let sshProcess = null;
  let tunnelState = { connected: false, host: null, localPort: null, error: null };

  function killTunnel() {
    if (sshProcess) {
      sshProcess.kill('SIGTERM');
      sshProcess = null;
      tunnelState = { connected: false, host: null, localPort: null, error: null };
    }
  }

  function readBody(req) {
    return new Promise((resolve, reject) => {
      let body = '';
      req.on('data', chunk => { body += chunk.toString(); });
      req.on('end', () => {
        try { resolve(JSON.parse(body)); }
        catch { reject(new Error('Invalid JSON')); }
      });
      req.on('error', reject);
    });
  }

  return {
    name: 'ssh-tunnel-manager',
    configureServer(server) {
      // Clean up on server close
      server.httpServer?.on('close', killTunnel);

      server.middlewares.use('/api/ssh-tunnel/connect', async (req, res) => {
        if (req.method !== 'POST') {
          res.statusCode = 405;
          res.end(JSON.stringify({ error: 'Method not allowed' }));
          return;
        }
        try {
          const { host, user, sshPort = 22, keyPath, remotePort, localPort } = await readBody(req);
          if (!host || !user || !remotePort || !localPort) {
            res.statusCode = 400;
            res.end(JSON.stringify({ error: 'Missing required fields: host, user, remotePort, localPort' }));
            return;
          }

          // Kill existing tunnel if any
          killTunnel();

          const args = [
            '-N',
            '-L', `${localPort}:localhost:${remotePort}`,
            '-p', String(sshPort),
            '-o', 'ServerAliveInterval=30',
            '-o', 'ServerAliveCountMax=3',
            '-o', 'StrictHostKeyChecking=accept-new',
            '-o', 'ExitOnForwardFailure=yes',
          ];
          if (keyPath) {
            args.push('-i', keyPath);
          }
          args.push(`${user}@${host}`);

          let stderrBuffer = '';
          sshProcess = spawn('ssh', args, { stdio: ['ignore', 'ignore', 'pipe'] });

          sshProcess.stderr.on('data', (data) => {
            stderrBuffer += data.toString();
          });

          sshProcess.on('error', (err) => {
            tunnelState = { connected: false, host, localPort, error: err.message };
            sshProcess = null;
          });

          sshProcess.on('exit', (code) => {
            const error = code !== 0 ? (stderrBuffer.trim() || `SSH exited with code ${code}`) : null;
            tunnelState = { connected: false, host, localPort, error };
            sshProcess = null;
          });

          // Wait briefly for fast failures (bad key, host unreachable, port in use)
          await new Promise(resolve => setTimeout(resolve, 1500));

          if (sshProcess) {
            tunnelState = { connected: true, host, localPort, error: null };
            res.setHeader('Content-Type', 'application/json');
            res.end(JSON.stringify({ ok: true, localPort }));
          } else {
            // Process already exited — it failed
            res.statusCode = 502;
            res.setHeader('Content-Type', 'application/json');
            res.end(JSON.stringify({ error: tunnelState.error || 'SSH tunnel failed to start' }));
          }
        } catch (err) {
          res.statusCode = 400;
          res.setHeader('Content-Type', 'application/json');
          res.end(JSON.stringify({ error: err.message }));
        }
      });

      server.middlewares.use('/api/ssh-tunnel/disconnect', (req, res) => {
        if (req.method !== 'POST') {
          res.statusCode = 405;
          res.end(JSON.stringify({ error: 'Method not allowed' }));
          return;
        }
        killTunnel();
        res.setHeader('Content-Type', 'application/json');
        res.end(JSON.stringify({ ok: true }));
      });

      server.middlewares.use('/api/ssh-tunnel/status', (req, res) => {
        if (req.method !== 'GET') {
          res.statusCode = 405;
          res.end(JSON.stringify({ error: 'Method not allowed' }));
          return;
        }
        res.setHeader('Content-Type', 'application/json');
        res.end(JSON.stringify(tunnelState));
      });
    },
  };
}

// Data Sync — persists app state to .scholarlens-data/ for cross-browser access
function dataSyncPlugin() {
  const DATA_DIR = path.resolve('.scholarlens-data');
  const BLOBS_DIR = path.join(DATA_DIR, 'blobs');
  const STATE_FILE = path.join(DATA_DIR, 'state.json');
  const DOCS_FILE = path.join(DATA_DIR, 'documents.json');

  function ensureDirs() {
    if (!fs.existsSync(DATA_DIR)) fs.mkdirSync(DATA_DIR, { recursive: true });
    if (!fs.existsSync(BLOBS_DIR)) fs.mkdirSync(BLOBS_DIR, { recursive: true });
  }

  function readBody(req) {
    return new Promise((resolve, reject) => {
      const chunks = [];
      req.on('data', chunk => chunks.push(chunk));
      req.on('end', () => resolve(Buffer.concat(chunks)));
      req.on('error', reject);
    });
  }

  function jsonResponse(res, statusCode, data) {
    res.statusCode = statusCode;
    res.setHeader('Content-Type', 'application/json');
    res.end(JSON.stringify(data));
  }

  return {
    name: 'data-sync',
    configureServer(server) {
      ensureDirs();

      // GET /api/sync/state — read state.json
      server.middlewares.use('/api/sync/state', (req, res, next) => {
        if (req.method === 'GET') {
          try {
            if (fs.existsSync(STATE_FILE)) {
              const data = fs.readFileSync(STATE_FILE, 'utf-8');
              res.setHeader('Content-Type', 'application/json');
              res.end(data);
            } else {
              jsonResponse(res, 404, { error: 'No state file' });
            }
          } catch (err) {
            jsonResponse(res, 500, { error: err.message });
          }
          return;
        }

        // PUT /api/sync/state — write state.json
        if (req.method === 'PUT') {
          readBody(req).then(body => {
            try {
              ensureDirs();
              fs.writeFileSync(STATE_FILE, body);
              jsonResponse(res, 200, { ok: true });
            } catch (err) {
              jsonResponse(res, 500, { error: err.message });
            }
          }).catch(err => jsonResponse(res, 400, { error: err.message }));
          return;
        }

        next();
      });

      // GET/PUT /api/sync/documents — read/write documents.json
      server.middlewares.use('/api/sync/documents', (req, res, next) => {
        if (req.method === 'GET') {
          try {
            if (fs.existsSync(DOCS_FILE)) {
              const data = fs.readFileSync(DOCS_FILE, 'utf-8');
              res.setHeader('Content-Type', 'application/json');
              res.end(data);
            } else {
              jsonResponse(res, 404, { error: 'No documents file' });
            }
          } catch (err) {
            jsonResponse(res, 500, { error: err.message });
          }
          return;
        }

        if (req.method === 'PUT') {
          readBody(req).then(body => {
            try {
              ensureDirs();
              fs.writeFileSync(DOCS_FILE, body);
              jsonResponse(res, 200, { ok: true });
            } catch (err) {
              jsonResponse(res, 500, { error: err.message });
            }
          }).catch(err => jsonResponse(res, 400, { error: err.message }));
          return;
        }

        next();
      });

      // GET/PUT/DELETE /api/sync/blob/<id>
      server.middlewares.use('/api/sync/blob', (req, res, next) => {
        // Extract doc ID from URL path after /api/sync/blob/
        const docId = req.url.replace(/^\//, '').replace(/\?.*$/, '');
        if (!docId) {
          jsonResponse(res, 400, { error: 'Missing document ID' });
          return;
        }

        // Sanitize: only allow alphanumeric, hyphens, underscores
        if (!/^[\w-]+$/.test(docId)) {
          jsonResponse(res, 400, { error: 'Invalid document ID' });
          return;
        }

        const blobPath = path.join(BLOBS_DIR, `${docId}.bin`);

        if (req.method === 'GET') {
          try {
            if (fs.existsSync(blobPath)) {
              const stat = fs.statSync(blobPath);
              res.setHeader('Content-Type', 'application/octet-stream');
              res.setHeader('Content-Length', stat.size);
              fs.createReadStream(blobPath).pipe(res);
            } else {
              jsonResponse(res, 404, { error: 'Blob not found' });
            }
          } catch (err) {
            jsonResponse(res, 500, { error: err.message });
          }
          return;
        }

        if (req.method === 'PUT') {
          readBody(req).then(body => {
            try {
              ensureDirs();
              fs.writeFileSync(blobPath, body);
              jsonResponse(res, 200, { ok: true, size: body.length });
            } catch (err) {
              jsonResponse(res, 500, { error: err.message });
            }
          }).catch(err => jsonResponse(res, 400, { error: err.message }));
          return;
        }

        if (req.method === 'DELETE') {
          try {
            if (fs.existsSync(blobPath)) fs.unlinkSync(blobPath);
            jsonResponse(res, 200, { ok: true });
          } catch (err) {
            jsonResponse(res, 500, { error: err.message });
          }
          return;
        }

        next();
      });
    },
  };
}

// https://vite.dev/config/
export default defineConfig({
  plugins: [react(), tailwindcss(), debugLogger(), urlFetchProxy(), sshTunnelPlugin(), dataSyncPlugin()],
})
