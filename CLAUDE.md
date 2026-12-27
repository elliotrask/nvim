# nvim config

Kickstart-based, lazy.nvim. LSP via `vim.lsp.config`/`vim.lsp.enable` (no `require("lspconfig")`), completion via blink.cmp,
treesitter on the `main` branch (needs the `tree-sitter` CLI, pinned in mise). Its own repo (github.com/elliotrask/nvim), checked out at `~/.config/nvim`
inside the dotfiles repo but not part of it. nvim itself is pinned by mise in `~/.config/mise/config.toml`.

## Rules
- `lazy-lock.json` is committed: plugin versions only change on purpose, in their own commit.
- **Never test against the real data dir.** Plugin updates, new plugins, nvim upgrades: use an isolated copy.
  Set the variables with `export` (zsh doesn't word-split a `$VAR` holding several assignments):
  ```sh
  S=<scratch>/nvtest; mkdir -p $S/{config,data,state,cache}
  ln -s ~/.config/nvim $S/config/nvim          # real config files (git-tracked), isolated data
  cp -R ~/.local/share/nvim/{lazy,mason} $S/data/nvim/ 2>/dev/null   # optional: faster start
  export XDG_CONFIG_HOME=$S/config XDG_DATA_HOME=$S/data XDG_STATE_HOME=$S/state XDG_CACHE_HOME=$S/cache
  # mise follows XDG too: point it back, or mise tools (tree-sitter CLI, …) vanish inside nvim
  export MISE_CONFIG_DIR=~/.config/mise MISE_DATA_DIR=~/.local/share/mise \
         MISE_STATE_DIR=~/.local/state/mise MISE_CACHE_DIR=~/Library/Caches/mise
  nvim --headless +'lua print(vim.fn.stdpath("data"))' +qa   # must print the scratch path
  nvim --headless '+Lazy! update' +qa                        # writes the real lazy-lock.json
  ```
  Then check `git diff lazy-lock.json` shows only the intended plugins.
  Without the exports, use `nvim --clean` for anything that shouldn't load the config.
- Own plugins (`elliotrask/*`) load with `dev = true` from `~/dev/nvim-plugins` (fallback: GitHub).
- Language tooling that needs an SDK is guarded so a machine without it starts cleanly:
  `vim.fn.executable 'dotnet' == 1`, `'terraform'`, etc. Keep doing that for new languages.
- Formatters/linters come from Mason (`mason-tool-installer` list in `lsp.lua`), not brew.
- Startup must stay quiet: after a change, open a lua, sh and tf file and check `:messages` is empty.

## Keys
- Movement has **both arrows and hjkl** (Colemak-DH arrow layer on the Voyager, QWERTY laptop).
  - `Ctrl` + arrows: nvim splits (`lua/remaps.lua`). **Not Ctrl-hjkl**: `Ctrl-L` clears multicursors (0.13).
  - `Alt` + arrows/hjkl: splits **and** tmux panes via vim-tmux-navigator. The tmux half lives in
    `~/.config/tmux/tmux.conf` (`is_vim` + `M-…` binds) — change both together.
- Insert-mode `Ctrl-h/l` jump between snippet fields (blink.cmp); don't rebind them globally.

## Commits
One self-contained change per commit, message says why. The user decides when to push.
