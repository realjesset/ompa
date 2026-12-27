#!/usr/bin/env bun
// Runs commands in the bots' containers by talking to the engine's socket itself: place.sh starts the engine's
// command line program for each step, which is most of the time a short command takes.
// One JSON object a line each way (place.luau). Ends by itself after IDLE_MS without work.

const IDLE_MS = 120_000;
const active = new Map(); // id -> { cancel: () => void }
let idleTimer = null;
let left = false; // ompa has stopped or reloaded

function send(obj) {
  process.stdout.write(JSON.stringify(obj) + "\n");
}

function resetIdle() {
  clearTimeout(idleTimer);
  if (left && active.size === 0) process.exit(0);
  if (active.size === 0) {
    idleTimer = setTimeout(() => {
      if (active.size === 0) process.exit(0);
    }, IDLE_MS);
  }
}

function resolveCwd(cwd) {
  if (!cwd || cwd === "~") return "/home/bot";
  if (cwd.startsWith("~/")) return "/home/bot/" + cwd.slice(2);
  return cwd;
}

async function httpJson(sock, path, method = "GET", bodyObj = undefined) {
  const opts = { unix: sock, method };
  if (bodyObj !== undefined) {
    opts.headers = { "Content-Type": "application/json" };
    opts.body = JSON.stringify(bodyObj);
  }
  const res = await fetch(`http://localhost${path}`, opts);
  const text = await res.text();
  let json = null;
  try {
    json = text ? JSON.parse(text) : null;
  } catch {}
  return { status: res.status, text, json };
}

function startExecStream(sock, execId, stdinStr, onSocket) {
  const body = JSON.stringify({ Detach: false, Tty: false });
  const req =
    `POST /exec/${execId}/start HTTP/1.1\r\n` +
    `Host: localhost\r\n` +
    `Content-Type: application/json\r\n` +
    `Connection: Upgrade\r\n` +
    `Upgrade: tcp\r\n` +
    `Content-Length: ${Buffer.byteLength(body)}\r\n\r\n` +
    body;

  return new Promise((resolve, reject) => {
    let headerDone = false;
    let settled = false;
    let buf = Buffer.alloc(0);
    const outChunks = [];
    const errChunks = [];
    let pending = Buffer.from(req);
    let closing = false;

    // A socket takes only what fits its buffer; the rest goes when it drains.
    function flush(socket) {
      while (pending.length > 0) {
        const n = socket.write(pending);
        if (n <= 0) return;
        pending = pending.subarray(n);
      }
      if (closing) {
        closing = false;
        socket.shutdown();
      }
    }

    function finish(err) {
      if (settled) return;
      settled = true;
      parseFrames();
      if (err) reject(err);
      else {
        resolve({
          out: Buffer.concat(outChunks).toString("utf8"),
          err: Buffer.concat(errChunks).toString("utf8"),
        });
      }
    }

    function parseFrames() {
      while (buf.length >= 8) {
        const stream = buf[0];
        const len = buf.readUInt32BE(4);
        if (buf.length < 8 + len) break;
        const payload = buf.subarray(8, 8 + len);
        if (stream === 1) outChunks.push(Buffer.from(payload));
        else if (stream === 2) errChunks.push(Buffer.from(payload));
        buf = buf.subarray(8 + len);
      }
    }

    Bun.connect({
      unix: sock,
      socket: {
        open(socket) {
          if (onSocket) onSocket(socket);
          flush(socket);
        },
        drain(socket) {
          flush(socket);
        },
        data(socket, chunk) {
          buf = Buffer.concat([buf, Buffer.from(chunk)]);
          if (!headerDone) {
            const idx = buf.indexOf("\r\n\r\n");
            if (idx === -1) return;
            const head = buf.subarray(0, idx).toString("utf8");
            const firstLine = head.split("\r\n")[0] || "";
            if (!firstLine.startsWith("HTTP/1.1 101") && !firstLine.startsWith("HTTP/1.1 200")) {
              socket.end();
              return finish(Object.assign(new Error(firstLine), { refused: true }));
            }
            headerDone = true;
            buf = buf.subarray(idx + 4);
            if (stdinStr !== undefined) {
              pending = Buffer.concat([pending, Buffer.from(stdinStr)]);
              closing = true;
              flush(socket);
            }
          }
          parseFrames();
        },
        end() {
          finish(null);
        },
        close() {
          finish(null);
        },
        error(_, err) {
          finish(err);
        },
      },
    }).catch((err) => finish(err));
  });
}

async function killGroup(sock, box, tag) {
  try {
    const c = await httpJson(sock, `/containers/${encodeURIComponent(box)}/exec`, "POST", {
      AttachStdout: false,
      AttachStderr: false,
      Cmd: [
        "sh",
        "-c",
        `p=$(cat /tmp/.ompa.${tag} 2>/dev/null); [ -n "$p" ] && { kill -TERM -"$p" 2>/dev/null; sleep 0.25; kill -KILL -"$p" 2>/dev/null; }; rm -f /tmp/.ompa.${tag}`,
      ],
    });
    if (c.status === 201 && c.json?.Id) {
      await httpJson(sock, `/exec/${c.json.Id}/start`, "POST", { Detach: true, Tty: false });
    }
  } catch {}
}

async function handleExec(msg) {
  const { id, sock, box, cwd, seconds, argv, stdin } = msg;
  const tag = `${process.pid}.${id}`;
  const wrapped = [
    "sh",
    "-c",
    `exec 9>&2; setsid -w sh -c 'echo $$ > /tmp/.ompa.${tag}; exec "$@" 2>&9 9>&-' sh "$@" 2>/dev/null; s=$?; rm -f /tmp/.ompa.${tag}; exit $s`,
    "sh",
    ...argv,
  ];

  let sockHandle = null;
  let cancelled = false;
  let timedOut = false;
  let timer = null;
  let began = false; // the engine was told to run it, so it must not be run again elsewhere
  let killing = null;

  const stop = (isTimeout) => {
    if (cancelled) return;
    cancelled = true;
    timedOut = isTimeout;
    clearTimeout(timer);
    killing = killGroup(sock, box, tag);
    try {
      if (sockHandle) sockHandle.end();
    } catch {}
  };

  active.set(id, { cancel: () => stop(false) });
  clearTimeout(idleTimer);

  try {
    const create = await httpJson(sock, `/containers/${encodeURIComponent(box)}/exec`, "POST", {
      AttachStdin: stdin !== undefined && stdin !== null,
      AttachStdout: true,
      AttachStderr: true,
      WorkingDir: resolveCwd(cwd),
      Cmd: wrapped,
    });
    if (create.status === 404 || create.status === 409) {
      return send({ id, fallback: true });
    }
    if (create.status !== 201 || !create.json?.Id) {
      const detail = create.json?.message || create.text || `HTTP ${create.status}`;
      return send({ id, status: 1, out: "", err: detail });
    }
    const execId = create.json.Id;
    const ms = Math.max(1000, Math.min(1800_000, (Number(seconds) || 120) * 1000));
    timer = setTimeout(() => stop(true), ms);

    began = true;
    send({ id, began });
    const stream = await startExecStream(
      sock,
      execId,
      stdin !== undefined && stdin !== null ? String(stdin) : undefined,
      (s) => {
        sockHandle = s;
        if (cancelled) {
          try {
            s.end();
          } catch {}
        }
      }
    );
    clearTimeout(timer);

    if (timedOut) {
      return send({ id, status: 124, out: stream.out, err: stream.err });
    }
    if (cancelled) {
      return send({ id, status: 143, out: stream.out, err: stream.err });
    }

    const insp = await httpJson(sock, `/exec/${execId}/json`, "GET");
    const status = typeof insp.json?.ExitCode === "number" ? insp.json.ExitCode : 1;
    send({ id, status, out: stream.out, err: stream.err });
  } catch (err) {
    if (timedOut) {
      send({ id, status: 124, out: "", err: "" });
    } else if (cancelled) {
      send({ id, status: 143, out: "", err: "" });
    } else {
      const why = String(err?.message || err);
      if (began && !err?.refused) send({ id, status: 1, out: "", err: `The connection to the container broke: ${why}. The command may have run in part.` });
      else send({ id, fallback: true, err: why });
    }
  } finally {
    clearTimeout(timer);
    await killing; // before this process may end
    active.delete(id);
    resetIdle();
  }
}

let lineBuf = "";
process.stdin.setEncoding("utf8");
process.stdin.on("data", (chunk) => {
  lineBuf += chunk;
  while (true) {
    const nl = lineBuf.indexOf("\n");
    if (nl === -1) break;
    const raw = lineBuf.slice(0, nl).trim();
    lineBuf = lineBuf.slice(nl + 1);
    if (!raw) continue;
    let msg;
    try {
      msg = JSON.parse(raw);
    } catch {
      continue;
    }
    if (msg.op === "exec") {
      handleExec(msg);
    } else if (msg.op === "cancel") {
      const job = active.get(msg.id);
      if (job) job.cancel();
    }
  }
});
// Commands under way go on without anyone to tell, and still end when their time is up.
process.stdout.on("error", () => {});
process.stdin.on("end", () => {
  left = true;
  resetIdle();
});
resetIdle();
