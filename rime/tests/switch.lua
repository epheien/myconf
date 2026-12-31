-- 加载实际两端代码，仅模拟 macOS 事件投递、时钟和 Rime context。
local home = assert(os.getenv('RIME_TEST_HOME'), '请通过 ./rime/tests/run.sh 运行')
assert(home == os.getenv('HOME') and home:match('/rime%-check%.%w+$'))
local dir = home .. '/Library/Rime'
local file = dir .. '/.hs-ime'
local function write(path, value)
  local f = assert(io.open(file .. path, 'w'))
  assert(f:write(value))
  assert(f:close())
end

rime_api = { get_user_data_dir = function() return dir end }
dofile('rime/rime.lua')

local fault, modeKeys, modeWrites = nil, 0, 0
function KeyEvent(name) return name end

package.path = 'macos/hammerspoon/?.lua;' .. package.path
local bridge = require('mylib/squirrel-bridge')

local function session(english)
  local ctx = { english = english }
  function ctx:get_option(name)
    assert(name == 'ascii_mode')
    return self.english
  end
  ctx.option_update_notifier = {
    connect = function(_, fn)
      ctx.notify = fn
      return { disconnect = function() ctx.notify = nil end }
    end,
  }
  function ctx:setEnglish(value)
    -- librime 即使写入同一值也会发通知，不能只统计 F18/F19 次数。
    modeWrites = modeWrites + 1
    self.english = value
    if self.notify then self.notify(self, 'ascii_mode') end
  end
  function ctx:set_option(name, value)
    assert(name == 'ascii_mode')
    self:setEnglish(value)
  end
  local env = { engine = { context = ctx } }
  -- 只允许用原生功能键定向设置模式，不借用 Shift、Control 或 Option。
  function env.engine:process_key(key)
    assert(key == 'F18' or key == 'F19', 'unexpected mode key')
    modeKeys = modeKeys + 1
    if fault ~= 'ignored_key' then ctx:setEnglish(key == 'F18') end
  end
  hs_ime.init(env)
  return env
end
local a, b = session(true), session(false)
local function deliver(env, code, down)
  return hs_ime.func({ keycode = code, release = function() return not down end }, env)
end

-- 普通字母与手动 Shift 必须放行。过期请求不能改变输入法。
assert(deliver(a, 97, true) == 2)
assert(deliver(a, 0xffe2, true) == 2 and deliver(a, 0xffe2, false) == 2)
assert(deliver(a, 0xffe1, true) == 2)
assert(deliver(a, 0xffe1, false) == 2)
local wakeKey = 0xffec
-- 左右 Control 均不参与切换。
for _, code in ipairs({ 0xffe3, 0xffe4 }) do
  assert(deliver(a, code, true) == 2 and deliver(a, code, false) == 2)
end
-- 未经转发的实体功能键也要交给原生 key_binder。
assert(deliver(a, 0xffcf, true) == 2 and deliver(a, 0xffd0, true) == 2)
write('.request', '1 1 zh 1')
assert(deliver(a, wakeKey, true) == 2 and a.engine.context.english)
write('.request', '2 ' .. os.time() .. ' zh 0')
assert(deliver(a, wakeKey, true) == 1 and a.engine.context.english)
assert(deliver(a, wakeKey, false) == 1)
os.remove(file .. '.reply')
write('.request', '3 ' .. os.time() .. ' zh 1')
for _, code in ipairs({ 0xffe3, 0xffe4 }) do
  assert(deliver(a, code, true) == 2 and deliver(a, code, false) == 2)
end
assert(deliver(a, 0xffe2, true) == 2 and deliver(a, 0xffe2, false) == 2)
assert(deliver(a, 0xffe1, true) == 2 and deliver(a, 0xffe1, false) == 2)
assert(not io.open(file .. '.reply') and a.engine.context.english)
assert(deliver(a, wakeKey, false) == 1 and not a.engine.context.english)
assert(deliver(a, wakeKey, true) == 1 and deliver(a, wakeKey, false) == 1)
-- 重复事件不能把原回执里的 en → zh 覆盖成 zh → zh。
local first = assert(bridge.receive('3'))
assert(modeKeys == 1 and first.before == 'en' and first.mode == 'zh' and first.status == 'ok')
write('.request', '4 ' .. os.time() .. ' en 1')
assert(deliver(a, wakeKey, true) == 1 and a.engine.context.english)
os.remove(file .. '.request')
os.remove(file .. '.reply')
assert(deliver(a, wakeKey, false) == 1 and deliver(a, wakeKey, false) == 2)
assert(modeKeys == 2)
modeKeys = 0
print('PASS manual Shift, expiry, release-only and duplicate delivery')

local clock, pid, secure, flags = 1000, 100, false, {}
local tick, current = nil, a
local app = { pid = function() return pid end }
local panel = { pid = function() return 777 end }
local focused, panelOpen, expectedTarget = nil, false, app
local source = 'im.rime.inputmethod.Squirrel.Hans'
local function event(code, down)
  assert(code == 54, 'only the wake event may reach the app')
  -- 复现合成事件残留 Option 的情况。实体修饰键状态仍由 flags 单独控制。
  local ev = { flags = { alt = true, ctrl = true, fn = true } }
  function ev:setFlags(value)
    self.flags = value
    return self
  end
  function ev:post(target)
    assert(target == expectedTarget, 'sent wake event to the wrong process')
    assert(not self.flags.alt and not self.flags.ctrl and not self.flags.fn, 'stale event modifiers')
    if down then
      assert(self.flags.cmd and not self.flags.shift)
    else
      assert(next(self.flags) == nil, 'release must clear modifiers')
    end
    if fault == 'cold' then
      if not down then fault = nil end
      return
    end
    if fault == 'drop' then return end
    if fault == 'stale' then write('.reply', '99 1 en en ok'); return end
    local f = assert(io.open(file .. '.request'))
    local op = assert(f:read('l'):match('^%d+ %d+ (%w+)'))
    f:close()
    if op ~= 'get' then
      if fault == 'switch' then current = b end
      if fault == 'lost_set' then return end
    end
    assert(deliver(current, wakeKey, down) == 1)
    if fault == 'revert' and op ~= 'get' and not down then current.engine.context:setEnglish(true) end
  end
  return ev
end
hs = {
  keycodes = {
    map = { rightcmd = 54 },
    currentSourceID = function(value)
      if value then source = value; return true end
      return source
    end,
  },
  application = {
    frontmostApplication = function() return app end,
    applicationForPID = function(id)
      assert(id == panel:pid())
      if panelOpen then return panel end
    end,
  },
  axuielement = { systemWideElement = function()
    return { attributeValue = function(_, name)
      assert(name == 'AXFocusedApplication')
      return focused
    end }
  end },
  eventtap = {
    event = { newKeyEvent = event },
    isSecureInputEnabled = function() return secure end,
    checkKeyboardModifiers = function() return flags end,
  },
  timer = {
    absoluteTime = function() return clock end,
    usleep = function(us) clock = clock + us * 1000 end,
    doEvery = function(_, fn)
      assert(not tick)
      tick = fn
      return { stop = function() tick = nil end }
    end,
  },
}
local unbound, errorCode = bridge.send(app, 'zh')
assert(not unbound and errorCode == 'missing_session')
write('.reply', '42 1 en zh ok')
assert(not bridge.receive('41') and bridge.receive('42').mode == 'zh')
bridge.clear('41')
assert(bridge.receive('42'))
bridge.clear('42')
write('.reply', '43 1 en xx ok')
local _, invalid = bridge.receive('43')
assert(invalid == 'invalid_reply')
bridge.clear('43')
print('PASS transport matches request IDs')

local ime = require('mylib/squirrel')
local function pump(n)
  for _ = 1, n or 200 do
    if not tick then return end
    clock = clock + 5000000
    tick()
  end
end
local function expect(status, mode)
  pump()
  local result = ime.diagnostics().last
  assert(not tick and result.status == status and result.mode == mode, result.status)
  assert(not io.open(file .. '.request', 'r'))
end

source = 'other'
local inactive, reason = ime.getIM()
assert(not inactive and reason == 'inactive' and source == 'other')
assert(ime.ensureSource())
assert(ime.getIM() == 'en')
print('PASS input source selection and non-mutating query')
ime.toEnIM(); expect('confirmed', 'en'); assert(modeKeys == 0)
ime.toZhIM(); expect('confirmed', 'zh'); assert(modeKeys == 1)
ime.toZhIM(); expect('confirmed', 'zh'); assert(modeKeys == 1)
ime.toEnIM(); pump(2); ime.toZhIM(); expect('confirmed', 'zh')
ime.toEnIM(); expect('confirmed', 'en')
print('PASS isolated modifiers, no-op, rapid reversal and readback')

-- 普通应用共享最后的模式。即使焦点查询还没有发出，首个真实按键也要用新模式。
current = b
assert(b.engine.context.english)
assert(ime.getIM() == 'en' and b.engine.context.english)
ime.pressKey('F19'); expect('confirmed', 'zh')
current = a
assert(ime.onActivate(false))
assert(deliver(a, 110, true) == 2 and not a.engine.context.english)
assert(ime.getIM() == 'zh')
-- 终端、微信和新输入框在获取焦点之前已经一致，焦点查询和首键不得补写。
local terminal = session(true)
assert(not terminal.engine.context.english and not b.engine.context.english)
local function checkHandoff(english)
  local writes = modeWrites
  for _, env in ipairs({ a, b, a }) do
    current = env
    assert(env.engine.context.english == english)
    assert(ime.onActivate(false))
    ime.refreshMode(); pump()
    assert(ime.getIM() == (english and 'en' or 'zh'))
    assert(deliver(env, 110, true) == 2 and env.engine.context.english == english)
  end
  assert(modeWrites == writes, 'focus, query or first key wrote ascii_mode')
end
checkHandoff(false)
-- 微信中文 → 终端，只有此处需要切西文。再进入已经是西文的终端只读一次。
local previousKeys, previousWrites = modeKeys, modeWrites
current = terminal
assert(ime.onActivate(true)); expect('confirmed', 'en')
assert(modeKeys == previousKeys + 1 and #ime.diagnostics().last.steps == 3)
assert(modeWrites == previousWrites + 3, 'expected one mode write per live session')
checkHandoff(true)
local writes = modeWrites
current = terminal
assert(ime.onActivate(true)); expect('confirmed', 'en')
assert(modeWrites == writes and #ime.diagnostics().last.steps == 1)
-- 终端手动切中文后切到微信，不能再触发模式修改。
ime.pressKey('F19'); expect('confirmed', 'zh')
assert(modeWrites == writes + 3, 'manual switch must update each live session once')
checkHandoff(false)
print('PASS zero mode writes on focus, query, first key and already-English activation')
-- 关闭会话不清空全局模式，后台会话的默认值和通知也不能覆盖它。
hs_ime.fini(terminal)
local fresh = session(true)
assert(not fresh.engine.context.english)
assert(deliver(fresh, 110, true) == 2 and not fresh.engine.context.english)
a.engine.context:setEnglish(true)
hs_ime.fini(fresh)
assert(deliver(a, 110, true) == 2 and not a.engine.context.english)
ime.toEnIM(); expect('confirmed', 'en')
assert(not fresh.engine.context.english and not terminal.engine.context.english, 'wrote a closed session')
print('PASS global mode across ordinary apps, terminal, first key and session teardown')

-- 冷启动的终端晚于应用激活事件才有输入框。仅重试初读，手动切换可随时抢占。
ime.pressKey('F19'); expect('confirmed', 'zh')
local coldApp = session(true)
current = coldApp
fault = 'drop'
ime.onActivate(true); pump(160)
assert(tick, 'activation ended before cold window became ready')
fault = nil
expect('confirmed', 'en')
local activation = ime.diagnostics().last
assert(activation.origin == 'activation' and #activation.steps >= 4)
for index = 1, 3 do assert(activation.steps[index].op == 'get') end
current = a
assert(ime.getIM() == 'en')
fault = 'drop'
ime.onActivate(true); pump(100)
fault = nil
ime.pressKey('F19'); expect('confirmed', 'zh')
ime.pressKey('F18'); expect('confirmed', 'en')
print('PASS cold activation retries only initial reads and yields to manual requests')

-- 终端的第四次初读才成功，自动切换已发出。新的反向请求要有自己的等待时间。
ime.pressKey('F19'); expect('confirmed', 'zh')
fault = 'drop'
ime.onActivate(true); pump(160)
fault = nil
for _ = 1, 120 do
  pump(1)
  if a.engine.context.english then break end
end
assert(tick and a.engine.context.english)
ime.toZhIM(nil, 'url')
expect('confirmed', 'zh')
assert(not a.engine.context.english)
ime.toEnIM(); expect('confirmed', 'en')
print('PASS new request during delayed activation retains its own timeout')

-- 同一应用换输入框。后发的西文请求不能沿用旧输入框尚未处理的西文回执。
local superseded
ime.toZhIM(function(_, status) superseded = status end)
pump(1)
current = b
ime.toEnIM()
expect('confirmed', 'en')
assert(superseded == 'superseded')
assert(b.engine.context.english, 'stale confirmation from the previous input field')
assert(ime.getIM() == 'en')

-- 同样不能在回读阶段用旧会话确认新输入框的请求。
current = a
ime.toZhIM(); pump(3)
current = b
ime.toZhIM(); expect('confirmed', 'zh')
assert(ime.getIM() == 'zh')
current = a
ime.toEnIM(); expect('confirmed', 'en')
print('PASS fresh read when switching fields during read or verification')

-- 回调中再次发起请求时，始终只有一个定时器，且以最后一次显式请求为准。
ime.toEnIM(function(_, reason)
  assert(reason == 'superseded')
  ime.toZhIM()
end)
ime.toEnIM()
expect('confirmed', 'zh')
ime.toEnIM(); expect('confirmed', 'en')
print('PASS reentrant supersession callback')

local count = modeKeys
local callback
fault = 'cold'
ime.toZhIM(function(mode, status, trace)
  callback = mode == 'zh' and status == 'confirmed' and trace.origin == 'url'
end, 'url')
ime.onActivate(true)
local mode, status, target = ime.getIM()
assert(not mode and status == 'pending' and target == 'zh')
expect('confirmed', 'zh')
local steps = ime.diagnostics().last.steps
assert(callback and modeKeys == count + 1 and #steps == 4)
assert(ime.report():find('url→zh  read(timeout)  read(#1 en)  set(#1 en→zh)  verify(#1 zh)  confirmed', 1, true))
assert(steps[1].status == 'timeout' and steps[2].phase == 'read' and steps[1].id ~= steps[2].id)
assert(steps[3].phase == 'set' and steps[4].phase == 'verify')
ime.toEnIM(); expect('confirmed', 'en')
count = modeKeys
fault = 'lost_set'; ime.toZhIM(); expect('timeout')
assert(modeKeys == count and a.engine.context.english)
fault = 'ignored_key'; ime.toZhIM(); expect('mismatch')
assert(modeKeys == count + 1 and a.engine.context.english)
print('PASS retry first probe only, no repeated mode key on timeout')

fault = 'switch'; ime.toZhIM(); expect('session_changed')
assert(a.engine.context.english and b.engine.context.english and modeKeys == count + 1)
current = a
fault = 'stale'; ime.toZhIM(); expect('timeout')
fault = 'drop'; ime.toZhIM(); expect('timeout')
fault = 'revert'; ime.toZhIM(); expect('verify_failed')
fault = nil
ime.toZhIM(); pump(1); pid = 101; expect('focus_changed')
secure = true
assert(not ime.toZhIM() and not ime.getIM())
secure = false
flags = { cmd = true }; ime.toZhIM(); expect('busy')
flags = { fn = true }; ime.toZhIM(); expect('confirmed', 'zh')
assert(#ime.history() == 10)
print('PASS stale replies, timeout, focus change, unexpected mode, secure input and modifiers')

-- 键盘焦点在弹窗，但前台应用和进程号不变。收发都必须使用面板进程。
local popup = session(false)
current, focused, panelOpen, expectedTarget = popup, panel, true, panel
flags = {}
local beforePanel = modeWrites
local accepted, blocked = ime.onActivate(true)
assert(not accepted and blocked == 'focus_changed' and not tick)
local panelMode, _, _, panelSession = ime.getIM()
assert(panelMode == 'zh' and panelSession == popup.session and modeWrites == beforePanel)
ime.pressKey('F18'); expect('confirmed', 'en')
assert(ime.diagnostics().last.pid == panel:pid())
ime.pressKey('F19'); expect('confirmed', 'zh')
assert(ime.diagnostics().last.steps[1].reply.session == popup.session)
-- 发出初读后前台应用已变，AX 还报告原来的进程。旧应用的激活规则必须停止。
local frontmost = hs.application.frontmostApplication
hs.application.frontmostApplication = function() return panel end
beforePanel = modeWrites
assert(ime.onActivate(true))
pump(1)
hs.application.frontmostApplication = frontmost
expect('focus_changed')
assert(modeWrites == beforePanel, 'activation continued after foreground app changed')
-- 面板在发键前关闭，或者系统还报告面板有焦点但查不到进程，均不能投递给底下的窗口。
beforePanel = modeWrites
ime.pressKey('F18')
focused, current = app, a
expect('focus_changed')
focused, panelOpen = panel, false
local unavailable, failure = ime.getIM()
assert(not unavailable and failure == 'focus_changed' and modeWrites == beforePanel)
-- 回执返回前失焦，不能沿用旧进程的回执。没有 AX 信息时普通应用照常工作。
panelOpen, current = true, popup
ime.pressKey('F19'); pump(1)
focused, current, expectedTarget = nil, a, app
expect('focus_changed')
assert(ime.getIM() == 'zh' and modeWrites == beforePanel)
hs_ime.fini(popup)
print('PASS panel focus, guarded activation, closed panel and late reply')

-- 经过真实的按键入口和切换控制器，模拟按下、自动重复和释放。
hs.keycodes.map.f18, hs.keycodes.map.f19 = 79, 80
hs.eventtap.event.types = { keyDown = 10, keyUp = 11 }
hs.eventtap.event.properties = { keyboardEventAutorepeat = 8 }
local intercept
hs.eventtap.new = function(types, callback)
  assert(types[1] == 10 and types[2] == 11 and #types == 2)
  return { start = function(self) intercept = callback; return self end }
end
assert(require('mylib/squirrel-keys').start(ime))
local function key(code, kind, repeated)
  return intercept({
    getKeyCode = function() return code end,
    getType = function() return kind end,
    getProperty = function(_, field)
      assert(field == hs.eventtap.event.properties.keyboardEventAutorepeat)
      return repeated or 0
    end,
  })
end
local f18, f19 = hs.keycodes.map.f18, hs.keycodes.map.f19
local down, up = hs.eventtap.event.types.keyDown, hs.eventtap.event.types.keyUp
assert(not key(0, down) and not key(0, up) and not tick)
for _, code in ipairs({ f18, f19 }) do
  flags = code == f18 and { fn = true } or {}
  assert(key(code, down))
  expect('confirmed', code == f18 and 'en' or 'zh')
  local steps = ime.diagnostics().last.steps
  assert(#steps == 1 and steps[1].phase == 'key' and steps[1].op == (code == f18 and 'F18' or 'F19'))
  assert(ime.diagnostics().last.origin == (code == f18 and 'left_command' or 'right_command'))
  assert(key(code, down, 1) and key(code, up) and not tick)
end
secure = true
assert(key(f18, down) and key(f18, up) and not tick)
secure = false
print('PASS F18/F19 routing, repeat and release suppression, other keys untouched')

assert(not ime.pressKey('F17') and not tick)
count = modeKeys
assert(key(f18, down) and key(f18, up))
pump(1)  -- 已发出 F18，回执尚未处理。
assert(tick and modeKeys == count + 1 and current.engine.context.english)
assert(key(f19, down) and key(f19, up))
expect('confirmed', 'zh')
assert(modeKeys == count + 2 and ime.diagnostics().last.origin == 'right_command')
assert(key(f19, down) and key(f19, up))
expect('confirmed', 'zh')
assert(modeKeys == count + 2)
fault = 'ignored_key'
assert(key(f18, down) and key(f18, up))
expect('mismatch')
assert(modeKeys == count + 3)
print('PASS single request per key, rapid reversal, no-op and missing native binding')

-- 自动切西文的回执还没处理就换了输入框，手动键要作用于新会话。
fault = nil
local oldField, newField = session(false), session(false)
current = oldField
superseded = nil
ime.toEnIM(function(_, status) superseded = status end, 'activation')
pump(2)
assert(tick and oldField.engine.context.english)
current = newField
assert(key(f18, down) and key(f18, up))
expect('confirmed', 'en')
assert(superseded == 'superseded' and newField.engine.context.english)
local manual = ime.diagnostics().last
assert(#manual.steps == 1 and manual.steps[1].op == 'F18')
assert(manual.steps[1].reply.session == newField.session)
print('PASS manual key targets the current field during an automatic switch')

-- 焦点探测不挤占切换历史，不延迟手动按键，不把旧窗口回执交给色条。
local received
ime.onMode(function(value, id) received = id .. ' ' .. value end)
ime.refreshMode(); pump(1)
assert(ime.report():find('focus→get', 1, true))
ime.invalidateFocus(); pump()
assert(not received and not tick)
ime.refreshMode(); pump()
assert(received == newField.session .. ' en' and ime.diagnostics().last == manual)
ime.refreshMode(); pump(1)
ime.pressKey('F19'); expect('confirmed', 'zh')
assert(received == newField.session .. ' zh')
ime.pressKey('F18'); pump(1); ime.invalidateFocus(); expect('confirmed', 'en')
assert(received == newField.session .. ' zh')
ime.refreshMode(); pump(1)
clock = clock + 1000 -- 主动查询必须有独立的单调时钟编号。
assert(ime.getIM() == 'en' and not tick and received == newField.session .. ' en')
print('PASS read-only focus refresh, manual priority and stale focus suppression')

local function modeFile()
  local f = assert(io.open(file .. '.mode'))
  local line = f:read('a')
  f:close()
  return line
end
local ctx = newField.engine.context
local initial = modeFile()
assert(initial:match(' ' .. newField.session .. ' en$'))
ctx:setEnglish(true)
oldField.engine.context:setEnglish(false)
assert(deliver(newField, 97, true) == 2 and modeFile() == initial)
ctx:setEnglish(false)
assert(modeFile():match(' ' .. newField.session .. ' zh$'))
assert(deliver(oldField, 97, true) == 2)
hs_ime.fini(newField)
assert(not ctx.notify and modeFile():match(' ' .. oldField.session .. ' zh$'))
hs_ime.fini(oldField)
assert(not io.open(file .. '.mode'))
print('PASS native option changes, duplicate suppression, session handoff and cleanup')

-- 检查画布本身，避免只有诊断状态正确而屏幕仍显示旧颜色。
local bars, listeners = {}, {}
local function watcher(name)
  return { new = function(fn)
    listeners[name] = fn
    return { start = function(self) return self end }
  end }
end
local frames = { { x = 0, y = 0, w = 1512 }, { x = -1920, y = -40, w = 1920 } }
hs.screen = {
  watcher = watcher('screen'),
  allScreens = function()
    local screens = {}
    for _, frame in ipairs(frames) do
      screens[#screens + 1] = { fullFrame = function() return frame end }
    end
    return screens
  end,
}
hs.canvas = { new = function(frame)
  local bar = { frame = frame, hides = 0 }
  function bar:level(level) assert(level == 'overlay'); return self end
  function bar:behavior() return self end
  function bar:clickActivating(activate) assert(not activate) end
  function bar:show() self.visible = true end
  function bar:hide() self.hides = self.hides + 1; self.visible = false end
  function bar:delete() self.deleted = true end
  bars[#bars + 1] = bar
  return bar
end }
hs.pathwatcher = { new = function(path, fn)
  assert(path == file .. '.mode')
  return watcher('mode').new(fn)
end }
hs.keycodes.inputSourceChanged = function(fn) listeners.source = fn end
hs.timer.delayed = { new = function(_, fn)
  return {
    start = function() listeners.refresh = fn end,
    stop = function() listeners.refresh = nil end,
  }
end }
local power = watcher('power')
power.screensDidLock, power.screensDidUnlock = 1, 2
power.screensDidSleep, power.screensDidWake = 3, 4
hs.caffeinate = { watcher = power }
local edge = require('mylib/squirrel-edge').start(ime)
current = a
a.engine.context:setEnglish(false)
edge.focusChanged()
listeners.refresh(); pump()
assert(edge.status().screens == 2 and bars[1].visible and bars[2].visible)
local rect, fill = bars[2].frame, bars[2][1].fillColor
assert(rect.x == -1920 and rect.y == -40 and rect.w == 1920 and rect.h == 5)
assert(fill.red > 0.99 and fill.green == 0 and fill.blue == 0 and fill.alpha == 0.4)
a.engine.context:setEnglish(true); listeners.mode()
assert(edge.status().mode == 'en' and not bars[1].visible and not bars[2].visible)
ime.pressKey('F19'); expect('confirmed', 'zh')
assert(bars[1].visible and edge.status().session == a.session)
-- 终端手动切中文后回到普通应用。即使新输入框之前是西文，红条也不能闪。
local hides, keysBefore = bars[1].hides, modeKeys
local ordinary = session(true)
assert(not ordinary.engine.context.english)
local writesBefore = modeWrites
current = ordinary
local front = hs.application.frontmostApplication
hs.application.frontmostApplication = function() return nil end
edge.focusChanged()
hs.application.frontmostApplication = front
edge.focusChanged(); listeners.mode()
assert(ime.onActivate(false))
assert(bars[1].visible and edge.status().mode == 'zh' and not edge.status().session,
  'focus transition hid confirmed global Chinese mode')
listeners.refresh(); pump()
assert(not ordinary.engine.context.english and edge.status().session == ordinary.session)
assert(bars[1].hides == hides and modeKeys == keysBefore and modeWrites == writesBefore, 'unnecessary hide or switch')
-- 旧会话关闭、焦点查询暂时无回执，仍沿用全局模式。
hs_ime.fini(ordinary); listeners.mode()
current = a
edge.focusChanged()
fault = 'drop'; listeners.refresh(); pump(); fault = nil
assert(bars[1].visible and bars[1].hides == hides)
edge.focusChanged(); listeners.refresh(); pump()
assert(edge.status().session == a.session and bars[1].hides == hides)
-- 输入源没变的重复通知也不能导致闪烁，安全输入仍需隐藏。
listeners.source(); listeners.refresh(); pump()
assert(bars[1].hides == hides)
secure = true; edge.focusChanged()
assert(not bars[1].visible and not edge.status().mode)
secure = false; edge.focusChanged(); listeners.refresh(); pump()
assert(bars[1].visible)
print('PASS uninterrupted Chinese indicator across focus, session teardown and missing replies')
-- F18 的回执还在路上时，手动 Shift 又切回中文。两个通知顺序都要保留最后的模式。
for _, fileFirst in ipairs({ true, false }) do
  ime.pressKey('F18'); pump(1)
  assert(a.engine.context.english)
  a.engine.context:setEnglish(false)
  if fileFirst then listeners.mode() end
  expect('confirmed', 'en')
  listeners.mode()
  assert(bars[1].visible and edge.status().mode == 'zh', 'old F18 reply overwrote manual Shift')
end
-- 没有收到辅助功能通知时，也不能拿旧输入框的回执覆盖新会话。
ime.refreshMode(); pump(1)
current = session(true)
assert(deliver(current, 97, true) == 2 and not current.engine.context.english)
current.engine.context:setEnglish(true)
pump(); listeners.mode()
assert(not bars[1].visible and edge.status().session == current.session, 'stale reply hid session change')
current = a
assert(deliver(current, 97, true) == 2 and current.engine.context.english)
listeners.mode()
assert(not bars[1].visible)
ime.pressKey('F19'); expect('confirmed', 'zh')
print('PASS native changes beat late replies for both event orders and across sessions')
frames[2] = nil
listeners.screen()
assert(bars[1].deleted and bars[2].deleted and bars[3].visible and edge.status().screens == 1)
listeners.power(power.screensDidLock)
assert(not bars[3].visible and not listeners.refresh)
listeners.power(power.screensDidSleep)
listeners.power(power.screensDidWake)
assert(not listeners.refresh, 'wake while locked must not probe the active window')
listeners.power(power.screensDidUnlock)
listeners.refresh(); pump()
assert(bars[3].visible)
source = 'other'; listeners.source(); listeners.refresh(); pump()
assert(not bars[3].visible and not tick and source == 'other')
write('.mode', 'bad')
assert(not bridge.modeSnapshot())
print('PASS real mode drives red bars, monitor changes, focus reset, lock and inactive source')
