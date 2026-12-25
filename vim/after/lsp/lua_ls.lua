local cwd_markers = {
  '.luarc.json',
  '.luarc.jsonc',
  '.luacheckrc',
  '.stylua.toml',
  'stylua.toml',
  'selene.toml',
  'selene.yml',
}

---@type vim.lsp.Config
return {
  root_dir = function(bufnr, on_dir)
    -- 当前工作目录有 Lua 项目配置时优先使用它，否则按上游规则从文件向上查找。
    local cwd = vim.fn.getcwd()
    for _, marker in ipairs(cwd_markers) do
      if vim.uv.fs_stat(vim.fs.joinpath(cwd, marker)) then
        return on_dir(cwd)
      end
    end
    on_dir(vim.fs.root(bufnr, vim.lsp.config.lua_ls.root_markers))
  end,
  settings = {
    Lua = {
      runtime = { version = 'LuaJIT' },
      workspace = {
        checkThirdParty = false,
        library = { vim.env.VIMRUNTIME },
      },
      diagnostics = {
        -- 下划线前缀变量不提示未使用变量
        unusedLocalExclude = { '_*' },
      },
    },
  },
}
