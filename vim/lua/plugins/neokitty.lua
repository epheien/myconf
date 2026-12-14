-- +terminal 和 -c term 早于 VeryLazy 执行，等到 TermOpen 再设置 shell 就晚了。
local event = 'VeryLazy'
for i, arg in ipairs(vim.v.argv) do
  local cmd = arg:match('^%+(.+)') or arg:match('^%-c(.+)') or (vim.v.argv[i - 1] == '-c' and arg)
  if cmd and vim.fn.fullcommand(cmd) == 'terminal' then
    event = 'BufWinEnter'
    break
  end
end

return {
  'epheien/neokitty',
  branch = 'main',
  build = 'make build',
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
    return {
      shim = plugin.dir .. '/bin/neokitty-shim',
      auto_download = false,
      override_all_terminals = true,
      transfer = 'inline',
      placeholders = true,
      -- 每个实例独立保存字符尺寸和图片缓存，退出时由 Nvim 清理。
      bin_dir = vim.fn.tempname(),
      cache_dir = vim.fn.tempname(),
    }
  end,
}
