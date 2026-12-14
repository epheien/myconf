-- NOTE: 这里的键位绑定比 lazy 的插件配置加载之后, 也就是可能会覆盖 lazy 设置的绑定

local function map(mode, lhs, rhs, opts)
  -- defaults: remap = false
  local options = { silent = true }
  if opts then
    options = vim.tbl_deep_extend('force', options, opts)
  end
  vim.keymap.set(mode, lhs, rhs, options)
end

local nosilent = { silent = false }

map('n', 'j', 'gj')
map('n', 'k', 'gk')

-- 使用 nvchad/menu 替代实现
--map('n', '<RightRelease>', function() vim.cmd('call myrc#ContextPopup(1)') end)

-- 禁用这些鼠标的点击
map('n', '<RightMouse>', '<Nop>')
map('n', '<3-LeftMouse>', '<Nop>')
map('n', '<3-LeftMouse>', '<Nop>')
map('n', '<4-LeftMouse>', '<Nop>')
map('n', '<4-LeftMouse>', '<Nop>')

-- <CR> 来重复上一条命令，10秒内连续 <CR> 的话，无需确认
--map('n', '<CR>', function() vim.call('myrc#MyEnter') end)

map('i', '<Tab>', function() vim.call('myrc#SuperTab') end)
map('i', '<S-Tab>', function() vim.call('myrc#ShiftTab') end)

map('n', '<C-f>', function() vim.call('mydict#Search', vim.fn.expand('<cword>')) end)

map('n', '<C-f>', function()
  if vim.g.termdbg_running == 1 then
    vim.cmd('TFinish')
  else
    vim.call('mydict#Search', vim.fn.expand('<cword>'))
  end
end)
map('v', '<C-f>', 'y:call mydict#Search(@")<CR>')

map('n', '<C-]>', function() vim.call('myrc#Cstag') end)

map('n', '<M-h>', ':tabNext<CR>')
map('n', '<M-l>', ':tabnext<CR>')
map('n', '<M-j>', '<C-w>-')
map('n', '<M-k>', '<C-w>+')

-- Terminal mode mappings
map('t', '<M-h>', '<C-\\><C-n>:tabNext<CR>')
map('t', '<M-l>', '<C-\\><C-n>:tabnext<CR>')

-- Insert mode mappings
map('i', '<M-h>', '<C-\\><C-o>:tabNext<CR>')
map('i', '<M-l>', '<C-\\><C-o>:tabnext<CR>')

-- 最常用的复制粘贴
map('v', '<C-x>', function()
  vim.cmd('normal! ""x')
  require('mylib.clipboard').cby()
end)
map('v', '<C-c>', function()
  vim.cmd('normal! ""y')
  require('mylib.clipboard').cby()
end)
map('v', '<C-v>', function()
  vim.cmd('normal! "_d')
  require('mylib.clipboard').cbp()
  vim.cmd('normal! ""gP')
end)
map('n', '<C-v>', function()
  require('mylib.clipboard').cbp()
  vim.cmd('normal! ""gP')
end)
map('i', '<C-v>', function()
  local clipboard = require('mylib.clipboard')
  vim.fn['myrc#prepIpaste']()
  clipboard.cbp()
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<C-r>"', true, false, true), 'n', false)
  vim.fn['myrc#postIpaste']()
end)
map('c', '<C-v>', function()
  require('mylib.clipboard').cbp()
  vim.fn['myrc#_paste']()
end)
map('t', '<C-v>', function()
  require('mylib.clipboard').cbp()
  vim.cmd('stopinsert')
  vim.cmd('normal! ""')
  vim.cmd('startinsert')
end)

-- Resize columns
map('n', '\\-', ':set columns-=30<CR>')
map('n', '\\=', ':set columns+=30<CR>')

-- Buffer delete
map('n', '\\d', ':call myrc#n_BufferDelete()<CR>')

-- Change local directory to file's directory
map('n', '\\h', ':lcd %:p:h <Bar> pwd<CR>')

-- Save session
map('n', '\\]', ':mksession! vimp.vim | echo "mksession! vimp.vim"<CR>')

-- Scroll down
map('n', '<Space>', '3<C-e>')

-- Scroll up
map('n', ',', '3<C-y>')

-- 用于鼠标的横轴滚动, 一般鼠标都是 shift+滚轮 触发横向滚动
map('n', '<S-ScrollWheelLeft>', function()
  local win = vim.fn.getmousepos().winid
  vim.api.nvim_win_call(win, function() vim.cmd('normal! 6zh') end)
end)
map('n', '<S-ScrollWheelRight>', function()
  local win = vim.fn.getmousepos().winid
  vim.api.nvim_win_call(win, function() vim.cmd('normal! 6zl') end)
end)

-- Window navigation
map('n', '<C-h>', '<C-w>h')
map('n', '<C-j>', '<C-w>j')
map('n', '<C-k>', '<C-w>k')
map('n', '<C-l>', '<C-w>l')

-- Remap ; to :
map('n', ';', ':', { remap = true, silent = false })

-- Close window
map('n', 'gq', ':call myrc#close()<CR>')

map('n', 'T', function() vim.cmd.tag() end)

-- 交换 ' 和 `，因为 ` 比 ' 常用但太远
map('n', '\'', '`')
map('n', '`', '\'')
-- quickfix 跳转
map('n', ']q', ':cn<CR>')
map('n', '[q', ':cp<CR>')
-- diagnostic 跳转 (包装成函数避免初始化的时候载入 vim.diagnostic 模块)
map(
  'n',
  ']w',
  function() return vim.diagnostic.jump({ count = 1, float = true }) end,
  { desc = 'Jumps to the previous diagnostic' }
)
map(
  'n',
  '[w',
  function() return vim.diagnostic.jump({ count = -1, float = true }) end,
  { desc = 'Jumps to the previous diagnostic' }
)

-- stty -ixon
map('n', '<C-s>', function()
  if vim.g.termdbg_running == 1 then
    vim.cmd('TStep')
  else
    vim.cmd.update()
  end
end)

-- 终端模拟器键位绑定
--map('t', '<C-y><C-y>', '<C-\\><C-n>')
map('t', '<C-\\><C-\\>', '<C-\\><C-n>')
map('t', '<C-\\>:', '<C-\\><C-n>:')
map('t', '<C-h>', '<C-\\><C-n><C-w>h')
map('t', '<C-j>', '<C-\\><C-n><C-w>j')
map('t', '<C-k>', '<C-\\><C-n><C-w>k')
map('t', '<C-l>', '<C-\\><C-n><C-w>l')
map('t', '<C-v>', '<C-\\><C-n>"+pa')

-- 命令行模式，包括搜索时
map('c', '<C-h>', '<Left>', nosilent)
map('c', '<C-j>', '<Down>', nosilent)
map('c', '<C-k>', '<Up>', nosilent)
map('c', '<C-l>', '<Right>', nosilent)
map('c', '<C-b>', '<Left>', nosilent)
map('c', '<C-f>', '<Right>', nosilent)
map('c', '<C-a>', '<Home>', nosilent)
map('c', '<C-d>', '<Del>', nosilent)

map('v', '<C-s>', '<C-c>:update<CR>')
map('v', '$', '$h')
map('s', '<BS>', '<BS>i')

map('x', ';', ':', { silent = false })
map('x', '<Space>', '3j')
map('x', ',', '3k')
-- C 文件的 #if 0 段落注释
map('x', '0', '<C-c>:call myrc#MacroComment()<CR>')

--map('n', '\\f', ':Telescope find_files<CR>')
map('n', '\\f', ':FzfLua files<CR>')
--map('n', '\\e', ':Leaderf cmdHistory --regexMode<CR>')
map('n', '\\e', ':FzfLua command_history<CR>')
map('n', '\\b', ':Telescope buffers<CR>')
map('n', '\\t', ':Leaderf bufTag<CR>')
map('n', '\\T', ':Telescope tags<CR>')
map('n', '\\g', ':Telescope gtags<CR>')
map('n', '\\/', ':Telescope current_buffer_fuzzy_find<CR>')
map('n', '\\s', ':Telescope lsp_workspace_symbols<CR>', { nowait = true })

map('i', '<C-h>', '<Left>', { remap = true })
map('i', '<C-j>', '<Down>', { remap = true })
map('i', '<C-k>', '<Up>', { remap = true })
map('i', '<C-l>', '<Right>', { remap = true })
map('i', '<C-b>', '<Left>', { remap = true })
map('i', '<C-f>', '<Right>', { remap = true })
map('i', '<C-p>', '<Up>', { remap = true })
map('i', '<C-n>', '<Down>', { remap = true })

map('i', '<C-s>', '<ESC>:update<CR>')
map('i', '<C-o>', '<End><CR>')
-- 不能使用 <C-\><C-o>O, 因为可能会导致多余的缩进
map('i', '<C-z>', '<Esc>O')
map('i', '<C-a>', '<Home>')
map('i', '<C-d>', '<Del>')

map('x', '<C-n>', '<Plug>NERDCommenterToggle', { remap = true })
map('n', '<C-n>', function()
  if vim.g.termdbg_running == 1 then
    vim.cmd('TNext')
  else
    vim.cmd('NERDCommenter') -- load NERDCommenter by pckr.nvim
    local key = vim.api.nvim_replace_termcodes('<Plug>NERDCommenterToggle', true, false, true)
    vim.api.nvim_feedkeys(key, 'm', false)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<Down>', true, false, true), 'n', false)
  end
end, { remap = true })

map('n', '<C-p>', function()
  if vim.g.termdbg_running == 1 then
    vim.cmd([[exec 'TSendCommand p' expand('<cword>')]])
  elseif package.loaded['sidekick'] then
    vim.cmd([[Sidekick cli focus]])
  elseif vim.g.loaded_opencode_plugin then
    local winid = require('opencode.config').provider.winid
    if vim.api.nvim_win_is_valid(winid) then
      vim.api.nvim_set_current_win(winid)
      -- 强制切换输入法为英文
      vim.api.nvim_exec_autocmds('InsertLeave', { modeline = false })
      vim.cmd('startinsert')
    end
  elseif vim.g.loaded_opencode_nvim then
    require('opencode.api').open_input()
  elseif package.loaded['avante'] then
    vim.api.nvim_set_current_win(require('avante').get().containers.input.winid)
  end
end)

-- termdbg
map('v', '<C-p>', [[y:exec 'TSendCommand p' @"<CR>]])
-- 参考 magic keyboard 的媒体按键, F8 暂停用于 step, F9 下一曲用于 next
map('n', '<F9>', ':TNext<CR>')
map('n', '<F8>', ':TStep<CR>')
-- 快捷键来自 vscode 的调试器
map('n', '<F10>', ':TNext<CR>')
map('n', '<F11>', ':TStep<CR>')

map({ 'n', 'x' }, [[\\]], '<Plug>MarkSet', { remap = true })
map('n', [[\c]], ':noh<CR><Plug>MarkAllClear', { remap = true })
map('n', '*', '<Plug>MarkSearchCurrentNext', { remap = true })
map('n', '#', '<Plug>MarkSearchCurrentPrev', { remap = true })
map('n', '<Leader>*', '<Plug>MarkSearchNext', { remap = true })
map('n', '<Leader>#', '<Plug>MarkSearchPrev', { remap = true })
map('n', '<2-LeftMouse>', function() vim.call('myrc#MouseMark') end)

local cscmd = 'Cs'
map(
  'n',
  '<C-\\>s',
  string.format(':%s find s <C-R>=fnameescape(expand(\'<cword>\'))<CR><CR>', cscmd)
)
map(
  'n',
  '<C-\\>g',
  string.format(':%s find g <C-R>=fnameescape(expand(\'<cword>\'))<CR><CR>', cscmd)
)
map(
  'n',
  '<C-\\>c',
  string.format(':%s find c <C-R>=fnameescape(expand(\'<cword>\'))<CR><CR>', cscmd)
)
map(
  'n',
  '<C-\\>t',
  string.format(':%s find t <C-R>=fnameescape(expand(\'<cword>\'))<CR><CR>', cscmd)
)
map(
  'n',
  '<C-\\>e',
  string.format(':%s find e <C-R>=fnameescape(expand(\'<cword>\'))<CR><CR>', cscmd)
)
map(
  'n',
  '<C-\\>f',
  string.format(':%s find f <C-R>=fnameescape(expand(\'<cfile>\'))<CR><CR>', cscmd)
)
map(
  'n',
  '<C-\\>i',
  string.format(':%s find i ^<C-R>=fnameescape(expand(\'<cfile>\'))<CR>$<CR>', cscmd)
)
map(
  'n',
  '<C-\\>d',
  string.format(':%s find d <C-R>=fnameescape(expand(\'<cword>\'))<CR><CR>', cscmd)
)
map(
  'n',
  '<C-\\>a',
  string.format(':%s find a <C-R>=fnameescape(expand(\'<cword>\'))<CR><CR>', cscmd)
)

map('n', 'K', function() vim.call('myrc#ShowDocumentation') end)

-- 使用 + - 替代 <C-a> 和 <C-x>, 这样就可以用作他用
-- 按 0 的时候容易按到 - 导致修改文本, 这个功能还是禁掉
--vim.keymap.set('n', '+', '<C-a>', { desc = 'Increment', noremap = true })
--vim.keymap.set('n', '-', '<C-x>', { desc = 'Decrement', noremap = true })

-- 0 有点难按, 用 <C-a> 代替
vim.keymap.set('n', '<C-a>', '0', { noremap = true, silent = true })
-- 禁用 <C-x> 避免乱改
vim.keymap.set('n', '<C-x>', '<Nop>', { noremap = true, silent = true })

map('i', '<C-g>', '<C-r>=myrc#i_InsertHGuard()<CR>', nosilent)
map('i', '<CR>', function() vim.call('myrc#SmartEnter') end, { noremap = true })

-- 切换光标前的单词的大小写
map('i', '<C-y>', [=[pumvisible()?"\<C-y>":"\<C-r>=myrc#ToggleCase()\<CR>"]=], { expr = true })

-- 选择后立即搜索
map('x', '/', function()
  -- 保存当前选区到寄存器
  local saved_reg = vim.fn.getreg('"')
  local saved_reg_type = vim.fn.getregtype('"')

  -- 复制选中内容
  vim.cmd('normal! y')
  local selected = vim.fn.getreg('"')

  -- 恢复寄存器
  vim.fn.setreg('"', saved_reg, saved_reg_type)

  -- 转义特殊字符
  selected = vim.fn.escape(selected, [[/\]])

  -- 执行搜索
  local keys = [[/\V]] .. selected .. vim.api.nvim_replace_termcodes('<CR>', true, false, true)
  vim.api.nvim_feedkeys(keys, 'n', false)
end)
-- 普通模式按 <Esc> 去除搜索高亮
map('n', '<Esc>', '<Cmd>noh<CR><Esc>')

map('i', ';', function()
  local line = vim.api.nvim_get_current_line()
  local pos = vim.api.nvim_win_get_cursor(0)
  if
    not vim.regex([[^\s*for\>]]):match_str(line or '')
    and string.sub(line, pos[2] + 1, pos[2] + 1) == ')'
  then
    return '<Right>;'
  else
    return ';'
  end
end, { expr = true })

local function get_win_count()
  local count = 0
  for i = 1, vim.fn.winnr('$') do
    if not vim.api.nvim_win_get_config(vim.fn.win_getid(i)).zindex then
      count = count + 1
    end
  end
  return count
end

local function wincmd_adjust(adjust)
  vim.cmd.wincmd('=')
  if adjust then
    vim.cmd.wincmd('-')
  end
end

map('n', '<C-w>=', function()
  local count = get_win_count()
  local winnr = vim.fn.winnr()
  -- 支持右侧有个 opencode 窗口
  if winnr < 2 or not (count == winnr or (count == 5 and winnr == 4)) then
    return wincmd_adjust()
  end
  -- 当前光标在下方窗口
  local up_winnr = winnr - 1
  if vim.fn.winwidth(up_winnr) ~= vim.fn.winwidth(winnr) then
    return wincmd_adjust()
  end
  local max_height = vim.o.lines - vim.o.cmdheight
  if vim.o.showtabline == 2 or (vim.o.showtabline == 1 and vim.fn.tabpagenr('$') > 1) then
    max_height = max_height - 1
  end
  if max_height % 2 == 0 then
    return wincmd_adjust()
  end
  wincmd_adjust(true)
end)

-- 未用到
--vim.cmd([[
--for n in ['', 'l', 't']
--  for i in range(13, 24)
--    execute printf('%smap <F%s> <S-F%s>', n, i, i-12)
--  endfor
--endfor
--]])

-- 增强 <C-g> 显示的信息 {{{
vim.keymap.set('n', '<C-g>', function()
  local msg_list = {}
  local fname = vim.fn.expand('%:p')
  table.insert(msg_list, fname ~= '' and fname or vim.api.nvim_eval_statusline('%f', {}).str)
  if vim.api.nvim_eval_statusline('%w', {}).str ~= '' then
    table.insert(msg_list, vim.api.nvim_eval_statusline('%w', {}).str)
  end
  if vim.o.readonly then
    table.insert(msg_list, '[RO]')
  end
  if vim.o.filetype ~= '' then
    table.insert(msg_list, string.format('[%s]', vim.o.filetype))
  end
  if vim.o.fileformat ~= '' then
    table.insert(msg_list, string.format('[%s]', vim.o.fileformat))
  end
  if vim.o.fileencoding ~= '' then
    table.insert(msg_list, string.format('[%s]', vim.o.fileencoding))
  end
  table.insert(msg_list, vim.api.nvim_eval_statusline('%l/%L:%v', {}).str)
  if fname ~= '' and vim.fn.filereadable(fname) == 1 then
    table.insert(msg_list, vim.fn.strftime('%Y-%m-%d %H:%M:%S', vim.fn.getftime(fname)))
  end
  print(table.concat(msg_list, ' '))

  if vim.g.outline_loaded == 1 then
    local outline = require('outline') ---@diagnostic disable-line: different-requires
    if outline.is_open() then
      outline.follow_cursor({ focus_outline = false })
    end
  end
end)
-- }}}

map('i', '<C-e>', function()
  if vim.fn.pumvisible() ~= 0 then
    return '<C-e>'
  elseif vim.g.loaded_cmp and require('cmp').visible() then
    vim.schedule(require('cmp').abort)
  elseif vim.g.did_coc_loaded == 1 and vim.fn['coc#pum#visible']() ~= 0 then
    return vim.fn['coc#pum#cancel']()
  else
    return '<End>'
  end
end, { expr = true })

map('n', [[\l]], '<Cmd>LazyGit<CR>')

local function is_sidekick_fullscreen(bufnr)
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, math.max(0, line_count - 2), line_count, false)
  for _, line in ipairs(lines) do
    if line:find(' F ', 1, true) then
      return true
    end
  end
  return false
end

local function is_leaf_terminal(bufnr)
  if vim.bo[bufnr].buftype ~= 'terminal' then
    return false
  end
  local title = vim.b[bufnr].term_title or ''
  if not vim.startswith(title, 'leaf: ') then
    return false
  end
  -- 退出 Leaf 后 shell 可能保留标题，再检查终端最后一行的 Leaf 状态栏。
  local status = vim.api.nvim_buf_get_lines(bufnr, -2, -1, false)[1] or ''
  return vim.startswith(status, ' leaf ') and not status:find(' Mouse capture disabled ', 1, true)
end

local function map_wheel(key, button, opencode_command)
  map({ 'n', 'i', 'x', 't' }, key, function()
    local pos = vim.fn.getmousepos()
    local winid = pos.winid
    if winid == 0 then
      return key
    end
    local bufnr = vim.api.nvim_win_get_buf(winid)
    local normal = vim.fn.mode() == 'n'
    if
      normal
      and vim.g.loaded_opencode_plugin
      and winid == require('opencode.config').provider.winid
    then
      require('opencode').command(opencode_command)
      return ''
    end

    local col, row = pos.wincol, pos.winrow
    if winid ~= vim.api.nvim_get_current_win() and is_leaf_terminal(bufnr) then
      -- Leaf 按鼠标位置区分目录和正文，坐标需要扣除行号等标记列和 winbar。
      local info = vim.fn.getwininfo(winid)[1]
      col, row = col - info.textoff, row - info.winbar
      if col < 1 or pos.wincol > info.width or row < 1 or row > info.height then
        return key
      end
    elseif
      not normal
      or vim.bo[bufnr].filetype ~= 'sidekick_terminal'
      or not is_sidekick_fullscreen(bufnr)
    then
      return key
    end

    local event = ('\27[<%d;%d;%dM'):format(button, col, row)
    vim.api.nvim_chan_send(vim.bo[bufnr].channel, event)
    return ''
  end, { expr = true, remap = false })
end

map_wheel('<ScrollWheelUp>', 64, 'session.half.page.up')
map_wheel('<ScrollWheelDown>', 65, 'session.half.page.down')

map('n', [[\n]], function() vim.cmd('NvimTreeOpen') end, { desc = 'Open NvimTree' })
map('n', [[\o]], function() vim.cmd('OutlineToggleFloat') end, { desc = 'Toggle Outline' })

-- vim:set fdm=marker fen fdl=0:
