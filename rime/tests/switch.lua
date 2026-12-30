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

local function session(english)
  local ctx = { english = english }
  function ctx:get_option(name)
    assert(name == 'ascii_mode')
    return self.english
  end
  ctx.option_update_notifier = {}
  function ctx.option_update_notifier:connect(fn)
    ctx.notify = fn
    return { disconnect = function() ctx.notify = nil end }
  end
  local env = { engine = { context = ctx } }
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
write('.request', '1 1 zh 1')
assert(deliver(a, 0xffe1, true) == 2 and a.engine.context.english)
write('.request', '2 ' .. os.time() .. ' zh 0')
assert(deliver(a, 0xffe1, true) == 1 and a.engine.context.english)
assert(deliver(a, 0xffe1, false) == 1)
os.remove(file .. '.reply')
write('.request', '3 ' .. os.time() .. ' zh 1')
assert(deliver(a, 0xffe2, true) == 2 and deliver(a, 0xffe2, false) == 2)
assert(deliver(a, 0xffe1, true) == 2 and deliver(a, 0xffe1, false) == 2)
assert(not io.open(file .. '.reply') and a.engine.context.english)
os.remove(file .. '.request')
a.engine.context:notify('ascii_mode')
assert(not io.open(file .. '.reply'))
print('PASS manual Shift, expiry, native Shift_L and late notification')

local clock, pid, secure, flags = 1000, 100, false, {}
local tick, fault, shifts, current = nil, nil, 0, a
local app = { pid = function() return pid end }
local source = 'im.rime.inputmethod.Squirrel.Hans'
local function event(code, down)
  assert(code == 56 or code == 62)
  return { post = function(_, target)
    assert(target == app)
    if fault == 'cold' then
      if not down then fault = nil end
      return
    end
    if fault == 'drop' then return end
    if fault == 'stale' then write('.reply', '99 1 en en ok'); return end
    if code == 56 and down then
      shifts = shifts + 1
      if fault == 'switch' then current = b end
    end
    if code == 56 and fault == 'lost_set' then return end
    local result = deliver(current, code == 56 and 0xffe1 or 0xffe4, down)
    if code == 62 or fault == 'switch' then
      assert(result == 1)
    else
      -- 模拟下游 ascii_composer。只在收到左 Shift 释放后切换并通知。
      assert(result == 2)
      if not down and fault ~= 'ignored_shift' then
        local ctx = current.engine.context
        ctx.english = not ctx.english
        ctx:notify('ascii_mode')
        if fault == 'revert' then ctx.english = true end
      end
    end
  end }
end
hs = {
  keycodes = {
    map = { rightctrl = 62, shift = 56 },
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
package.path = 'macos/hammerspoon/?.lua;' .. package.path
local bridge = require('mylib/squirrel-bridge')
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
ime.toEnIM(); expect('confirmed', 'en'); assert(shifts == 0)
ime.toZhIM(); expect('confirmed', 'zh'); assert(shifts == 1)
ime.toZhIM(); expect('confirmed', 'zh'); assert(shifts == 1)
ime.toEnIM(); pump(2); ime.toZhIM(); expect('confirmed', 'zh')
ime.toEnIM(); expect('confirmed', 'en')
current = b
assert(ime.getIM() == 'zh')
current = a
assert(ime.getIM() == 'en')
print('PASS independent sessions, no-op, rapid reversal and readback')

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

local count = shifts
local callback
fault = 'cold'
ime.toZhIM(function(mode, status, trace)
  callback = mode == 'zh' and status == 'confirmed' and trace.origin == 'right_command'
end, 'right_command')
ime.onActivate(true)
local mode, status, target = ime.getIM()
assert(not mode and status == 'pending' and target == 'zh')
expect('confirmed', 'zh')
local steps = ime.diagnostics().last.steps
assert(callback and shifts == count + 1 and #steps == 4)
assert(ime.report():find('right_command→zh  read(timeout)  read(#1 en)  set(#1 en→zh)  verify(#1 zh)  confirmed', 1, true))
assert(steps[1].status == 'timeout' and steps[2].phase == 'read' and steps[1].id ~= steps[2].id)
assert(steps[3].phase == 'set' and steps[4].phase == 'verify')
ime.toEnIM(); expect('confirmed', 'en')
count = shifts
fault = 'lost_set'; ime.toZhIM(); expect('timeout')
assert(shifts == count + 1 and a.engine.context.english)
fault = 'ignored_shift'; ime.toZhIM(); expect('timeout')
assert(shifts == count + 2 and a.engine.context.english)
print('PASS retry first probe only, no repeated Shift on timeout')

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
hs_ime.fini(a)
hs_ime.fini(b)
assert(not a.engine.context.notify and not b.engine.context.notify)
