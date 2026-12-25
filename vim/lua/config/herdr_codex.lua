-- Codex TUI 用 OSC 7501 主动报告状态，普通 :terminal 和 Sidekick 都能收到。
local bin = vim.env.HERDR_BIN_PATH or ''
local pane = vim.env.HERDR_PANE_ID or ''
local socket = vim.env.HERDR_SOCKET_PATH or ''
if vim.env.HERDR_ENV ~= '1' or bin == '' or pane == '' or socket == '' then
  return
end

local group = vim.api.nvim_create_augroup('HerdrCodex', { clear = true })
local source = 'custom:nvim-codex:' .. vim.fn.getpid()
local seq = os.time() * 1000
local queue = {}
local last = false

-- 串行发送，避免快速退出时 release 比首次 report 更早到达。
local function send_next(retry)
  local state = queue[1]
  if state == nil then
    return
  end
  if not retry then
    seq = seq + 1
  end
  local cmd = {
    bin,
    'pane',
    state and 'report-agent' or 'release-agent',
    pane,
    '--source',
    source,
    '--agent',
    'nvim-codex',
    '--seq',
    tostring(seq),
  }
  if state then
    vim.list_extend(cmd, { '--state', state })
  end

  local function finish(result)
    if result.code ~= 0 and not retry and #queue == 1 then
      return send_next(true)
    end
    table.remove(queue, 1)
    if result.code ~= 0 and #queue == 0 then
      last = nil
    end
    send_next()
  end
  local ok = pcall(vim.system, cmd, { timeout = 400 }, vim.schedule_wrap(finish))
  if not ok then
    queue = {}
    last = nil
  end
end

-- Herdr 每个 pane 只有一个 agent。多个内嵌 Codex 优先显示等待输入的那个。
-- false 表示终端已打开、没有运行 Codex，nil 表示终端已关闭。
local terminals = {}
local pending_idle = {}
local function update()
  local state = false
  for _, value in pairs(terminals) do
    if value == 'blocked' then
      state = value
      break
    elseif value == 'working' or not state then
      state = value
    end
  end
  if state == last then
    return
  end
  last = state
  if #queue == 0 then
    queue[1] = state
    send_next()
  elseif queue[2] == 'working' and state == 'idle' then
    -- 短任务可能在上一次上报返回前就结束，保留 working → idle。
    queue[3] = state
  elseif state == queue[1] then
    queue[2], queue[3] = nil, nil
  else
    -- 其余情况只保留正在发送的请求和最新状态，包括退出时的 release。
    queue[2], queue[3] = state, nil
  end
end

-- Codex 开始一轮请求时偶尔会短暂回到 idle。确认前保留 working，
-- 让其他终端触发的汇总也看到正确状态。新事件和终端退出会使旧回调失效。
local function defer_idle(buf)
  if pending_idle[buf] then
    return
  end
  local token = {}
  pending_idle[buf] = token
  vim.defer_fn(function()
    if pending_idle[buf] == token then
      pending_idle[buf] = nil
      terminals[buf] = 'idle'
      update()
    end
  end, 150)
end

-- 只接受固定状态，不把终端输出、问题内容或命令传给 Herdr。
local prefix = '\027]7501;'
local states = {
  ['state=idle:app=codex'] = 'idle',
  ['state=working:app=codex'] = 'working',
  ['state=blocked:app=codex:kind=permission'] = 'blocked',
  ['state=blocked:app=codex:kind=question'] = 'blocked',
  ['state=blocked:app=codex:kind=auth'] = 'blocked',
  ['state=done:app=codex'] = 'idle',
  ['state=error:app=codex'] = 'idle',
  ['state=clear'] = false,
}

vim.api.nvim_create_autocmd('TermOpen', {
  group = group,
  callback = function(ev)
    if vim.b[ev.buf].terminal_job_id then
      terminals[ev.buf] = false
    end
  end,
})

vim.api.nvim_create_autocmd('TermRequest', {
  group = group,
  callback = function(ev)
    -- TermRequest 可能晚于 TermClose 到达。
    if terminals[ev.buf] == nil then
      return
    end
    local sequence = ev.data and ev.data.sequence or vim.v.termrequest
    if not vim.startswith(sequence, prefix) then
      return
    end
    local payload = sequence:sub(#prefix + 1)
    local state = states[payload]
    if state == nil or (not state and not terminals[ev.buf]) then
      return
    end
    if terminals[ev.buf] == 'working' and payload == 'state=idle:app=codex' then
      defer_idle(ev.buf)
      return
    end
    pending_idle[ev.buf] = nil
    terminals[ev.buf] = state
    update()
  end,
})

vim.api.nvim_create_autocmd({ 'TermClose', 'BufWipeout' }, {
  group = group,
  callback = function(ev)
    local state = terminals[ev.buf]
    pending_idle[ev.buf] = nil
    terminals[ev.buf] = nil
    if state then
      update()
    end
  end,
})

vim.api.nvim_create_autocmd('VimLeavePre', {
  group = group,
  callback = function()
    pending_idle = {}
    terminals = {}
    update()
    if #queue > 0 then
      vim.wait(500, function() return #queue == 0 end, 10)
    end
  end,
})
