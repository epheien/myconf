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

local fault, modeKeys = nil, 0
function KeyEvent(name) return name end

package.path = 'macos/hammerspoon/?.lua;' .. package.path
local bridge = require('mylib/squirrel-bridge')

local function session(english)
  local ctx = { english = english }
  function ctx:get_option(name)
    assert(name == 'ascii_mode')
    return self.english
  end
  local env = { engine = { context = ctx } }
  -- 只允许用原生功能键定向设置模式，不借用 Shift、Control 或 Option。
  function env.engine:process_key(key)
    assert(key == 'F18' or key == 'F19', 'unexpected mode key')
    modeKeys = modeKeys + 1
    if fault ~= 'ignored_key' then ctx.english = key == 'F18' end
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
    assert(target == app)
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
    if fault == 'revert' and op ~= 'get' and not down then current.engine.context.english = true end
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
  application = { frontmostApplication = function() return app end },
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
current = b
assert(ime.getIM() == 'zh')
current = a
assert(ime.getIM() == 'en')
print('PASS isolated modifiers, independent sessions, no-op, rapid reversal and readback')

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
assert(a.engine.context.english and not b.engine.context.english)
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
