#!/usr/bin/env node
// @ts-check
'use strict';

const http = require('node:http');
const fs = require('node:fs');
const fsp = require('node:fs/promises');
const path = require('node:path');
const { pipeline } = require('node:stream/promises');

/** @typedef {{ ip: string, port: number, directory: string }} Options */
/** @typedef {{ file: string, redirect: string | null } | null} Route */
/** @typedef {{ path: string }} ChangeMessage */

const ENDPOINT = '/__hot_reload/events';
const DEBOUNCE_MS = 90;

/** @type {Readonly<Record<string, string>>} */
const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.htm': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.cjs': 'text/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.map': 'application/json; charset=utf-8',
  '.txt': 'text/plain; charset=utf-8',
  '.xml': 'application/xml; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.gif': 'image/gif',
  '.webp': 'image/webp',
  '.avif': 'image/avif',
  '.ico': 'image/x-icon',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
  '.ttf': 'font/ttf',
  '.otf': 'font/otf',
  '.wasm': 'application/wasm',
  '.pdf': 'application/pdf',
  '.mp3': 'audio/mpeg',
  '.mp4': 'video/mp4',
  '.webm': 'video/webm',
};

/**
 * @param {string[]} args
 * @returns {Options | null} Null means --help was requested.
 */
function parseArgs(args) {
  /** @type {Options} */
  const options = { ip: 'localhost', port: 8000, directory: process.cwd() };
  /** @type {string[]} */
  const positional = [];
  let optionsEnded = false;

  for (let i = 0; i < args.length; i++) {
    const arg = args[i];
    if (!optionsEnded && (arg === '--help' || arg === '-h')) return null;
    if (!optionsEnded && arg === '--') {
      optionsEnded = true;
      continue;
    }
    if (!optionsEnded && (arg === '--ip' || arg === '--port')) {
      const value = args[++i];
      if (!value || value.startsWith('--')) throw new Error(`${arg} requires a value`);
      if (arg === '--ip') {
        options.ip = value;
      } else {
        if (!/^\d+$/.test(value)) throw new Error(`Invalid port: ${value}`);
        const port = Number(value);
        if (!Number.isSafeInteger(port) || port > 65535) {
          throw new Error(`Invalid port: ${value}`);
        }
        options.port = port;
      }
    } else if (!optionsEnded && arg.startsWith('-')) {
      throw new Error(`Unknown option: ${arg}`);
    } else {
      positional.push(arg);
    }
  }
  if (positional.length > 1) throw new Error('Expected at most one directory');
  if (positional.length === 1) options.directory = positional[0];
  return options;
}

/**
 * This function is serialized into the served HTML; it runs ONLY in browsers.
 * Keeping it as a real JS function makes its body type-checkable with JSDoc.
 * @param {string} servedFile URL pathname of the actual HTML file.
 */
function hotReloadClient(servedFile) {
  /** @param {string} input @returns {string | null} */
  function localPath(input) {
    try {
      const url = new URL(input, document.baseURI);
      return url.origin === location.origin ? url.pathname : null;
    } catch {
      return null;
    }
  }

  /** @returns {Set<string>} */
  function dependencies() {
    const result = new Set([servedFile, location.pathname]);
    const elements = document.querySelectorAll(
      'link[href], script[src], img[src], img[srcset], source[src], ' +
      'source[srcset], video[src], video[poster], audio[src], ' +
      'iframe[src], embed[src], object[data]'
    );
    for (const element of elements) {
      for (const attribute of ['href', 'src', 'poster', 'data']) {
        const value = element.getAttribute(attribute);
        if (value) {
          const pathname = localPath(value);
          if (pathname !== null) result.add(pathname);
        }
      }
      const srcset = element.getAttribute('srcset');
      if (srcset) {
        for (const candidate of srcset.split(',')) {
          const url = candidate.trim().split(/\s+/, 1)[0];
          const pathname = localPath(url);
          if (pathname !== null) result.add(pathname);
        }
      }
    }
    // Includes CSS @imports, fonts, fetches and module imports that have loaded.
    for (const resource of performance.getEntriesByType('resource')) {
      const pathname = localPath(resource.name);
      if (pathname !== null) result.add(pathname);
    }
    return result;
  }

  /** @param {HTMLLinkElement} oldLink */
  function refreshStylesheet(oldLink) {
    const replacement = /** @type {HTMLLinkElement} */ (oldLink.cloneNode(true));
    const url = new URL(oldLink.href, document.baseURI);
    url.searchParams.set('__hot_reload', Date.now().toString());
    replacement.href = url.href;
    replacement.addEventListener('load', () => oldLink.remove(), { once: true });
    replacement.addEventListener('error', () => {
      replacement.remove();
      location.reload();
    }, { once: true });
    oldLink.after(replacement);
  }

  const events = new EventSource('/__hot_reload/events');
  let wasConnected = false;
  events.addEventListener('open', () => {
    // Recover edits missed while the server was restarting/disconnected.
    if (wasConnected) location.reload();
    wasConnected = true;
  });
  events.addEventListener('change', (event) => {
    if (!(event instanceof MessageEvent)) return;
    /** @type {unknown} */
    let data;
    try {
      data = JSON.parse(String(event.data));
    } catch {
      return;
    }
    if (typeof data !== 'object' || data === null || !('path' in data) ||
        typeof data.path !== 'string') return;
    const changedPath = data.path;
    if (changedPath !== '*' && !dependencies().has(changedPath)) return;

    if (changedPath !== '*') {
      const stylesheets = [.../** @type {NodeListOf<HTMLLinkElement>} */ (document.querySelectorAll('link[rel~="stylesheet"][href]'))]
        .filter(link => localPath(link.href) === changedPath);
      if (stylesheets.length) {
        for (const stylesheet of stylesheets) refreshStylesheet(stylesheet);
        return;
      }
    }
    location.reload();
  });
}

/** @param {string} root @param {string} candidate */
function insideRoot(root, candidate) {
  const rel = path.relative(root, candidate);
  return rel === '' || (rel !== '..' && !rel.startsWith(`..${path.sep}`) && !path.isAbsolute(rel));
}

/** @param {string} relativeFile */
function publicPath(relativeFile) {
  return '/' + relativeFile.split(path.sep).map(encodeURIComponent).join('/');
}

/**
 * @param {string} root
 * @param {string} pathname Decoded URL path, without query/fragment.
 * @param {string} search Original query string, including the leading '?'.
 * @returns {Promise<Route>}
 */
async function resolveRoute(root, pathname, search) {
  /** @type {{name: string, directoryIndex: boolean}[]} */
  const candidates = [];
  if (pathname.endsWith('/')) {
    candidates.push({ name: `${pathname}index.html`, directoryIndex: false });
  } else {
    candidates.push({ name: pathname, directoryIndex: false });
    if (!path.posix.extname(pathname)) {
      candidates.push({ name: `${pathname}.html`, directoryIndex: false });
      candidates.push({ name: `${pathname}/index.html`, directoryIndex: true });
    }
  }

  for (const candidate of candidates) {
    const absolute = path.resolve(root, '.' + candidate.name);
    if (!insideRoot(root, absolute)) continue;
    try {
      const [real, stats] = await Promise.all([fsp.realpath(absolute), fsp.stat(absolute)]);
      if (!insideRoot(root, real) || !stats.isFile()) continue;
      const redirect = candidate.directoryIndex ? `${pathname}/${search}` : null;
      return { file: real, redirect };
    } catch (error) {
      if (/** @type {NodeJS.ErrnoException} */ (error).code === 'ENOENT' ||
          /** @type {NodeJS.ErrnoException} */ (error).code === 'ENOTDIR') continue;
      throw error;
    }
  }
  return null;
}

/** @param {http.ServerResponse} res @param {number} status @param {string} message */
function sendError(res, status, message) {
  if (res.headersSent) {
    res.destroy();
    return;
  }
  res.writeHead(status, {
    'Content-Type': 'text/plain; charset=utf-8',
    'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff',
  });
  res.end(`${message}\n`);
}

/** @param {string} html @param {string} servedFile */
function inject(html, servedFile) {
  // Escape '<' to prevent crafted filenames from terminating the script tag.
  const arg = JSON.stringify(servedFile).replace(/</g, '\\u003c');
  const script = `<script>(${hotReloadClient.toString()})(${arg});</script>`;
  const head = /<\/head\s*>/i;
  const body = /<body\b/i;
  if (head.test(html)) return html.replace(head, match => script + '\n' + match);
  if (body.test(html)) return html.replace(body, match => script + '\n' + match);
  return html + '\n' + script;
}

/**
 * @param {http.IncomingMessage} req
 * @param {http.ServerResponse} res
 * @param {string} root
 * @param {Set<http.ServerResponse>} clients
 */
async function handleRequest(req, res, root, clients) {
  const method = req.method ?? 'GET';
  if (method !== 'GET' && method !== 'HEAD') {
    res.setHeader('Allow', 'GET, HEAD');
    sendError(res, 405, 'Method Not Allowed');
    return;
  }

  const raw = req.url ?? '/';
  const queryAt = raw.indexOf('?');
  const rawPath = queryAt < 0 ? raw : raw.slice(0, queryAt);
  const search = queryAt < 0 ? '' : raw.slice(queryAt);
  if (!rawPath.startsWith('/') || rawPath.startsWith('//')) {
    sendError(res, 400, 'Invalid request target');
    return;
  }
  /** @type {string} */
  let pathname;
  try {
    pathname = decodeURIComponent(rawPath);
  } catch {
    sendError(res, 400, 'Invalid URL encoding');
    return;
  }
  if (pathname.includes('\0') || pathname.split('/').some(part => part.startsWith('.'))) {
    sendError(res, 403, 'Forbidden path');
    return;
  }

  if (pathname === ENDPOINT) {
    if (method === 'HEAD') {
      sendError(res, 405, 'SSE requires GET');
      return;
    }
    res.writeHead(200, {
      'Content-Type': 'text/event-stream; charset=utf-8',
      'Cache-Control': 'no-cache, no-transform',
      'Connection': 'keep-alive',
      'X-Accel-Buffering': 'no',
    });
    res.write(': connected\n\n');
    clients.add(res);
    res.once('close', () => clients.delete(res));
    return;
  }

  const route = await resolveRoute(root, pathname, search);
  if (!route) {
    sendError(res, 404, 'Not Found');
    return;
  }
  if (route.redirect !== null) {
    res.writeHead(302, { Location: route.redirect, 'Cache-Control': 'no-store' });
    res.end();
    return;
  }

  const extension = path.extname(route.file).toLowerCase();
  const contentType = MIME[extension] ?? 'application/octet-stream';
  /** @type {Record<string, string | number>} */
  const headers = {
    'Content-Type': contentType,
    'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff',
  };

  if (extension === '.html' || extension === '.htm') {
    const html = await fsp.readFile(route.file, 'utf8');
    const servedFile = publicPath(path.relative(root, route.file));
    const data = Buffer.from(inject(html, servedFile));
    headers['Content-Length'] = data.byteLength;
    res.writeHead(200, headers);
    res.end(method === 'HEAD' ? undefined : data);
    return;
  }

  const stats = await fsp.stat(route.file);
  headers['Content-Length'] = stats.size;
  res.writeHead(200, headers);
  if (method === 'HEAD') {
    res.end();
  } else {
    await pipeline(fs.createReadStream(route.file), res);
  }
}

/** @param {Options} options */
async function main(options) {
  const root = await fsp.realpath(options.directory);
  if (!(await fsp.stat(root)).isDirectory()) throw new Error(`Not a directory: ${root}`);

  /** @type {Set<http.ServerResponse>} */
  const clients = new Set();
  const server = http.createServer((req, res) => {
    void handleRequest(req, res, root, clients).catch(error => {
      const code = /** @type {NodeJS.ErrnoException} */ (error).code;
      // A browser closing a connection mid-stream is not a server failure.
      if (code === 'ERR_STREAM_PREMATURE_CLOSE' || code === 'ECONNRESET') return;
      console.error('Request error:', error);
      sendError(res, 500, 'Internal Server Error');
    });
  });

  /** @type {Set<string>} */
  const pending = new Set();
  /** @type {NodeJS.Timeout | null} */
  let flushTimer = null;
  function flush() {
    flushTimer = null;
    for (const changedPath of pending) {
      /** @type {ChangeMessage} */
      const message = { path: changedPath };
      const frame = `event: change\ndata: ${JSON.stringify(message)}\n\n`;
      for (const client of clients) {
        if (client.destroyed || client.writableLength > 1024 * 1024) {
          client.destroy();
          clients.delete(client);
        } else {
          client.write(frame);
        }
      }
    }
    pending.clear();
  }

  // On Linux, Node's recursive fs.watch uses inotify (Node >= 19.1).
  const watcher = fs.watch(root, { recursive: true }, (_event, filename) => {
    let changedPath = '*';
    if (filename != null) {
      const name = filename.toString();
      if (name.split(path.sep).some(part => part.startsWith('.'))) return;
      const absolute = path.resolve(root, name);
      if (!insideRoot(root, absolute)) return;
      changedPath = publicPath(path.relative(root, absolute));
    }
    pending.add(changedPath);
    if (flushTimer === null) flushTimer = setTimeout(flush, DEBOUNCE_MS);
  });
  watcher.on('error', error => {
    console.error('Filesystem watch error:', error);
    shutdown();
    process.exitCode = 1;
  });

  // SSE keepalive comments, not filesystem polling.
  const heartbeat = setInterval(() => {
    for (const client of clients) {
      if (!client.destroyed) client.write(': keepalive\n\n');
    }
  }, 25000);
  heartbeat.unref();

  function shutdown() {
    watcher.close();
    if (flushTimer !== null) clearTimeout(flushTimer);
    clearInterval(heartbeat);
    for (const client of clients) client.end();
    server.close();
  }
  process.once('SIGINT', shutdown);
  process.once('SIGTERM', shutdown);

  try {
    await new Promise((resolve, reject) => {
      server.once('error', reject);
      server.listen(options.port, options.ip, () => {
        server.off('error', reject);
        resolve(undefined);
      });
    });
  } catch (error) {
    shutdown();
    throw error;
  }

  const address = server.address();
  const port = address && typeof address !== 'string' ? address.port : options.port;
  const host = options.ip.includes(':') ? `[${options.ip}]` : options.ip;
  console.log(`Serving ${root} at http://${host}:${port}/`);
}

if (require.main === module) {
  try {
    const args = parseArgs(process.argv.slice(2));
    if (args === null) {
      console.log('Usage: hot-reloading-server.js [--ip ADDRESS] [--port PORT] [DIRECTORY]');
    } else {
      void main(args).catch(error => {
        console.error(error);
        process.exitCode = 1;
      });
    }
  } catch (error) {
    console.error(error);
    process.exitCode = 1;
  }
}
