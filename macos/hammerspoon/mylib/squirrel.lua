-- 与 ~/Library/Rime/rime.lua 配对。macOS 输入源和 Rime 的 ascii_mode 是两层状态。
local M = {}
local source = 'im.rime.inputmethod.Squirrel.Hans'
local base = os.getenv('HOME') .. '/Library/Rime/.hs-ime'
local request, state = base .. '.request', base .. '.state'

local function readMode(path)
  local f = io.open(path, 'r')
  if not f then return end
  local value = f:read(8)
  f:close()
  if value == 'en' or value == 'zh' then return value end
end

-- 在 Rime 处理下一个按键之前，第三个返回值是待应用的目标。
function M.getIM()
  if hs.keycodes.currentSourceID() ~= source then return nil, 'inactive' end
  local target = readMode(request) or readMode(request .. '.processing')
  if target then return nil, 'pending', target end
  local mode = readMode(state)
  if not mode then return nil, 'unknown' end
  return mode, 'confirmed'
end

function M.describe()
  local mode, status, target = M.getIM()
  local label = { en = '英文', zh = '中文' }
  if mode then return '鼠须管 · ' .. label[mode] end
  if status == 'pending' then return '鼠须管 · 待切换为' .. label[target] end
  if status == 'inactive' then return hs.keycodes.currentSourceID() or '未知输入源' end
  return '鼠须管 · 等待输入'
end

function M.ensureSource()
  if hs.keycodes.currentSourceID() == source then return true end
  if hs.eventtap.isSecureInputEnabled() then return false end
  return hs.keycodes.currentSourceID(source)
end

-- 所有入口都只提交目标模式，避免向前台程序注入按键。
local function setMode(mode)
  if not M.ensureSource() then return false, 'inactive' end
  if M.getIM() == mode then return true end
  local tmp = request .. '.tmp'
  local f, err = io.open(tmp, 'w')
  if not f then return false, err end
  local ok, why = f:write(mode)
  local closed, closeErr = f:close()
  if not (ok and closed) then return false, why or closeErr end
  local sent, reason = os.rename(tmp, request)
  if not sent then return false, reason end
  return true
end

function M.toEnIM() return setMode('en') end
function M.toZhIM() return setMode('zh') end

function M.onActivate(english)
  if english then return M.toEnIM() end
  return M.ensureSource()
end

return M
