---@type vim.lsp.Config
return {
  settings = {
    basedpyright = {
      analysis = {
        typeCheckingMode = 'off', -- "off", "basic", "standard", "strict", "recommended", "all"
      },
    },
  },
}
