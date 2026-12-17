// node --test pi/tests/nvim-herdr.test.mjs (Node >= 22.18)
import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import nvimHerdr from "../agent/extensions/nvim-herdr.ts";

function session(socket, env = {}) {
  const handlers = new Map();
  const on = (key, fn) => {
    handlers.set(key, fn);
    return () => handlers.delete(key);
  };
  const original = process.env;
  try {
    process.env = {
      NVIM: "test-nvim",
      HERDR_ENV: "1",
      HERDR_PANE_ID: "w2:p3",
      HERDR_SOCKET_PATH: socket,
      ...env,
    };
    nvimHerdr({ on, events: { on } });
  } finally {
    process.env = original;
  }
  return (key, data = {}, ctx = {}) => handlers.get(key)?.(data, ctx);
}

async function receiver(t, respond) {
  const dir = await mkdtemp(join(tmpdir(), "nvim-pi-"));
  const socket = join(dir, "mock.sock");
  const requests = [];
  const server = createServer((conn) => {
    let line = "";
    conn.on("data", (data) => {
      line += data;
      if (!line.endsWith("\n")) return;
      const request = JSON.parse(line);
      requests.push(request);
      if (respond) return respond(conn, request, requests.length);
      conn.end(JSON.stringify({ id: request.id, result: { type: "ok" } }) + "\n");
    });
  });
  t.after(async () => {
    server.close();
    await rm(dir, { recursive: true, force: true });
  });
  await new Promise((resolve, reject) => server.once("error", reject).listen(socket, resolve));
  return { socket, requests };
}

const tui = { mode: "tui", isIdle: () => true };

test("only reports for interactive Pi inside Neovim inside Herdr", async (t) => {
  const { socket, requests } = await receiver(t);
  for (const env of [{ NVIM: "" }, { HERDR_ENV: "0" }, { HERDR_PANE_ID: "" }, { HERDR_SOCKET_PATH: "" }]) {
    const emit = session(socket, env);
    emit("session_start", {}, tui);
    await emit("session_shutdown");
  }
  for (const mode of ["print", "json", "rpc"]) {
    const emit = session(socket);
    emit("session_start", {}, { ...tui, mode });
    emit("agent_start");
    emit("ui_prompt_start");
    await emit("session_shutdown");
  }
  assert.deepEqual(requests, []);
});

test("serializes transitions, preserves overlapping prompts and releases just this source", async (t) => {
  const { socket, requests } = await receiver(t);
  const emit = session(socket);
  emit("session_start", {}, tui);
  emit("agent_start");
  emit("agent_start");
  emit("ui_prompt_start", { title: "private prompt" });
  emit("herdr:blocked", { active: true });
  emit("ui_prompt_end");
  emit("herdr:blocked", { active: false });
  emit("agent_settled", {}, { isIdle: () => false });
  emit("agent_settled", {}, tui);
  emit("ui_prompt_start");
  emit("ui_prompt_end");
  await emit("session_shutdown");
  await emit("session_shutdown");

  const states = ["idle", "working", "blocked", "working", "idle", "blocked", "idle", undefined];
  assert.equal(requests.length, states.length);
  for (const [index, { method, params }] of requests.entries()) {
    const state = states[index];
    assert.equal(method, state ? "pane.report_agent" : "pane.release_agent");
    assert.deepEqual(params, {
      pane_id: "w2:p3", source: `custom:nvim-pi:${process.pid}`, agent: "nvim-pi",
      ...(state && { state }), seq: params.seq,
    });
    assert.ok(Number.isSafeInteger(params.seq));
    if (index) assert.ok(params.seq > requests[index - 1].params.seq);
  }
});

test("recovers busy state after reload and tolerates a missing socket", async (t) => {
  const { socket, requests } = await receiver(t);
  for (const path of [socket, socket + ".missing"]) {
    const emit = session(path);
    emit("session_start", { reason: "reload" }, { mode: "tui", isIdle: () => false });
    await emit("session_shutdown");
  }
  assert.deepEqual(requests.map(({ params }) => params.state), ["working", undefined]);
});

test("retries rejected reports and does not deduplicate a failed state", { timeout: 3000 }, async (t) => {
  const failed = Promise.withResolvers();
  const recovered = Promise.withResolvers();
  const { socket, requests } = await receiver(t, (conn, { id }, attempt) => {
    if (attempt === 2) conn.once("end", failed.resolve);
    if (attempt === 3) conn.once("end", recovered.resolve);
    if (attempt === 1) return conn.write(JSON.stringify({ id, error: { code: "busy" } }) + "\n");
    if (attempt === 2) return conn.write('{"id":"other","result":{"type":"ok"}}\n');
    const line = JSON.stringify({ id, result: { type: "ok" } }) + "\n";
    conn.write(line.slice(0, 6));
    setImmediate(() => conn.end(line.slice(6)));
  });
  const emit = session(socket);
  emit("session_start", {}, { ...tui, isIdle: () => false });
  await failed.promise;
  emit("agent_start");
  await recovered.promise;
  await emit("session_shutdown");

  assert.deepEqual(requests.map(({ params }) => params.state), ["working", "working", "working", undefined]);
  assert.deepEqual(requests[0], requests[1]);
  assert.ok(requests[2].params.seq > requests[1].params.seq);
});

test("skips stale reports after a timeout but still releases the pane", { timeout: 3000 }, async (t) => {
  const { socket, requests } = await receiver(t, (conn, { id }, attempt) => {
    if (attempt === 1) return; // 模拟服务端收到了请求，但迟迟没有回复
    conn.end(JSON.stringify({ id, result: { type: "ok" } }) + "\n");
  });
  const emit = session(socket);
  emit("session_start", {}, tui);
  emit("agent_start");
  emit("ui_prompt_start");
  await emit("session_shutdown");
  assert.deepEqual(requests.map(({ method }) => method), ["pane.report_agent", "pane.release_agent"]);
});
