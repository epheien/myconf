-- cd vim && nvim --headless -u NONE -i NONE -n -l tests/herdr_codex_spec.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
local reports = {}
local fail = 0
local old_system = vim.system
vim.system = function(argv, opts, callback)
  assert(opts.timeout > 0)
  table.insert(reports, argv)
  callback({ code = fail > 0 and 1 or 0 })
  fail = math.max(0, fail - 1)
end

vim.env.HC_TERMINAL_ID = nil
vim.env.HERDR_ENV = '1'
vim.env.HERDR_BIN_PATH = '/mock/herdr'
vim.env.HERDR_PANE_ID = 'w2:p3'
vim.env.HERDR_SOCKET_PATH = ''
local function load_module() dofile('lua/config/herdr.lua') end
load_module()
assert(vim.fn.exists('#HerdrAgent') == 0)
vim.env.HERDR_SOCKET_PATH = '/mock/socket'
load_module()

local function event(name, buf, body)
  vim.api.nvim_exec_autocmds(name, {
    group = 'HerdrAgent',
    buffer = buf,
    data = body and { sequence = '\027]7501;' .. body },
  })
end

local function terminal()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_call(
    buf,
    function() assert(vim.fn.jobstart({ '/bin/sh', '-c', 'read -r line' }, { term = true }) > 0) end
  )
  return buf
end

local function expect(expected)
  vim.wait(20)
  local actual = {}
  for _, cmd in ipairs(reports) do
    local state = cmd[12] or 'release'
    local wanted = {
      '/mock/herdr',
      'pane',
      state == 'release' and 'release-agent' or 'report-agent',
      'w2:p3',
      '--source',
      'custom:nvim-codex:' .. vim.fn.getpid(),
      '--agent',
      'nvim-codex',
      '--seq',
      cmd[10],
    }
    if state ~= 'release' then
      vim.list_extend(wanted, { '--state', state })
    end
    assert(vim.deep_equal(cmd, wanted), vim.inspect(cmd))
    assert(tonumber(cmd[10]))
    table.insert(actual, state)
  end
  assert(vim.deep_equal(actual, expected), vim.inspect({ expected = expected, actual = actual }))
  reports = {}
end

local a, b = terminal(), terminal()
event('TermRequest', a, 'state=working:app=pi')
event('TermRequest', a, 'state=working:app=other')
event('TermRequest', a, 'state=working:app=codex:extra=untrusted')
event('TermRequest', b, 'state=clear')
expect({})
event('TermRequest', a, 'state=idle:app=codex')
event('TermRequest', a, 'state=idle:app=codex')
expect({ 'idle' })
event('TermRequest', a, 'state=working:app=codex')
event('TermRequest', b, 'state=idle:app=codex')
expect({ 'working' })
-- A 短暂空闲时，B 退出触发的重新汇总也不能提前上报完成。
event('TermRequest', a, 'state=idle:app=codex')
event('TermRequest', b, 'state=clear')
expect({})
event('TermRequest', a, 'state=working:app=codex')
vim.wait(180)
expect({})
event('TermRequest', a, 'state=idle:app=codex')
event('TermRequest', a, 'state=idle:app=codex')
expect({})
assert(vim.wait(500, function() return #reports > 0 end))
expect({ 'idle' })
event('TermRequest', a, 'state=working:app=codex')
expect({ 'working' })
for _, kind in ipairs({ 'permission', 'question', 'auth' }) do
  event('TermRequest', b, 'state=blocked:app=codex:kind=' .. kind)
  expect({ 'blocked' })
  event('TermRequest', b, 'state=clear')
  expect({ 'working' })
end
event('TermRequest', a, 'state=done:app=codex')
event('TermRequest', a, 'state=idle:app=codex')
expect({ 'idle' })
event('TermRequest', a, 'state=clear')
vim.api.nvim_chan_send(vim.b[a].terminal_job_id, '\r')
assert(
  vim.wait(
    500,
    function() return vim.api.nvim_get_chan_info(vim.b[a].terminal_job_id).pty == '' end
  )
)
event('TermRequest', a, 'state=working:app=codex')
expect({ 'release' })

-- 首次上报尚未返回时，短任务也应有 working → idle 的完整转换。
event('TermRequest', b, 'state=idle:app=codex')
event('TermRequest', b, 'state=working:app=codex')
event('TermRequest', b, 'state=done:app=codex')
expect({ 'idle', 'working', 'idle' })

fail = 2
event('TermRequest', b, 'state=working:app=codex')
vim.wait(20)
assert(vim.deep_equal(reports[1], reports[2]))
expect({ 'working', 'working' })
event('TermRequest', b, 'state=working:app=codex')
event('TermRequest', b, 'state=error:app=codex')
expect({ 'working', 'idle' })
event('TermRequest', b, 'state=working:app=codex')
expect({ 'working' })
event('TermRequest', b, 'state=idle:app=codex')
-- 插件在非嵌套回调中删除缓冲区时，TermClose 和 BufWipeout 都可能被跳过。
vim.api.nvim_create_autocmd('User', {
  pattern = 'WipeTerminal',
  callback = function() vim.api.nvim_buf_delete(b, { force = true }) end,
})
vim.api.nvim_exec_autocmds('User', { pattern = 'WipeTerminal' })
vim.wait(180)
expect({ 'release' })

-- 真实 PTY 验证事件格式与异常退出时的清理，无需安装 Codex 或连接 Herdr。
local job = vim.fn.jobstart({
  '/bin/sh',
  '-c',
  [[printf '\033]7501;state=working:app=codex\033\\'; read -r line]],
}, { term = true })
assert(job > 0)
assert(vim.wait(1000, function() return #reports > 0 end))
expect({ 'working' })
vim.api.nvim_chan_send(job, '\r')
assert(vim.wait(1000, function() return #reports > 0 end))
expect({ 'release' })

local c = terminal()
event('TermRequest', c, 'state=working:app=codex')
event('TermRequest', c, 'state=blocked:app=codex:kind=permission')
event('VimLeavePre', c)
expect({ 'working', 'release' })
vim.system = old_system
