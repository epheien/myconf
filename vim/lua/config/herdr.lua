-- Herdr App 的 herdr-core 从外层终端读取 OSC 7501。内嵌终端的输出先被
-- Neovim 消费，需要通过 nvim_ui_send 再发给宿主 TTY。
local core = (vim.env.HC_TERMINAL_ID or '') ~= '' and vim.api.nvim_ui_send ~= nil
local legacy
if core then
  -- Pi 的能力探测在内嵌终端收不到回应。尊重用户显式关闭上报的设置。
  if vim.env.PI_PROGRAM_STATUS == nil then
    vim.env.PI_PROGRAM_STATUS = '1'
  end
elseif
  vim.env.HERDR_ENV == '1'
  and (vim.env.HERDR_BIN_PATH or '') ~= ''
  and (vim.env.HERDR_PANE_ID or '') ~= ''
  and (vim.env.HERDR_SOCKET_PATH or '') ~= ''
then
  legacy = require('config.herdr_codex')
else
  return
end

local group = vim.api.nvim_create_augroup('HerdrAgent', { clear = true })
local prefix = '\027]7501;'
local clear = 'state=clear'
local last = clear
local terminals = {}
local revision = 0

-- 从固定列表生成可转发的内容，不透传终端输出、会话名、提问或错误消息。
local reports = {}
local priorities = { blocked = 3, working = 2, idle = 1, done = 1, error = 1 }
for _, app in ipairs(core and { 'codex', 'pi' } or { 'codex' }) do
  for state, priority in pairs(priorities) do
    local body = 'state=' .. state .. ':app=' .. app
    local function register(payload)
      reports[payload] = { payload = payload, state = state, priority = priority }
    end
    if state == 'blocked' then
      for _, kind in ipairs({ 'permission', 'question', 'auth' }) do
        register(body .. ':kind=' .. kind)
      end
    end
    register(body)
  end
end

-- 每个外层终端只有一个根状态。等待输入优先，其次是工作中，同级选最近变化的。
local function update()
  local best
  for _, term in pairs(terminals) do
    local priority = term.report.priority
    if
      not best
      or priority > best.report.priority
      or (priority == best.report.priority and term.order > best.order)
    then
      best = term
    end
  end
  if legacy then
    legacy.report(best and best.report.state or false)
    return
  end
  local payload = best and best.report.payload or clear
  if payload ~= last then
    last = payload
    vim.api.nvim_ui_send(prefix .. payload .. '\027\\')
  end
end

local function set_report(term, report)
  term.pending = nil
  if term.report ~= report then
    revision = revision + 1
    term.order = revision
    term.report = report
  end
  update()
end

local function remove(buf)
  if terminals[buf] then
    terminals[buf] = nil
    update()
  end
end

-- 插件在非嵌套回调中创建或删除终端时，TermOpen、TermClose 和 BufWipeout
-- 都可能被跳过。收到首条状态时确认 PTY 仍在运行，并监听缓冲区卸载。
local attached = {}
local function track(buf)
  local job = vim.b[buf].terminal_job_id
  local info = job and vim.api.nvim_get_chan_info(job)
  if not info or (info.buf or info.buffer) ~= buf or info.pty == '' then
    return
  end
  -- 同一个 shell 中的 agent 可多次启动和清除，只需监听一次。
  if not attached[buf] then
    attached[buf] = vim.api.nvim_buf_attach(buf, false, {
      on_detach = function(_, detached)
        attached[detached] = nil
        remove(detached)
      end,
    })
    if not attached[buf] then
      return
    end
  end
  local term = {}
  terminals[buf] = term
  return term
end

-- Codex 开始一轮请求时偶尔会短暂回到 idle。确认前保留 working，
-- 让其他终端触发的汇总也看到正确状态。done、error 和 clear 立即处理。
local function defer_idle(buf, term, report)
  if term.pending then
    return
  end
  local token = {}
  term.pending = token
  vim.defer_fn(function()
    if terminals[buf] == term and term.pending == token then
      set_report(term, report)
    end
  end, 150)
end

vim.api.nvim_create_autocmd('TermRequest', {
  group = group,
  callback = function(ev)
    local sequence = ev.data and ev.data.sequence or vim.v.termrequest
    if not vim.startswith(sequence, prefix) then
      return
    end
    local payload = sequence:sub(#prefix + 1)
    if payload == clear then
      remove(ev.buf)
      return
    end
    if core then
      payload = payload:gsub(':msg=[%w+/=]+$', '')
    end
    local report = reports[payload]
    if not report then
      return
    end
    local term = terminals[ev.buf] or track(ev.buf)
    if not term then
      return
    end
    if payload == 'state=idle:app=codex' and term.report == reports['state=working:app=codex'] then
      defer_idle(ev.buf, term, report)
      return
    end
    set_report(term, report)
  end,
})

vim.api.nvim_create_autocmd('TermClose', {
  group = group,
  callback = function(ev) remove(ev.buf) end,
})

vim.api.nvim_create_autocmd('VimLeavePre', {
  group = group,
  callback = function()
    vim.api.nvim_clear_autocmds({ group = group, event = 'TermRequest' })
    terminals = {}
    update()
    if legacy then
      legacy.flush()
    end
  end,
})
