vim.api.nvim_create_user_command(
  'CursorBlinkEnable',
  function()
    vim.o.guicursor =
      'n-v-c:block,i-ci-ve:ver25,r-cr:hor20,o:hor50,a:blinkwait700-blinkoff400-blinkon250-Cursor/lCursor,sm:block-blinkwait175-blinkoff150-blinkon175'
  end,
  {}
)
vim.api.nvim_create_user_command(
  'CursorBlinkDisable',
  function()
    vim.o.guicursor =
      'n-v-c:block,i-ci-ve:ver25,r-cr:hor20,o:hor50,a:Cursor/lCursor,sm:block-blinkwait175-blinkoff150-blinkon175'
  end,
  {}
)
vim.api.nvim_create_user_command(
  'LogSetup',
  function() vim.call('myrc#LogSetup') end,
  { nargs = 0 }
)

vim.api.nvim_create_user_command('Title', function(args)
  vim.o.title = true
  vim.o.titlestring = args.args
  if vim.env.TMUX then
    vim.system({ 'tmux', 'rename-window', '--', vim.o.titlestring })
  end
end, { nargs = '+' })

vim.api.nvim_create_user_command('TabTitle', function(args)
  vim.t.title = args.args
  vim.cmd.redrawtabline()
end, { nargs = '+' })

vim.api.nvim_create_user_command(
  'Dict',
  function(args) vim.call('mydict#Search', args.args) end,
  { nargs = '+' }
)

vim.api.nvim_create_user_command(
  'EnableOSCYank',
  function() require('mylib.clipboard').enable_oscyank() end,
  { nargs = 0 }
)

vim.api.nvim_create_user_command(
  'DisableOSCYank',
  function() require('mylib.clipboard').disable_oscyank() end,
  { nargs = 0 }
)

vim.api.nvim_create_user_command('Terminal', function(args)
  vim.cmd.split()
  vim.cmd.terminal(args.args == '' and {} or args.args)
  vim.b.miniindentscope_disable = true -- disable mini.indentscope
end, { nargs = '*' })

-- 清理后置的多余的空白
vim.api.nvim_create_user_command(
  'CleanSpaces',
  function() vim.cmd([[silent! %s/\s\+$//g | noh | normal! ``]]) end,
  { nargs = 0 }
)

vim.api.nvim_create_user_command(
  'FixNullChars',
  function() vim.cmd([=[silent! %s/\%x00/\r/g]=]) end,
  { nargs = 0 }
)

vim.api.nvim_create_user_command(
  'CsFind',
  function(args) vim.call('myrc#CscopeFind', args.args) end,
  { nargs = '+', complete = 'file' }
)

vim.api.nvim_create_user_command(
  'RefreshStatusTables',
  function(args) require('refresh-table').refresh_status_tables(unpack(args.fargs)) end,
  { nargs = '+', complete = 'file' }
)

vim.api.nvim_create_user_command(
  'StopRefreshStatusTables',
  function() require('refresh-table').stop_refresh_status_tables() end,
  { nargs = 0 }
)

vim.api.nvim_create_user_command(
  'Rg',
  function(args) vim.call('myrc#rg', args.args) end,
  { nargs = '+', complete = 'file' }
)

vim.api.nvim_create_user_command(
  'Capture',
  function(opt) require('utils').floatwin_run(opt.args) end,
  {
    nargs = '+',
    complete = function(arg_lead, cmd_line, cursor_pos) ---@diagnostic disable-line
      local line = vim.fn.substitute(cmd_line, [=[^\s*\w\+\s\+]=], '', '')
      return vim.fn.getcompletion(line, 'cmdline')
    end,
  }
)

vim.api.nvim_create_user_command('Base46Compile', function()
  -- 主题以及其他选项在 nvconfig 里面, nvconfig 会从 chadrc 里面读取覆盖的选项
  -- 主题分别从 base46.themes 和 themes 目录里寻找
  require('base46').compile(
    vim.fs.joinpath(
      vim.fn.stdpath('config') --[[@as string]],
      'plugpack/onedark-nvchad/lua/onedark-nvchad/soft'
    )
  )
end, {})

vim.api.nvim_create_user_command('Opencode', function(opts)
  local arg = opts.args

  if vim.g.loaded_opencode_plugin or vim.g.loaded_opencode_nvim then
    vim.notify('Opencode 已经加载，无法切换', vim.log.levels.WARN)
    return
  end

  if vim.fn.empty(arg) == 1 or arg == 'plugin' then
    require('lazy').load({ plugins = { 'opencode-plugin' } })
    vim.notify('Opencode plugin 已加载')
    vim.cmd('Opencode toggle')
  elseif arg == 'frontend' then
    require('lazy').load({ plugins = { 'opencode.nvim' } })
    vim.notify('Opencode frontend 已加载')
    vim.cmd('Opencode toggle')
  else
    vim.notify('用法: Opencode plugin 或 Opencode frontend', vim.log.levels.ERROR)
  end
end, {
  nargs = '*',
  complete = function()
    if vim.g.loaded_opencode_plugin or vim.g.loaded_opencode_nvim then
      return {}
    end
    return { 'plugin', 'frontend' }
  end,
})

vim.api.nvim_create_user_command(
  'Pi',
  function(_opts) vim.cmd('Sidekick cli show name=pi focus=true') end,
  {
    nargs = 0,
  }
)

-- 全量初始化索引库: gtags.files + gutags(ctags) + GTAGS/GRTAGS/GPATH
-- 之后的增量更新由 vim-gutentags 负责, 查询用 cscope_maps.nvim
-- 依赖脚本 config/bin/projindex (随 dotfiles 版本管理, 不入 PATH)
vim.api.nvim_create_user_command('ProjIndex', function(args)
  local exe = vim.fs.joinpath(vim.fn.stdpath('config'), 'bin', 'projindex')
  if vim.fn.executable(exe) ~= 1 then
    vim.notify('[projindex] 不可执行: ' .. exe, vim.log.levels.ERROR)
    return
  end
  local root = vim.fn.getcwd()
  local cmd = { exe }
  vim.list_extend(cmd, vim.split(args.args, '%s+', { trimempty = true }))
  vim.notify('[projindex] ' .. root, vim.log.levels.INFO)
  vim.system(cmd, { cwd = root, text = true }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        local err = vim.trim(res.stderr or '')
        -- vim.notify 被覆盖成 print(), 多行 stderr 会触发 hit-enter, 只取最后一行
        vim.notify('[projindex] failed: ' .. (err:match('([^\n]+)$') or 'unknown error'), vim.log.levels.ERROR)
        return
      end
      -- gutentags 还没在本项目启动过时不会 setlocal tags, 这里先手动挂上
      -- 否则 :Telescope tags / :Leaderf bufTag 看不到刚生成的 gutags
      local tagfile = vim.fs.find('gutags', { upward = true, path = root, type = 'file' })[1]
      if not tagfile then
        vim.notify('[projindex] done, 但没找到 gutags', vim.log.levels.WARN)
        return
      end
      -- tags 里的空格/逗号是分隔符, 反斜杠自身也要转义, 否则整条 tags 解析失败
      local escaped = vim.fn.escape(tagfile, ' ,\\')
      -- 用 global 的原始字符串判重: opt_global.tags:get() 会按逗号切开转义过的路径
      if not vim.go.tags:find(escaped, 1, true) then
        vim.opt_global.tags:append(escaped)
      end
      vim.notify('[projindex] done', vim.log.levels.INFO)
    end)
  end)
end, { nargs = '*' })
