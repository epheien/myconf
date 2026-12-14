-- +terminal 和 -c term 早于 VeryLazy 执行，等到 TermOpen 再设置 shell 就晚了。
local event = 'VeryLazy'
for i, arg in ipairs(vim.v.argv) do
  local cmd = arg:match('^%+(.+)') or arg:match('^%-c(.+)') or (vim.v.argv[i - 1] == '-c' and arg)
  if cmd and vim.fn.fullcommand(cmd) == 'terminal' then
    event = 'BufWinEnter'
    break
  end
end

local repo = 'epheien/neokitty'
return {
  repo,
  branch = 'main',
  event = event,
  cmd = 'Neokitty',
  cond = function()
    if vim.env.NVIM or vim.fn.has('gui_running') == 1 or #vim.api.nvim_list_uis() ~= 1 then
      return false
    end
    -- tmux、Herdr 和 SSH 可能隐藏外层终端，只排除明确不支持图像的终端。
    local term = (vim.env.TERM or ''):lower()
    local program = (vim.env.TERM_PROGRAM or ''):lower()
    return term ~= 'dumb' and term ~= 'linux' and program ~= 'apple_terminal'
  end,
  opts = function(plugin)
    -- 占位符用 RGB 编码图片 ID，SSH 不一定会转发 COLORTERM。
    if require('neokitty.render').placeholders() then
      vim.o.termguicolors = true
      vim.env.COLORTERM = 'truecolor'
    end
    require('neokitty.install').repo = repo
    -- 共享下载的 shim，每个 Nvim 实例独立保存 shell 脚本中的字符尺寸。
    local wrapper_dir = vim.fn.tempname()
    require('neokitty.shell').wrapper_dir = function() return wrapper_dir end
    return {
      auto_download = true,
      bin_dir = plugin.dir .. '/bin',
      override_all_terminals = true,
      transfer = 'inline',
      cache_dir = vim.fn.tempname(),
    }
  end,
}
