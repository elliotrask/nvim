-- nvim-treesitter `main` (rewrite for Nvim 0.12+). It only installs parsers/queries;
-- highlighting is Nvim's own (vim.treesitter.start). Needs the `tree-sitter` CLI (pinned in mise).
local ensure = { 'bash', 'c', 'html', 'lua', 'luadoc', 'markdown', 'markdown_inline', 'query', 'vim', 'vimdoc' }

return {
  'nvim-treesitter/nvim-treesitter',
  branch = 'main',
  lazy = false, -- does not support lazy-loading
  build = ':TSUpdate',
  config = function()
    local ts = require 'nvim-treesitter'
    ts.install(ensure)

    local available = {}
    for _, lang in ipairs(ts.get_available()) do
      available[lang] = true
    end

    local function enable(buf, lang)
      if not vim.api.nvim_buf_is_valid(buf) or not pcall(vim.treesitter.start, buf, lang) then
        return
      end
      if lang == 'ruby' then
        vim.bo[buf].syntax = 'on' -- regex highlighting on top, as before
      else
        vim.bo[buf].indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
      end
    end

    -- Start treesitter for every filetype with a parser; install missing ones on first use.
    vim.api.nvim_create_autocmd('FileType', {
      group = vim.api.nvim_create_augroup('treesitter-start', { clear = true }),
      callback = function(args)
        local lang = vim.treesitter.language.get_lang(args.match)
        if not lang or not available[lang] then
          return
        end
        if vim.list_contains(ts.get_installed 'parsers', lang) then
          enable(args.buf, lang)
        else
          ts.install(lang):await(function()
            vim.schedule(function()
              enable(args.buf, lang)
            end)
          end)
        end
      end,
    })
  end,
}
