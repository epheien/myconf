-- Rime 端只处理当前输入上下文。没有指令时，所有按键（包括左右 Shift）原样放行。
local base = rime_api.get_user_data_dir() .. '/.hs-ime'
local control, shift = 0xffe4, 0xffe1 -- Control_R / Shift_L
local nextSession = 0

local function readRequest(code)
  local file = io.open(base .. '.request', 'r')
  if not file then return end
  local line = file:read(128)
  file:close()
  if not line then return end
  local id, timestamp, op, session = line:match('^(%d+) (%d+) (%a+) (%d+)$')
  if not id or math.abs(os.time() - tonumber(timestamp)) > 1 then return end
  if code == control and op ~= 'get' then return end
  if code == shift and op ~= 'en' and op ~= 'zh' then return end
  return id, op, session
end

local function reply(id, session, before, after, status)
  local tmp = base .. '.reply.tmp'
  local file = io.open(tmp, 'w')
  if not file then return end
  local ok = file:write(table.concat({ id, session, before, after, status }, ' '))
  if file:close() and ok then os.rename(tmp, base .. '.reply') end
end

local function mode(ctx)
  return ctx:get_option('ascii_mode') and 'en' or 'zh'
end

hs_ime = {}

function hs_ime.init(env)
  nextSession = nextSession + 1
  env.session = tostring(nextSession)
  env.consumed = {}
  -- 只在本会话正等待左 Shift 时回报原生切换的结果。
  env.watch = env.engine.context.option_update_notifier:connect(function(ctx, name)
    local pending = env.pending
    if not pending or name ~= 'ascii_mode' then return end
    env.pending = nil
    if readRequest(shift) ~= pending.id then return end
    local after = mode(ctx)
    reply(pending.id, env.session, pending.before, after, after == pending.target and 'ok' or 'mismatch')
  end)
end

function hs_ime.fini(env)
  env.watch:disconnect()
end

function hs_ime.func(key, env)
  local code = key.keycode
  if code ~= control and code ~= shift then return 2 end
  if key:release() then
    if not env.consumed[code] then return 2 end
    env.consumed[code] = nil
    return 1
  end

  env.pending = nil
  env.consumed[code] = nil
  local id, op, session = readRequest(code)
  if not id then return 2 end
  local before = mode(env.engine.context)
  local initialRead = op == 'get' and session == '0'
  if not initialRead and session ~= env.session then
    reply(id, env.session, before, before, 'session_changed')
  elseif op == 'get' or op == before then
    reply(id, env.session, before, before, 'ok')
  else
    -- 让 ascii_composer 处理左 Shift 的按下和释放，保留 inline_ascii 组词行为。
    env.pending = { id = id, target = op, before = before }
    return 2
  end
  env.consumed[code] = true
  return 1
end
