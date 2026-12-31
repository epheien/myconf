return {
  'folke/which-key.nvim',
  event = 'VeryLazy',
  opts = {
    preset = 'helix',
    delay = 500,
    -- 跳过可视模式 (x)，避免 Nvim 0.13+ 下首次 <C-c> 被 which-key 拦截。
    triggers = { { '<auto>', mode = 'nso' } },
    win = {
      border = 'single',
      wo = {
        winhighlight = 'NormalFloat:Normal',
      },
    },
  },
  keys = {
    {
      '<leader>?',
      function() require('which-key').show({ global = false }) end,
      desc = 'Buffer Local Keymaps (which-key)',
    },
  },
  config = function(_plug, opts)
    vim.api.nvim_set_hl(0, 'WhichKeyTitle', { link = 'Normal' })
    vim.api.nvim_set_hl(0, 'WhichKeyNormal', { link = 'Normal' })
    require('which-key').setup(opts)
  end,
}
