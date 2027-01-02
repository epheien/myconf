-- 通过真实 init.lua 验证版本选择和共用入口。窗口管理等无关模块不启动。
package.path = 'macos/hammerspoon/?.lua;' .. package.path
package.loaded['mylib/window-manager'] = { setup = function() end }
package.loaded['mylib/sidebar-fixer'] = {}
local abc, chinese = 'com.apple.keylayout.ABC', 'com.tencent.inputmethod.wetype.pinyin'
local function noop() end
local function watcher()
  return { start = function(self) return self end, stop = noop, isEnabled = function() return true end }
end
local function loadConfig(major, front)
  for _, name in ipairs({ 'ime-legacy', 'squirrel', 'squirrel-bridge', 'squirrel-keys', 'squirrel-edge' }) do
    package.loaded['mylib/' .. name] = nil
  end
  local t = { source = chinese, now = 0, events = {}, keys = {}, urls = {}, taps = 0 }
  package.preload['mylib/squirrel-edge'] = function()
    return { start = function()
      return { focusChanged = function() t.focused = true end, status = function() return {} end }
    end }
  end
  local app = { name = function() return front or 'WeChat' end, pid = function() return 42 end }
  hs = {
    host = { operatingSystemVersion = function() return { major = major } end },
    keycodes = {
      map = { f18 = 79, f19 = 80 },
      currentSourceID = function(id)
        if not id then return t.source end
        t.source = id
        table.insert(t.events, id)
        return true
      end,
    },
    application = {
      frontmostApplication = function() return app end,
      watcher = { activated = 1, new = function(fn) t.activate = fn; return watcher() end },
    },
    hotkey = {
      setLogLevel = noop,
      new = function() return { enable = noop, disable = noop } end,
      bind = function(mods, key, down, up)
        if #mods > 0 then return end
        assert(not down and up and not t.keys[key])
        t.keys[key] = up
        return watcher()
      end,
    },
    eventtap = {
      isSecureInputEnabled = function() return t.secure end,
      new = function() t.taps = t.taps + 1; return watcher() end,
      event = {
        types = { keyDown = 10, keyUp = 11 }, properties = { keyboardEventAutorepeat = 8 },
        newSystemKeyEvent = function(name, down)
          assert(name == 'CAPS_LOCK')
          return { post = function() table.insert(t.events, down and 'down' or 'up') end }
        end,
      },
    },
    timer = {
      absoluteTime = function() return t.now end,
      usleep = function(us) table.insert(t.events, us) end,
      doAfter = function(_, fn) t.check = fn end,
      doEvery = watcher,
    },
    urlevent = { bind = function(name, fn) t.urls[name] = fn end },
    pasteboard = {
      watcher = { new = function(fn) t.clipboard = fn; return watcher() end },
      setContents = noop,
    },
    alert = { show = function(msg) t.alert = msg end },
    inspect = tostring,
  }
  dofile('macos/hammerspoon/init.lua')
  local events = { 'toEnIM', 'toZhIM', 'getIM', 'imeDebug', 'resizeWindow', 'openNewWindow' }
  for _, name in ipairs(events) do
    assert(t.urls[name] and t.urls[name:lower()] == t.urls[name], 'missing URL alias: ' .. name:lower())
  end
  return t
end

for _, major in ipairs({ 10, 11, 12 }) do
  -- 即使在终端里重载，旧版也只在下一次激活终端时切到 ABC。
  local t = loadConfig(major, 'kitty')
  assert(MyConf.ime == package.loaded['mylib/ime-legacy'])
  assert(not MyConf.imeEdge and t.taps == 0 and #t.events == 0)
  for name in pairs(package.loaded) do assert(not name:match('^mylib/squirrel'), name) end
  t.urls.getIM()
  assert(t.alert == chinese and MyConf.getIM() == 'zh')
  assert(MyConf.ime.report():find(chinese, 1, true))
  local function expectEvents(expected)
    assert(table.concat(t.events, ',') == expected)
    t.events = {}
  end
  local caps = 'down,10000,up'
  t.keys[80]() -- 已是中文
  t.keys[79]()
  t.keys[79]() -- 模拟输入源尚未更新
  expectEvents(caps)
  t.source = abc
  t.urls.toEnIM()
  expectEvents('')
  t.keys[80]() -- 立即反向
  expectEvents(caps)
  t.source = chinese
  t.activate('WeChat', 1)
  expectEvents('')
  t.activate('kitty', 1)
  expectEvents(abc)
  assert(MyConf.getIM() == 'en')
  t.urls.toZhIM()
  expectEvents(caps)
  t.source = chinese
  t.clipboard('toEnIM()')
  expectEvents(caps)
  assert(not t.check) -- 按键、URL 和剪贴板切换均无需回读定时器。
  t.now = 1000000000
  local confirmed
  assert(MyConf.toEnIM(function(mode, status) confirmed = mode == 'en' and status == 'confirmed' end))
  t.source = abc
  t.check()
  assert(confirmed)
  expectEvents(caps)

  -- 发出 Caps Lock 不代表系统已经切换，回读也不能确认已被替代的请求。
  local failure
  local function failed(mode, status)
    assert(not mode)
    failure = status
  end
  assert(MyConf.toZhIM(failed))
  t.check()
  assert(failure == 'verify_failed')
  t.now = 2000000000
  assert(MyConf.toZhIM(failed))
  t.source, t.now = chinese, t.now + 10000000
  t.keys[79]()
  t.check()
  assert(failure == 'superseded')
  expectEvents(table.concat({ caps, caps, caps }, ','))

  t.secure = true
  local accepted, reason = MyConf.toEnIM()
  assert(not accepted and reason == 'secure')
  t.secure, t.source = false, nil
  accepted, reason = MyConf.toEnIM()
  assert(not accepted and reason == 'unavailable' and not MyConf.getIM())
  expectEvents('')
end
print('PASS macOS 10-12 legacy sources, release keys, debounce, activation, URL and OSC 52')

for _, major in ipairs({ 13, 15, 26 }) do
  local t = loadConfig(major)
  assert(not package.loaded['mylib/ime-legacy'] and not next(t.keys))
  assert(MyConf.ime == package.loaded['mylib/squirrel'] and MyConf.imeKeys:isEnabled() and t.taps == 1)
  assert(MyConf.imeEdge and t.focused and t.source == 'im.rime.inputmethod.Squirrel.Hans')
  assert(MyConf.ime.diagnostics().pending.target == 'en')
  assert(MyConf.ime.report():find('F18/F19 eventtap true', 1, true))
  -- Neovim 退出插入模式时的 URL 可能以全小写送达。
  t.urls.tozhim()
  assert(MyConf.ime.diagnostics().pending.target == 'zh')
  t.urls.toenim()
  local request = MyConf.ime.diagnostics().pending
  assert(request.origin == 'url' and request.target == 'en')
end
print('PASS macOS 13+ Rime startup, eventtap and edge, no legacy hotkeys')
