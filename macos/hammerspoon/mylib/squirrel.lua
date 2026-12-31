local bridge = require('mylib/squirrel-bridge')
local M = {}
local source = 'im.rime.inputmethod.Squirrel.Hans'
local pending
local keys, edge
local history = {}
local now = hs.timer.absoluteTime
local ms = 1000000
-- 冷启动时可能先激活应用，稍后才有输入框。仅对初读退避，单位为毫秒。
local readRetries = { 0 }
local activationRetries = { 0, 200, 400 }

-- 输入源和焦点。查询不切换系统输入源，设置时才选中鼠须管。
function M.ensureSource()
  if hs.keycodes.currentSourceID() == source then return true end
  if hs.eventtap.isSecureInputEnabled() then return false end
  return hs.keycodes.currentSourceID(source)
end

-- 聚焦、Alfred 等面板可以接管键盘焦点，同时让底下的应用保持激活。
local system = hs.axuielement and hs.axuielement.systemWideElement()
local function currentApp(pid, origin)
  if hs.eventtap.isSecureInputEnabled() then return nil, 'secure' end
  if hs.keycodes.currentSourceID() ~= source then return nil, 'inactive' end
  local app = hs.application.frontmostApplication()
  local focused = system and system:attributeValue('AXFocusedApplication')
  local owner = focused and focused:pid()
  if owner and (not app or app:pid() ~= owner) then
    -- 自动切西文的每一步都要求前台应用仍持有键盘焦点。
    if origin == 'activation' then return nil, 'focus_changed' end
    app = hs.application.applicationForPID(owner)
  end
  if not app or (pid and app:pid() ~= pid) then return nil, 'focus_changed' end
  return app
end

-- 色条只接收当前应用的实际回执。显示异常不能中断切换或用户回调。
local modeListener
function M.onMode(fn) modeListener = fn end
-- 焦点交接时前台应用可能短暂为空，显示状态只取决于输入源和安全输入。
function M.isActive()
  return not hs.eventtap.isSecureInputEnabled() and hs.keycodes.currentSourceID() == source
end

local function observed(mode, session)
  if not modeListener then return end
  local ok, err = pcall(modeListener, mode, session)
  if not ok then print('[squirrel] indicator', err) end
end

local function busy()
  local f = hs.eventtap.checkKeyboardModifiers()
  -- 功能键释放后仍可能带有 fn 标志。
  return f.cmd or f.alt or f.ctrl or f.shift
end

-- 最近十次操作只供诊断，切换决策不读取历史。
function M.diagnostics()
  return { source = hs.keycodes.currentSourceID(), pending = pending and pending.trace, last = history[#history] }
end

function M.history() return history end

-- 控制台每行对应一次操作。原始编号和回执保留在 history() 里。
function M.report()
  local lines = { 'source ' .. tostring(hs.keycodes.currentSourceID()) }
  if keys then
    table.insert(lines, 'F18/F19 eventtap ' .. tostring(keys:isEnabled()))
    table.insert(lines, 'Rime edge ' .. (edge and hs.inspect(edge.status()) or 'unavailable'))
  end
  local function append(t)
    local items = { t.time, tostring(t.pid or '-'), t.origin .. '→' .. t.target }
    for _, step in ipairs(t.steps) do
      local r = step.reply
      local value = step.status or step.origin or '…'
      if r then
        value = '#' .. r.session .. ' ' .. r.before
        if r.before ~= r.mode then value = value .. '→' .. r.mode end
      end
      table.insert(items, step.phase .. '(' .. value .. ')')
    end
    table.insert(items, t.status or 'pending')
    if t.ms then table.insert(items, t.ms .. 'ms') end
    table.insert(lines, table.concat(items, '  '))
  end
  for _, t in ipairs(history) do append(t) end
  if pending then append(pending.trace) end
  return table.concat(lines, '\n')
end

local function record(trace, mode, reason)
  trace.mode, trace.status = mode, reason
  history[#history + 1] = trace
  if #history > 10 then table.remove(history, 1) end
end

local function stopRequest(p, mode, reason)
  p.timer:stop()
  bridge.clear(p.id)
  pending = nil
  if p.phase == 'observe' then return end
  p.trace.ms = (now() - p.started) // ms
  record(p.trace, mode, reason)
  if not mode and reason ~= 'superseded' then print('[squirrel]', p.trace.origin, p.phase, reason) end
end

local function finish(p, mode, reason)
  stopRequest(p, mode, reason)
  if mode and not p.lostFocus then observed(mode, p.session) end
  if p.callback then p.callback(mode, reason, p.trace) end
end

local function send(p, app)
  local op = p.key or (p.phase == 'set' and p.target or 'get')
  local id, err = bridge.send(app, op, p.session)
  if not id then return finish(p, nil, err) end
  p.id, p.deadline = id, now() + 200 * ms
  p.step = { phase = p.phase, id = id, op = op }
  table.insert(p.trace.steps, p.step)
end

-- 读、按需设置、回读。只接受当前操作、当前应用、同一 Rime 会话的回复。
local function advance()
  local p = pending
  if not p then return end
  local app, err = currentApp(p.pid, p.trace.origin)
  if not app then return finish(p, nil, err) end
  if p.id then
    local result, failure = bridge.receive(p.id)
    if failure then return finish(p, nil, failure) end
    if not result then
      if now() < p.deadline then return end
      p.step.status = 'timeout'
      local delays = p.trace.origin == 'activation' and activationRetries or readRetries
      local delay = p.phase == 'read' and delays[#p.trace.steps]
      if not delay then return finish(p, nil, 'timeout') end
      bridge.clear(p.id)
      p.id, p.retryAt = nil, now() + delay * ms
      return
    end
    bridge.clear(p.id)
    p.id = nil
    p.step.reply = result
    if result.status ~= 'ok' then return finish(p, nil, result.status) end
    if p.session and p.session ~= result.session then return finish(p, nil, 'session_changed') end
    p.session = result.session
    if p.phase == 'observe' then
      return finish(p, result.mode, 'confirmed')
    elseif p.key then
      -- 手动按键只有一次请求，直接核对处理该键的当前会话回执。
      if result.mode ~= p.target then return finish(p, nil, 'mismatch') end
      return finish(p, result.mode, 'confirmed')
    elseif p.phase == 'set' then
      p.sent, p.phase = p.step.op, 'verify'
    elseif result.mode == p.target then
      return finish(p, result.mode, 'confirmed')
    elseif p.phase == 'verify' and p.sent == p.target then
      return finish(p, nil, 'verify_failed')
    else
      p.phase = 'set'
    end
  end
  local budget = p.trace.origin == 'activation' and 1800 or 850
  if now() - (p.mergedAt or p.started) >= budget * ms then return finish(p, nil, 'busy') end
  if p.retryAt and now() < p.retryAt then return end
  if not busy() then send(p, app) end
end

local function setMode(target, callback, origin, key)
  local trace = { time = os.date('%H:%M:%S'), origin = origin or 'lua', target = target, steps = {} }
  M.ensureSource()
  local app, err = currentApp(nil, origin)
  if not app then
    record(trace, nil, err)
    return false, err
  end
  trace.pid = app:pid()
  local previous = pending
  if previous and previous.pid == trace.pid then
    if origin == 'activation' and previous.phase ~= 'observe' then return true end
    -- 自动化请求可合并。手动键必须发给当前输入框，不能沿用旧会话的回读。
    if not key and previous.phase == 'set' and previous.id then
      local old = previous.callback
      local t = previous.trace
      table.insert(t.steps, { phase = 'superseded', origin = t.origin, target = t.target })
      t.origin, t.target = trace.origin, target
      -- 保留已投递步骤的截止时间，新请求的后续步骤从合并时重新计时。
      previous.mergedAt = now()
      previous.target, previous.callback = target, callback
      if old then old(nil, 'superseded') end
      return true
    end
  end
  -- 同一应用也可能换了输入框。新请求不能用上次初读或回读的结果确认。
  if previous then stopRequest(previous, nil, previous.pid == trace.pid and 'superseded' or 'focus_changed') end
  pending = {
    target = target, pid = trace.pid, started = now(), phase = key and 'key' or 'read',
    key = key, callback = callback, trace = trace,
  }
  pending.timer = hs.timer.doEvery(0.005, advance)
  -- 回调可能再次请求切换，先完成新旧定时器的交接。
  if previous and previous.callback then previous.callback(nil, previous.trace.status, previous.trace) end
  return true
end

function M.pressKey(key)
  if key == 'F18' then return setMode('en', nil, 'left_command', key) end
  if key == 'F19' then return setMode('zh', nil, 'right_command', key) end
  return false, 'invalid_key'
end

function M.toEnIM(callback, origin) return setMode('en', callback, origin) end
function M.toZhIM(callback, origin) return setMode('zh', callback, origin) end

function M.start()
  -- 先拦截功能键，色条不可用时也不能让 F18/F19 泄漏到终端。
  keys = require('mylib/squirrel-keys').start(M)
  local ok, result = pcall(function() return require('mylib/squirrel-edge').start(M) end)
  if ok then edge = result else print('[squirrel-edge]', result) end
  return keys, edge
end

function M.onActivate(english, startup)
  if edge then
    local ok, err = pcall(edge.focusChanged)
    if not ok then print('[squirrel-edge]', err) end
  end
  if startup or english then return setMode('en', nil, 'activation') end
  return M.ensureSource()
end

-- 焦点变化后只读一次，不轮询键盘，不占用切换历史。显式操作始终优先。
function M.invalidateFocus()
  if not pending then return end
  if pending.phase == 'observe' then
    stopRequest(pending, nil, 'superseded')
  else
    pending.lostFocus = true
  end
end

function M.refreshMode()
  if pending then return false end
  local app = currentApp()
  if not app then return end
  local trace = { time = os.date('%H:%M:%S'), pid = app:pid(), origin = 'focus', target = 'get', steps = {} }
  pending = { pid = trace.pid, started = now(), phase = 'observe', trace = trace }
  pending.timer = hs.timer.doEvery(0.005, advance)
  return true
end

-- 仅供显式查询使用。无焦点或未收到新回执时绝不回退到历史状态。
function M.getIM()
  if pending and pending.phase == 'observe' then stopRequest(pending, nil, 'superseded') end
  if pending then return nil, 'pending', pending.target end
  local app, err = currentApp()
  if not app then return nil, err end
  if busy() then return nil, 'busy' end
  local id, failure = bridge.send(app, 'get')
  if not id then return nil, failure end
  local deadline = now() + 60 * ms
  local result
  repeat
    hs.timer.usleep(1000)
    result, failure = bridge.receive(id)
  until result or failure or now() >= deadline
  bridge.clear(id)
  if not result then return nil, failure or 'timeout' end
  local active, reason = currentApp(app:pid())
  if not active then return nil, reason end
  if result.status ~= 'ok' then return nil, result.status end
  observed(result.mode, result.session)
  return result.mode, 'confirmed', nil, result.session
end

function M.describe()
  local mode, status, _, session = M.getIM()
  if not mode then return '鼠须管 · ' .. status end
  return ('鼠须管 · %s  #%s'):format(mode == 'en' and '西文' or '中文', session)
end

return M
