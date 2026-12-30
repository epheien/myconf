-- Karabiner 在单按 ⌘ 松开后才发 F18/F19。两个键专用于切换，忽略 Fn 标志。
local K = {}

function K.start(ime)
  local event = hs.eventtap.event
  local down, up = event.types.keyDown, event.types.keyUp
  local autorepeat = event.properties.keyboardEventAutorepeat
  local signals = {
    [hs.keycodes.map.f18] = 'F18',
    [hs.keycodes.map.f19] = 'F19',
  }

  return hs.eventtap.new({ down, up }, function(e)
    local signal = signals[e:getKeyCode()]
    if not signal then return false end

    -- 重复和释放也要拦截。切换失败时同样不能把功能键放行给前台。
    if e:getType() == down and e:getProperty(autorepeat) == 0 then
      local ok, err = pcall(ime.pressKey, signal)
      if not ok then print('[squirrel] ' .. signal .. ' ' .. tostring(err)) end
    end
    return true
  end):start()
end

return K
