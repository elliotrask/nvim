return {
  'elliotrask/terraform-docs.nvim',
  dev = true,
  cond = vim.fn.executable 'terraform' == 1,
  ft = 'terraform',
  dependencies = {
    'nvim-lua/plenary.nvim',
  },
  keys = {
    { '<space>i', '<cmd>TerraformDocs<cr>', desc = 'Show Terraform docs', ft = 'terraform' },
  },
  config = function()
    require('terraform-docs').setup {
      window_width = 0.5, -- 50% of screen width (default)
      window_height = 0.5, -- 50% of screen height (default)
      -- debug = true,      -- Uncomment to enable debug logging
    }
  end,
}
