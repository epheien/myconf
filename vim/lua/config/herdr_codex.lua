-- 旧版 Herdr 通过 CLI 把内嵌 Codex 注册为自定义 agent，Pi 由 nvim-herdr.ts 单独上报。
local bin = vim.env.HERDR_BIN_PATH
local pane = vim.env.HERDR_PANE_ID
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

local function report(state)
  if state == 'done' or state == 'error' then
    state = 'idle'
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

local function flush()
  if #queue > 0 then
    vim.wait(500, function() return #queue == 0 end, 10)
  end
end

return { report = report, flush = flush }
