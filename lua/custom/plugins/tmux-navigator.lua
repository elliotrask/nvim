-- Alt + arrows/hjkl move between nvim splits and tmux panes as one grid.
-- The tmux side is in ~/.config/tmux/tmux.conf (is_vim + M-h/j/k/l, M-arrows).
return {
  'christoomey/vim-tmux-navigator',
  init = function()
    vim.g.tmux_navigator_no_mappings = 1
  end,
  cmd = { 'TmuxNavigateLeft', 'TmuxNavigateDown', 'TmuxNavigateUp', 'TmuxNavigateRight' },
  keys = {
    { '<M-h>', '<cmd>TmuxNavigateLeft<cr>', desc = 'Pane/split left' },
    { '<M-j>', '<cmd>TmuxNavigateDown<cr>', desc = 'Pane/split down' },
    { '<M-k>', '<cmd>TmuxNavigateUp<cr>', desc = 'Pane/split up' },
    { '<M-l>', '<cmd>TmuxNavigateRight<cr>', desc = 'Pane/split right' },
    { '<M-Left>', '<cmd>TmuxNavigateLeft<cr>', desc = 'Pane/split left' },
    { '<M-Down>', '<cmd>TmuxNavigateDown<cr>', desc = 'Pane/split down' },
    { '<M-Up>', '<cmd>TmuxNavigateUp<cr>', desc = 'Pane/split up' },
    { '<M-Right>', '<cmd>TmuxNavigateRight<cr>', desc = 'Pane/split right' },
  },
}
