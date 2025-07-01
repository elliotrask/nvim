vim.bo.commentstring = '# %s'

vim.api.nvim_buf_set_keymap(
  0,
  'n',
  '<leader>i',
  [[<Cmd>lua require'hashicorp'.request(vim.fn.expand '<cword>')<CR>]],
  { noremap = true, silent = true, desc = '[I]nformation for Terraform' }
)
