-- 传输层。一次只允许一个在途请求，只有编号匹配的回执才有效。
local B = {}
local base = os.getenv('HOME') .. '/Library/Rime/.hs-ime'
local request, reply = base .. '.request', base .. '.reply'

local function read(path)
  local f = io.open(path, 'r')
  if not f then return end
  local value = f:read(160)
  f:close()
  return value
end

function B.send(app, op, session)
  if op ~= 'get' and (not session or session == '0') then return nil, 'missing_session' end
  local id = string.format('%.0f', hs.timer.absoluteTime())
  local key = hs.keycodes.map.rightctrl
  if not key then return nil, 'missing_key' end
  local f = io.open(request .. '.tmp', 'w')
  if not f then return nil, 'open_failed' end
  local ok = f:write(table.concat({ id, os.time(), op, session or '0' }, ' '))
  if not f:close() or not ok or not os.rename(request .. '.tmp', request) then
    os.remove(request .. '.tmp')
    return nil, 'write_failed'
  end
  -- 两参数构造保留 flagsChanged。即使实体键已松开，合成事件仍可能继承 ⌘。
  -- 右 Control 仅唤起目标会话，应用收不到用于切换的 Shift。
  hs.eventtap.event.newKeyEvent(key, true):setFlags({ ctrl = true }):post(app)
  hs.eventtap.event.newKeyEvent(key, false):setFlags({}):post(app)
  return id
end

function B.receive(id)
  local line = read(reply)
  if not line then return end
  local token, session, before, mode, status = line:match('^(%d+) (%d+) (%a+) (%a+) ([%a_]+)$')
  if token ~= id then return end
  if session == '0' or (before ~= 'en' and before ~= 'zh') or (mode ~= 'en' and mode ~= 'zh') then
    return nil, 'invalid_reply'
  end
  return { id = token, session = session, before = before, mode = mode, status = status }
end

function B.clear(id)
  if not id then return end
  for _, path in ipairs({ request, reply }) do
    local line = read(path)
    if line and line:match('^(%d+) ') == id then os.remove(path) end
  end
end

return B
