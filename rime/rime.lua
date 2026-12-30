-- 鼠须管 1.1.2 的 CLI 不能读写 ascii_mode。Hammerspoon 投递目标模式，
-- 本处理器在 ascii_composer 前应用，回报真实状态。文件只含 en / zh。
local base = rime_api.get_user_data_dir() .. '/.hs-ime'
local request, state = base .. '.request', base .. '.state'
local mode, active = 'en', nil
local initialized = false

local function publish(value)
  local f = io.open(state .. '.tmp', 'w')
  if not f then return end
  local ok = f:write(value)
  if f:close() and ok then os.rename(state .. '.tmp', state) end
end

local function report(ctx)
  mode = ctx:get_option('ascii_mode') and 'en' or 'zh'
  publish(mode)
end

-- 多个输入上下文共用一个模式。忽略新建后台会话时的默认值初始化。
hs_ime = {}

function hs_ime.init(env)
  if not initialized then
    initialized = true
    os.remove(request .. '.processing')
    publish(mode)
  end
  env.watch = env.engine.context.option_update_notifier:connect(function(ctx, name)
    if active == env and name == 'ascii_mode' then report(ctx) end
  end)
end

function hs_ime.fini(env)
  env.watch:disconnect()
  if active == env then active = nil end
end

local function takeRequest()
  -- 无请求时只检查文件是否存在。先移走再读，避免删除并发提交的新请求。
  local f = io.open(request, 'r')
  if not f then return end
  f:close()
  local path = request .. '.processing'
  if not os.rename(request, path) then return end
  f = io.open(path, 'r')
  if not f then return end
  local value = f:read(8)
  f:close()
  if value == 'en' or value == 'zh' then return value end
  os.remove(path)
end

function hs_ime.func(_, env)
  local ctx = env.engine.context
  local target = takeRequest()
  local english = (target or mode) == 'en'
  local changed = ctx:get_option('ascii_mode') ~= english
  if changed then
    -- 与鼠须管切换输入源时一致，保留尚未选词的原始拼音。
    if english and ctx:is_composing() then
      env.engine:commit_text(ctx.input)
      ctx:clear()
    end
    active = nil
    ctx:set_option('ascii_mode', english)
  end
  if target or changed or active ~= env then report(ctx) end
  active = env
  if target then os.remove(request .. '.processing') end
  return 2 -- kNoop，当前按键继续按新模式处理
end
