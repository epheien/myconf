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
    local term, program = vim.env.TERM, vim.env.TERM_PROGRAM
    if vim.env.TMUX or vim.env.NVIM or #vim.api.nvim_list_uis() ~= 1 then
      return false
    end
    return term == 'xterm-kitty'
      or term == 'xterm-ghostty'
      or term == 'ghostty'
      or (term == 'xterm-256color' and (program == 'kitty' or program == 'ghostty'))
  end,
  opts = function(plugin)
    require('neokitty.install').repo = repo
    -- 共享下载的 shim，每个 Nvim 实例独立保存 shell 脚本中的字符尺寸。
    local wrapper_dir = vim.fn.tempname()
    require('neokitty.shell').wrapper_dir = function() return wrapper_dir end
    return {
      auto_download = true,
      bin_dir = plugin.dir .. '/bin',
      override_all_terminals = true,
      transfer = 'inline',
      placeholders = true,
      cache_dir = vim.fn.tempname(),
    }
  end,
}
