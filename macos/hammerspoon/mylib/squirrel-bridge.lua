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

-- 只监听原子替换的状态文件，避免请求和回执等无关写入延迟通知。
local state = base .. '.mode'
function B.watchMode(changed)
  return hs.pathwatcher.new(state, function() changed() end):start()
end

function B.modeSnapshot()
  local line = read(state)
  local session, mode = (line or ''):match('^%d+ (%d+) (%a+)$')
  if session == '0' or (mode ~= 'en' and mode ~= 'zh') then return end
  return line, mode, session
end

function B.send(app, op, session)
  -- 初读和两个专用功能键可直接作用于当前输入会话，设置和回读必须指定会话。
  local initial = op == 'get' or op == 'activate' or op == 'F18' or op == 'F19'
  if not initial and (not session or session == '0') then
    return nil, 'missing_session'
  end
  local id = string.format('%.0f', hs.timer.absoluteTime())
  local key = hs.keycodes.map.rightcmd
  if not key then return nil, 'missing_key' end
  local f = io.open(request .. '.tmp', 'w')
  if not f then return nil, 'open_failed' end
  local ok = f:write(table.concat({ id, os.time(), op, session or '0' }, ' '))
  if not f:close() or not ok or not os.rename(request .. '.tmp', request) then
    os.remove(request .. '.tmp')
    return nil, 'write_failed'
  end
  -- 两参数构造保留 flagsChanged。显式设置标记，不继承实体按键的修饰键。
  -- 仅向目标应用投递右 Command，不经过 Karabiner 的实体键映射。
  hs.eventtap.event.newKeyEvent(key, true):setFlags({ cmd = true }):post(app)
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
