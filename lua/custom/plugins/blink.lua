return { -- Autocompletion
  'saghen/blink.cmp',
  version = '1.*', -- release tags ship a prebuilt fuzzy matcher (no Rust toolchain needed)
  event = 'InsertEnter',
  dependencies = { 'rafamadriz/friendly-snippets' },
  opts = {
    keymap = {
      preset = 'default', -- C-y accept, C-n/C-p select, C-Space open, C-e close, C-b/C-f scroll docs
      ['<C-l>'] = { 'snippet_forward', 'fallback' },
      ['<C-h>'] = { 'snippet_backward', 'fallback' },
    },
    completion = { documentation = { auto_show = true, auto_show_delay_ms = 300 } },
    signature = { enabled = true },
    sources = {
      default = { 'lsp', 'path', 'snippets', 'buffer' },
      per_filetype = { sql = { 'sqlcmd', 'lsp', 'snippets', 'path' } },
      providers = {
        sqlcmd = { name = 'sqlcmd', module = 'custom.sqlcmd_blink' },
      },
    },
  },
}
