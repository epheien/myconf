-- cd vim && nvim --headless -u NONE -i NONE -n -l tests/herdr_core_spec.lua
local function load_module() dofile('lua/config/herdr.lua') end
vim.env.HERDR_ENV = nil
vim.env.HC_TERMINAL_ID = ''
vim.env.PI_PROGRAM_STATUS = nil
load_module()
assert(vim.fn.exists('#HerdrAgent') == 0 and vim.env.PI_PROGRAM_STATUS == nil)

local output = {}
local send = vim.api.nvim_ui_send
vim.env.HC_TERMINAL_ID = 't7'
vim.api.nvim_ui_send = nil
load_module()
assert(vim.fn.exists('#HerdrAgent') == 0 and vim.env.PI_PROGRAM_STATUS == nil)
vim.api.nvim_ui_send = function(data) table.insert(output, data) end
vim.env.PI_PROGRAM_STATUS = '0'
load_module()
assert(vim.env.PI_PROGRAM_STATUS == '0')
vim.env.PI_PROGRAM_STATUS = nil
load_module()
assert(vim.env.PI_PROGRAM_STATUS == '1')

local prefix = '\027]7501;'
local function emit(buf, body)
  vim.api.nvim_exec_autocmds('TermRequest', {
    group = 'HerdrAgent',
    buffer = buf,
    data = { sequence = prefix .. body },
  })
end

local function expect(...)
  local expected = {}
  for _, payload in ipairs({ ... }) do
    table.insert(expected, prefix .. payload .. '\027\\')
  end
  assert(vim.deep_equal(expected, output), vim.inspect({ expected = expected, actual = output }))
  output = {}
end

-- 模拟插件在非嵌套回调内启动终端，此时 Neovim 不触发 TermOpen。
local pi = vim.api.nvim_get_current_buf()
vim.api.nvim_create_autocmd('User', {
  pattern = 'StartPi',
  callback = function()
    assert(vim.fn.jobstart({
      '/bin/sh',
      '-c',
      [[printf '\033]7501;state=idle:app=pi\033\\'; read -r line]],
    }, { term = true }) > 0)
  end,
})
vim.api.nvim_exec_autocmds('User', { pattern = 'StartPi' })
assert(vim.wait(1000, function() return #output > 0 end))
expect('state=idle:app=pi')

local codex = vim.api.nvim_create_buf(false, true)
emit(codex, 'state=working:app=codex')
emit(pi, '?')
emit(pi, 'state=working:app=other')
emit(pi, 'state=working:app=pi:id=child')
emit(pi, 'state=blocked:app=pi:kind=other')
emit(pi, 'state=working:app=pi:msg=YQ==:extra=bad')
emit(pi, 'state=idle:app=pi')
expect()
vim.api.nvim_buf_call(
  codex,
  function() assert(vim.fn.jobstart({ '/bin/sh', '-c', 'read -r line' }, { term = true }) > 0) end
)
emit(codex, 'state=working:app=codex')
emit(pi, 'state=blocked:app=pi:kind=question:msg=cHJpdmF0ZQ==')
emit(pi, 'state=blocked:app=pi:kind=question:msg=YQ==')
emit(pi, 'state=working:app=pi:msg=YWJj')
emit(pi, 'state=done:app=pi:msg=YWJj')
expect(
  'state=working:app=codex',
  'state=blocked:app=pi:kind=question',
  'state=working:app=pi',
  'state=working:app=codex'
)
emit(codex, 'state=idle:app=codex')
emit(codex, 'state=clear')
vim.wait(180)
expect('state=done:app=pi')
emit(pi, 'state=error:app=pi:msg=YQ==')
emit(pi, 'state=clear')
expect('state=error:app=pi', 'state=clear')
emit(codex, 'state=blocked:app=codex:kind=permission')
vim.api.nvim_chan_send(vim.b[codex].terminal_job_id, '\r')
assert(vim.wait(1000, function() return #output == 2 end))
emit(codex, 'state=working:app=codex')
expect('state=blocked:app=codex:kind=permission', 'state=clear')
emit(pi, 'state=working:app=pi')
vim.api.nvim_exec_autocmds('VimLeavePre', { group = 'HerdrAgent' })
-- 此时 PTY 仍在运行，迟到的请求不能重新注册已清理的 agent。
emit(pi, 'state=working:app=pi')
expect('state=working:app=pi', 'state=clear')
vim.api.nvim_ui_send = send
