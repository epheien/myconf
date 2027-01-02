---@diagnostic disable: unused-local

-- 只加载当前系统使用的输入法模块。
local backend = hs.host.operatingSystemVersion().major <= 12 and 'mylib/ime-legacy' or 'mylib/squirrel'
local ime = require(backend)
local M = { ime = ime, getIM = ime.getIM, toEnIM = ime.toEnIM, toZhIM = ime.toZhIM }

-- NOTE: hs.hotkey.bind() 的参数需要仔细看文档
--  - 如果 (mods, key, func), 那么 pressedfn, releasefn, repeatfn 都是 func, 可能会出现奇怪的问题
--  - 如果 (mods, key, nil, func), 那么 releasefn 为 func, 另外2个是 nil

-- ctrl+cmd+i 显示当前窗口的信息
hs.hotkey.bind({ 'cmd', 'ctrl' }, 'i', nil, function()
  local win = hs.window.focusedWindow()
  if not win then return end
  local appName = win:application():name()
  local bundleID = win:application():bundleID()
  local f = win:frame()
  local seconds = 5
  local screen = hs.screen.mainScreen()
  hs.alert.show(string.format('%s (%s)', appName, bundleID), {}, screen, seconds)
  hs.alert.show(
    string.format('%s [%s, %s, %s, %s]', win:title(), f.x, f.y, f.w, f.h),
    {},
    screen,
    seconds
  )
  -- 等触发查询的修饰键释放，避免干扰输入法探测。
  local deadline = hs.timer.absoluteTime() + 1000000000
  hs.timer.waitUntil(function()
    if hs.timer.absoluteTime() >= deadline then return true end
    local flags = hs.eventtap.checkKeyboardModifiers()
    return not flags.ctrl and not flags.cmd
  end, function()
    if hs.window.focusedWindow() == win then hs.alert.show(ime.describe(), {}, screen, seconds) end
  end, 0.05)
end)

M.keyBinds = {}
local function initKeyBinds()
  local function keyCode(key, modifiers)
    return function()
      hs.eventtap.event.newKeyEvent(modifiers or {}, string.lower(key), true):post()
      hs.timer.usleep(1000)
      hs.eventtap.event.newKeyEvent(modifiers or {}, string.lower(key), false):post()
    end
  end
  -- vim
  M.keyBinds['h'] = hs.hotkey.new({ 'ctrl' }, 'h', keyCode('left'), nil, keyCode('left'))
  M.keyBinds['j'] = hs.hotkey.new({ 'ctrl' }, 'j', keyCode('down'), nil, keyCode('down'))
  M.keyBinds['k'] = hs.hotkey.new({ 'ctrl' }, 'k', keyCode('up'), nil, keyCode('up'))
  M.keyBinds['l'] = hs.hotkey.new({ 'ctrl' }, 'l', keyCode('right'), nil, keyCode('right'))

  -- emacs
  M.keyBinds['b'] = hs.hotkey.new({ 'ctrl' }, 'b', keyCode('left'), nil, keyCode('left'))
  M.keyBinds['n'] = hs.hotkey.new({ 'ctrl' }, 'n', keyCode('down'), nil, keyCode('down'))
  M.keyBinds['p'] = hs.hotkey.new({ 'ctrl' }, 'p', keyCode('up'), nil, keyCode('up'))
  M.keyBinds['f'] = hs.hotkey.new({ 'ctrl' }, 'f', keyCode('right'), nil, keyCode('right'))

  --M.keyBinds['a'] = hs.hotkey.new({'ctrl'}, 'a', keyCode('home'), nil, keyCode('home'))
  --M.keyBinds['e'] = hs.hotkey.new({'ctrl'}, 'e', keyCode('end'),   nil, keyCode('end'))
  M.keyBinds['w'] =
    hs.hotkey.new({ 'ctrl' }, 'w', keyCode('delete', { 'alt' }), nil, keyCode('delete', { 'alt' }))
  M.keyBinds['u'] =
    hs.hotkey.new({ 'ctrl' }, 'u', keyCode('delete', { 'cmd' }), nil, keyCode('delete', { 'cmd' }))
end

local function enableKeyBind()
  for _, val in pairs(M.keyBinds) do
    val:enable()
  end
end

local function disableKeyBind()
  for _, val in pairs(M.keyBinds) do
    val:disable()
  end
end

local keyBindExcludeApps = {
  '终端',
  'MacVim',
  'iTerm2',
  'iTerm',
  'Terminal',
  'Parallels Desktop',
  'VMware Fusion',
  'gonvim',
  'VimR',
  'Royal TSX',
  'Neovim',
  'TeamViewer',
  '屏幕共享',
  'Emacs',
  'Code', -- vscode
  'Oni',
  'goneovim',
  'kitty',
  'Alacritty',
  'Ghostty',
  'Neovide',
  'NoMachine',
  'WezTerm',
  'UTM',
  'Moonlight',
  'Remote Desktop Manager',
  'aSPICE Pro',
  'Herdr',
  'HC TUI',
}

M.keyBindExcludeAppsDict = {}
for _, app in pairs(keyBindExcludeApps) do
  M.keyBindExcludeAppsDict[app] = true
end

local function onActivate(appName, startup)
  local english = M.keyBindExcludeAppsDict[appName]
  if english then
    disableKeyBind()
  else
    enableKeyBind()
  end
  ime.onActivate(english, startup)
end

-- 仅打印 warning 以上的 hotkey 日志
hs.hotkey.setLogLevel(2)
initKeyBinds()
M.imeKeys, M.imeEdge = ime.start()
M.keyBindsWatcher = hs.application.watcher.new(function(name, event)
  if event == hs.application.watcher.activated then onActivate(name) end
end):start()
local front = hs.application.frontmostApplication()
onActivate(front and front:name(), true)

-- BUG: Hammerspoon 1.0.0 原样传递 URL 主机名。1.1.0 和 1.1.1 的原生层将其转成小写，
-- 但 hs.urlevent.bind 仍按原名注册，导致收到的 toenim 匹配不到 toEnIM。
-- NOTE: 上游 23e387e（Hammerspoon/hammerspoon#3837）在 Lua 层注册和分发时都将事件名转成小写。
-- 1.1.1 未包含该修复，1.x 仓库已归档，可能不会再发布修复版。请保留原名和小写名两种绑定。
-- 在已修复的版本中，两次绑定会写入同一个回调表项，不会重复触发。
local function bindURL(name, callback)
  hs.urlevent.bind(name, callback)
  hs.urlevent.bind(name:lower(), callback)
end

bindURL('toEnIM', function() M.toEnIM(nil, 'url') end)
bindURL('toZhIM', function() M.toZhIM(nil, 'url') end)
bindURL('getIM', function() hs.alert.show(ime.describe()) end)
bindURL('imeDebug', function()
  print(ime.report())
  hs.openConsole()
end)

local function resizeWindow(op, width, height)
  local win = hs.window.focusedWindow()
  local f = win:frame()

  if width ~= nil and width > 0 then
    if op == 'add' then
      f.w = f.w + width
    elseif op == 'sub' then
      f.w = f.w - width
    else
      f.w = width
    end
  end
  if height ~= nil and height > 0 then
    if op == 'add' then
      f.h = f.h + height
    elseif op == 'sub' then
      f.h = f.h - height
    else
      f.h = height
    end
  end
  win:setFrame(f)
end

bindURL('resizeWindow', function(_, params)
  local width = 0
  local height = 0
  local op = params['op']
  if params['width'] ~= nil then
    width = tonumber(params['width'])
  end
  if params['height'] ~= nil then
    height = tonumber(params['height'])
  end
  resizeWindow(op, width, height)
end)

hs.hotkey.bind({ 'cmd', 'alt', 'ctrl' }, 'R', nil, function() hs.reload() end)

local function openNewWindow(appName)
  local app = hs.application.find(appName, true, true)

  -- 如果应用未运行，先启动
  if not app then
    hs.application.launchOrFocus(appName)
  else
    app:activate()
    --hs.timer.usleep(100000)
    -- 尝试使用快捷键
    hs.eventtap.keyStroke({ 'cmd' }, 'n')
  end
end

-- 导出 openNewWindow
bindURL('openNewWindow', function(_, params)
  if params.app then
    openNewWindow(params.app)
  end
end)

-- @ 支持 ssh 环境下的 nvim 通过 osc52 剪切板触发切换输入法
M.lastClipboardContent = ''
M.pasteboardWatcher = hs.pasteboard.watcher
  .new(function(str)
    --print('clipboard changed: ', string.format('"%s"', str))
    if str == 'toEnIM()' then
      M.toEnIM(nil, 'osc52')
      -- 恢复为之前的内容; 会再次进入这个函数
      hs.pasteboard.setContents(M.lastClipboardContent)
      return
    end
    M.lastClipboardContent = str
  end)
  :start()

M.modules = {}
require('mylib/window-manager').setup()
M.modules['sidebar-fixer'] = require('mylib/sidebar-fixer')
-- NOTE: 处理还是不完美, 很多不能处理的情况
-- 由于影响了点击最小化以及快捷键最小化的操作体验, 所以暂时搁置
--M.modules['window-fixer'] = require('mylib/window-fixer')
--M.modules['window-auto-switcher'] = require('mylib/window-auto-switcher')

-- 保持住这个脚本的对象避免被垃圾回收
MyConf = M

hs.alert.show('Config of Hammerspoon loaded')

-- vim:set sts=2 sw=2 et:
