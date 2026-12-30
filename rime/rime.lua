-- Rime 端只处理当前输入上下文。没有指令时，所有按键（包括左右 Shift）原样放行。
local base = rime_api.get_user_data_dir() .. '/.hs-ime'
local control = 0xffe4 -- Control_R
local nextSession = 0

local function readRequest()
  local file = io.open(base .. '.request', 'r')
  if not file then return end
  local line = file:read(128)
  file:close()
  if not line then return end
  local id, timestamp, op, session = line:match('^(%d+) (%d+) (%a+) (%d+)$')
  if not id or math.abs(os.time() - tonumber(timestamp)) > 1 then return end
  if op ~= 'get' and op ~= 'en' and op ~= 'zh' then return end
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
end

function hs_ime.func(key, env)
  if key.keycode ~= control then return 2 end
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
  local initialRead = op == 'get' and session == '0'
  if not initialRead and session ~= env.session then
    reply(id, env.session, before, before, 'session_changed')
  elseif op == 'get' or op == before then
    reply(id, env.session, before, before, 'ok')
  else
    -- 某些客户端漏掉修饰键释放。先用未绑定切换的左 Control 释放事件
    -- 清掉 ascii_composer 中的残留按下状态，避免它忽略随后的左 Shift。
    env.engine:process_key(KeyEvent('Release+Control_L'))
    -- 仅引擎内轻按一次左 Shift，保留 inline_ascii。
    env.engine:process_key(KeyEvent('Shift+Shift_L'))
    env.engine:process_key(KeyEvent('Release+Shift_L'))
    local after = mode(ctx)
    reply(id, env.session, before, after, after == op and 'ok' or 'mismatch')
  end
  return 1
end
