-- 传输层。一次只允许一个在途请求，只有编号匹配的回执才有效。
local B = {}
local base = os.getenv('HOME') .. '/Library/Rime/.hs-ime'
local request, reply = base .. '.request', base .. '.reply'
local keys = { get = 'rightctrl', en = 'shift', zh = 'shift' }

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
  local key = hs.keycodes.map[keys[op]]
  if not key then return nil, 'missing_key' end
  local f = io.open(request .. '.tmp', 'w')
  if not f then return nil, 'open_failed' end
  local ok = f:write(table.concat({ id, os.time(), op, session or '0' }, ' '))
  if not f:close() or not ok or not os.rename(request .. '.tmp', request) then
    os.remove(request .. '.tmp')
    return nil, 'write_failed'
  end
  -- 只投递给指定应用，使用修饰键事件，不产生功能键转义序列。
  hs.eventtap.event.newKeyEvent(key, true):post(app)
  hs.eventtap.event.newKeyEvent(key, false):post(app)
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
