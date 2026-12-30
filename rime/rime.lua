-- Rime 端只处理当前输入上下文。没有指令时，所有按键（包括左右 Shift）原样放行。
local base = rime_api.get_user_data_dir() .. '/.hs-ime'
local wakeKey = 0xffec -- Super_R，只唤起当前会话，实际模式由 key_binder 控制
local targets = { F18 = 'en', F19 = 'zh' }
local nextSession = 0

local function readRequest()
  local file = io.open(base .. '.request', 'r')
  if not file then return end
  local line = file:read(128)
  file:close()
  if not line then return end
  local id, timestamp, op, session = line:match('^(%d+) (%d+) (%w+) (%d+)$')
  if not id or math.abs(os.time() - tonumber(timestamp)) > 1 then return end
  if op ~= 'get' and op ~= 'en' and op ~= 'zh' and not targets[op] then return end
  return id, op, session
end

local function publish(suffix, fields)
  local path, tmp = base .. suffix, base .. suffix .. '.tmp'
  local file = io.open(tmp, 'w')
  if not file then return end
  local ok = file:write(table.concat(fields, ' '))
  if not file:close() or not ok or not os.rename(tmp, path) then os.remove(tmp) end
end

local function reply(id, session, before, after, status)
  publish('.reply', { id, session, before, after, status })
end

local function mode(ctx)
  return ctx:get_option('ascii_mode') and 'en' or 'zh'
end

-- 只在会话或实际中英模式变化时通知色条。普通按键不读写状态文件。
local activeSession, lastMode, revision = nil, nil, 0
local function notify(session, ctx)
  local value = mode(ctx)
  if activeSession == session and lastMode == value then return end
  activeSession, lastMode = session, value
  revision = revision + 1
  publish('.mode', { revision, session, value })
end

hs_ime = {}

function hs_ime.init(env)
  nextSession = nextSession + 1
  local session = tostring(nextSession)
  env.session = session
  env.modeObserver = env.engine.context.option_update_notifier:connect(function(ctx, option)
    if option == 'ascii_mode' and activeSession == session then notify(session, ctx) end
  end)
end

function hs_ime.fini(env)
  env.modeObserver:disconnect()
  if activeSession == env.session then
    activeSession = nil
    os.remove(base .. '.mode')
  end
end

function hs_ime.func(key, env)
  if activeSession ~= env.session then
    notify(env.session, env.engine.context)
  end
  if key.keycode ~= wakeKey then return 2 end
  local id, op, session = readRequest()
  if not id then
    local consumed = key:release() and env.consumeRelease
    env.consumeRelease = nil
    return consumed and 1 or 2
  end

  -- 应用可能转发两次、或只转发松开事件。同一请求最多处理一次。
  env.consumeRelease = not key:release()
  if env.lastId == id then return 1 end
  env.lastId = id

  local ctx = env.engine.context
  local before = mode(ctx)
  -- 手动功能键和初读针对收到事件的会话，自动化的设置与回读必须匹配会话号。
  local direct = targets[op]
  local target = direct or op
  local current = session == '0' and (op == 'get' or direct)
  if not current and session ~= env.session then
    reply(id, env.session, before, before, 'session_changed')
  elseif op == 'get' or target == before then
    reply(id, env.session, before, before, 'ok')
  else
    -- 与实际收到 F18/F19 共用原生绑定，不依赖 Shift 或 Control。
    env.engine:process_key(KeyEvent(target == 'en' and 'F18' or 'F19'))
    local after = mode(ctx)
    reply(id, env.session, before, after, after == target and 'ok' or 'mismatch')
  end
  return 1
end
