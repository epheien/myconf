-- 指令只交给当前输入会话，所有会话共用一个中英文模式。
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

-- 在真正切换模式时同步所有已创建的会话。新会话初始化时直接继承，
-- 切换焦点、读模式和首个字符都不设置 ascii_mode。
local contexts = {}
local activeSession, sharedMode, revision = nil, 'en', 0

local function sync(ctx)
  if mode(ctx) ~= sharedMode then ctx:set_option('ascii_mode', sharedMode == 'en') end
end

local function publishMode()
  revision = revision + 1
  publish('.mode', { revision, activeSession, sharedMode })
end

local function enterSession(env)
  if activeSession == env.session then return end
  activeSession = env.session
  publishMode()
end

hs_ime = {}

function hs_ime.init(env)
  nextSession = nextSession + 1
  local session = tostring(nextSession)
  local ctx = env.engine.context
  env.session = session
  sync(ctx)
  contexts[session] = ctx
  env.modeObserver = ctx.option_update_notifier:connect(function(context, option)
    if option ~= 'ascii_mode' then return end
    local value = mode(context)
    if value == sharedMode then return end
    -- 后台会话自身的变化不能覆盖前台的选择。
    if session ~= activeSession then return sync(context) end
    sharedMode = value
    for id, other in pairs(contexts) do
      if id ~= session then sync(other) end
    end
    publishMode()
  end)
end

function hs_ime.fini(env)
  contexts[env.session] = nil
  env.modeObserver:disconnect()
  if activeSession == env.session then
    activeSession = nil
    os.remove(base .. '.mode')
  end
end

local function handleRequest(key, env, id, op, session)
  -- 应用可能转发两次、或只转发松开事件。同一请求最多处理一次。
  env.consumeRelease = not key:release()
  if env.lastId == id then return 1 end
  env.lastId = id

  local ctx = env.engine.context
  -- 手动功能键和初读针对收到事件的会话，自动化的设置与回读必须匹配会话号。
  local direct = targets[op]
  local target = direct or op
  local current = session == '0' and (op == 'get' or direct)
  if not current and session ~= env.session then
    local value = mode(ctx)
    reply(id, env.session, value, value, 'session_changed')
    return 1
  end

  enterSession(env)
  local before = mode(ctx)
  if op == 'get' or target == before then
    reply(id, env.session, before, before, 'ok')
  else
    -- 与实际收到 F18/F19 共用原生绑定，不依赖 Shift 或 Control。
    env.engine:process_key(KeyEvent(target == 'en' and 'F18' or 'F19'))
    local after = mode(ctx)
    reply(id, env.session, before, after, after == target and 'ok' or 'mismatch')
  end
  return 1
end

function hs_ime.func(key, env)
  if key.keycode == wakeKey then
    local id, op, session = readRequest()
    if id then return handleRequest(key, env, id, op, session) end
    local consumed = key:release() and env.consumeRelease
    env.consumeRelease = nil
    if consumed then return 1 end
  end
  enterSession(env)
  return 2
end
