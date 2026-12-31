-- macOS 12 及以下。沿用旧配置的 ABC + 一个中文输入源，交给系统的 Caps Lock 规则切换。
local M = {}
local abc = 'com.apple.keylayout.ABC'
local lastTarget, lastTime
local repeatInterval = 1000000000 -- 纳秒

function M.getIM()
  local source = hs.keycodes.currentSourceID()
  if not source then return nil, 'unavailable' end
  return source == abc and 'en' or 'zh', 'confirmed'
end

local function switch(target, callback, direct)
  if hs.eventtap.isSecureInputEnabled() then return false, 'secure' end
  local current, status = M.getIM()
  if not current then return false, status end
  if current == target then
    if callback then callback(current, 'confirmed') end
    return true
  end

  -- 系统更新输入源有延迟。同方向一秒内去重，反向切换不必等待。
  local now = hs.timer.absoluteTime()
  if lastTarget == target and now - lastTime < repeatInterval then return false, 'throttled' end
  if direct then
    if not hs.keycodes.currentSourceID(abc) then return false, 'unavailable' end
  else
    hs.eventtap.event.newSystemKeyEvent('CAPS_LOCK', true):post()
    hs.timer.usleep(10000)
    hs.eventtap.event.newSystemKeyEvent('CAPS_LOCK', false):post()
  end
  lastTarget, lastTime = target, now

  -- 仅显式请求回执时回读一次，常用快捷键不启动定时器。
  if callback then
    hs.timer.doAfter(0.1, function()
      if lastTime ~= now then return callback(nil, 'superseded') end
      if M.getIM() == target then return callback(target, 'confirmed') end
      callback(nil, 'verify_failed')
    end)
  end
  return true
end

function M.toEnIM(callback) return switch('en', callback) end
function M.toZhIM(callback) return switch('zh', callback) end

function M.start()
  return {
    hs.hotkey.bind({}, hs.keycodes.map.f18, nil, M.toEnIM),
    hs.hotkey.bind({}, hs.keycodes.map.f19, nil, M.toZhIM),
  }
end

function M.onActivate(english, startup)
  -- 旧配置在应用激活时直接选 ABC，加载配置本身不更改输入源。
  if english and not startup then return switch('en', nil, true) end
  return true
end

function M.describe() return hs.keycodes.currentSourceID() or 'unavailable' end
function M.report() return 'legacy source ' .. M.describe() end

return M
