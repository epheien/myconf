// Herdr 看到的前台进程是 nvim。用独立的自定义 agent 上报状态，保留官方
// herdr:pi 集成给直接运行在 Herdr pane 里的 Pi，不把 nvim 注册成可恢复的 Pi 会话。
import { Socket } from "node:net";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

type State = "idle" | "working" | "blocked";

async function send(path: string, id: string, line: string): Promise<boolean> {
  const socket = new Socket();
  const timer = setTimeout(() => socket.destroy(), 400);
  try {
    socket.connect(path);
    socket.write(line);
    let response = "";
    for await (const chunk of socket.setEncoding("utf8")) {
      response += chunk;
      const end = response.indexOf("\n");
      if (end < 0) continue;
      const reply = JSON.parse(response.slice(0, end));
      return reply?.id === id && reply.result?.type === "ok";
    }
  } catch {
    // 连接失败或回复损坏时，不打断 Pi。
  } finally {
    clearTimeout(timer);
    socket.destroy();
  }
  return false;
}

export default function nvimHerdr(pi: ExtensionAPI) {
  const { NVIM, HERDR_ENV, HERDR_PANE_ID, HERDR_SOCKET_PATH } = process.env;
  if (!NVIM || HERDR_ENV !== "1" || !HERDR_PANE_ID || !HERDR_SOCKET_PATH) return;

  // 一个 pane 只有一个状态。按进程区分来源，避免旧进程退出时清掉新进程的状态。
  const source = `custom:nvim-pi:${process.pid}`;
  const path = process.platform === "win32" ? `\\\\.\\pipe\\${HERDR_SOCKET_PATH}` : HERDR_SOCKET_PATH;
  let seq = Date.now() * 1000;
  let pending = Promise.resolve(true);
  let last: State | undefined;
  let active = false;
  let working = false;
  let prompting = false;
  let blockers = 0;
  let unsubscribe: (() => void) | undefined;

  function report(state?: State) {
    if (state && state === last) return;
    last = state;
    const current = ++seq;
    const id = `${source}:${current}`;
    const line = JSON.stringify({
      id,
      method: state ? "pane.report_agent" : "pane.release_agent",
      params: { pane_id: HERDR_PANE_ID, source, agent: "nvim-pi", state, seq: current },
    }) + "\n";

    // 正常时按顺序发送。失败后跳过已过时的状态，只重试最新请求一次。
    pending = pending.then(async (previousOk) => {
      if (!previousOk && current !== seq) return false;
      if (await send(path, id, line)) return true;
      if (current !== seq) return false;
      if (await send(path, id, line)) return true;
      if (current === seq) last = undefined;
      return false;
    });
  }

  function update() {
    if (active) report(prompting || blockers > 0 ? "blocked" : working ? "working" : "idle");
  }

  pi.on("session_start", (_event, ctx) => {
    if (ctx.mode !== "tui") return;
    active = true;
    working = !ctx.isIdle();
    prompting = false;
    blockers = 0;
    // 兼容主动发出 herdr:blocked 的扩展，和 Pi 自己的弹窗分别计数。
    unsubscribe = pi.events.on("herdr:blocked", (data) => {
      const blocked = (data as { active?: boolean } | null)?.active;
      if (typeof blocked !== "boolean") return;
      blockers = Math.max(0, blockers + (blocked ? 1 : -1));
      update();
    });
    update();
  });
  pi.on("agent_start", () => {
    working = true;
    update();
  });
  pi.on("agent_settled", (_event, ctx) => {
    if (!ctx.isIdle()) return;
    working = false;
    update();
  });
  pi.on("ui_prompt_start", () => {
    prompting = true;
    update();
  });
  pi.on("ui_prompt_end", () => {
    prompting = false;
    update();
  });
  pi.on("session_shutdown", async () => {
    if (!active) return;
    active = false;
    unsubscribe?.();
    report();
    await pending;
  });
}
