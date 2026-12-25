vim.lsp.log.set_level('OFF')
vim.lsp.semantic_tokens.enable(false)

-- 沿用原生补全能力，仅声明不支持 LSP snippet，避免提前加载 nvim-cmp。
vim.lsp.config('*', {
  capabilities = {
    textDocument = {
      completion = {
        completionItem = { snippetSupport = false },
      },
    },
  },
})

-- 默认关闭诊断显示，使用 LSP 菜单的 Diagnostic Toggle 开启。
vim.diagnostic.config({
  signs = false,
  underline = false,
  virtual_text = true,
})
vim.diagnostic.enable(false)

-- Markdown 浮窗使用 syntax 高亮，避免为代码块启动 Treesitter。
local open_floating_preview = vim.lsp.util.open_floating_preview
---@diagnostic disable-next-line: duplicate-set-field
vim.lsp.util.open_floating_preview = function(contents, syntax, opts)
  if syntax ~= 'markdown' then
    return open_floating_preview(contents, syntax, opts)
  end

  local syntax_on = vim.g.syntax_on
  vim.g.syntax_on = nil
  local ok, bufnr, winid = pcall(open_floating_preview, contents, syntax, opts)
  vim.g.syntax_on = syntax_on
  if not ok then
    error(bufnr, 0)
  end
  vim.wo[winid].conceallevel = 2
  return bufnr, winid
end

-- nvim-lspconfig 提供默认配置，个人设置写在 after/lsp/ 下的同名文件中。
vim.lsp.enable({
  'clangd',
  'lua_ls',
  'basedpyright',
  'gopls',
  'cmake',
  'rust_analyzer',
  'ts_ls',
})
