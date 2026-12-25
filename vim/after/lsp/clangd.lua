---@type vim.lsp.Config
return {
  -- filetypes 列表会整体替换，在上游默认类型之外保留 proto。
  filetypes = { 'c', 'c.doxygen', 'cpp', 'cpp.doxygen', 'objc', 'objcpp', 'cuda', 'proto' },
  cmd = {
    'clangd',
    '--header-insertion=never', -- NOTE: 添加这个选项后, '•' 前缀变成了 ' ', 需要自己过滤掉
    '--header-insertion-decorators=false', -- 彻底解决补全条目有前导空格或圆点的问题
    --'-j', '1',
    '--background-index-priority=background',
  },
}
