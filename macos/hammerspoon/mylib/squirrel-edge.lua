-- 鼠须管处于中文模式时，在每块屏幕顶边显示一条可穿透鼠标的色条。
local bridge = require('mylib/squirrel-bridge')
local Edge = {}
local height = 5
local color = { red = 254 / 255, green = 0, blue = 0, alpha = 0.4 }

local function observeFocus(app, reset)
  local observer = hs.axuielement.observer.new(app:pid())
  local element = hs.axuielement.applicationElement(app)
  observer:callback(reset)
  for _, event in ipairs({ 'AXFocusedWindowChanged', 'AXFocusedUIElementChanged' }) do
    pcall(observer.addWatcher, observer, element, event)
  end
  return observer:start()
end

function Edge.start(ime)
  local self, bars = {}, {}
  local mode, session, focusToken
  local locked, asleep = false, false

  local function rebuild()
    for _, bar in ipairs(bars) do bar:delete() end
    bars = {}
    for _, screen in ipairs(hs.screen.allScreens()) do
      local frame = screen:fullFrame()
      local bar = hs.canvas.new({ x = frame.x, y = frame.y, w = frame.w, h = height })
      bar:level('overlay'):behavior({ 'canJoinAllSpaces', 'fullScreenAuxiliary', 'ignoresCycle', 'stationary' })
      bar:clickActivating(false)
      bar[1] = { type = 'rectangle', action = 'fill', fillColor = color }
      table.insert(bars, bar)
      if mode == 'zh' then bar:show() end
    end
  end

  local function show(value, id)
    if locked or asleep or not ime.isActive() then value, id = nil, nil end
    session = id
    if value == mode then return end
    mode = value
    for _, bar in ipairs(bars) do
      if mode == 'zh' then bar:show() else bar:hide() end
    end
  end

  -- 回执可能晚于 Shift 或新会话的通知。只与获得焦点时的快照比较，
  -- 这样即便文件通知已经处理过，新状态仍然优先于在途的旧回执。
  local function update(value, id)
    local token, actual, latest = bridge.modeSnapshot()
    if id then self.refresh:stop() end
    if token and token ~= focusToken then
      show(actual, latest)
    elseif id then
      show(value, id)
    elseif not token then
      -- 旧输入会话销毁时文件会消失，全局模式仍然有效。
      show(mode, nil)
    end
  end

  -- 切换焦点只使会话号失效。保持已确认的全局模式，等新会话同步。
  self.refresh = hs.timer.delayed.new(0.12, function()
    if not locked and not asleep and ime.refreshMode() == false then self.refresh:start() end
  end)
  local function reset()
    ime.invalidateFocus()
    focusToken = bridge.modeSnapshot()
    show(mode, nil)
    if locked or asleep then self.refresh:stop() else self.refresh:start() end
  end

  function self.focusChanged()
    reset()
    if self.focus then self.focus:stop(); self.focus = nil end
    local app = hs.application.frontmostApplication()
    if not app then return end
    -- 不支持辅助功能通知的应用仍能接收 Rime 的会话变化。
    local ok, observer = pcall(observeFocus, app, reset)
    if ok then self.focus = observer end
  end

  rebuild()
  self.screens = hs.screen.watcher.new(rebuild):start()
  ime.onMode(update)
  self.changes = bridge.watchMode(update)
  hs.keycodes.inputSourceChanged(reset)
  local power = hs.caffeinate.watcher
  self.power = power.new(function(event)
    -- 屏幕唤醒后仍可能停在锁屏界面。
    if event == power.screensDidLock then locked = true
    elseif event == power.screensDidUnlock then locked = false
    elseif event == power.screensDidSleep then asleep = true
    elseif event == power.screensDidWake then asleep = false
    else return end
    reset()
  end):start()

  function self.status()
    return { mode = mode, session = session, screens = mode == 'zh' and #bars or 0 }
  end
  return self
end

return Edge
