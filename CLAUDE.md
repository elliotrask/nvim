# nvim config

Kickstart-based, lazy.nvim. Its own repo (github.com/elliotrask/nvim), checked out at `~/.config/nvim`
inside the dotfiles repo but not part of it. nvim itself is pinned by mise in `~/.config/mise/config.toml`.

## Rules
- `lazy-lock.json` is committed: plugin versions only change on purpose, in their own commit.
- **Never test against the real data dir.** Plugin updates, new plugins, nvim upgrades: use an isolated copy.
  Set the variables with `export` (zsh doesn't word-split a `$VAR` holding several assignments):
  ```sh
  S=<scratch>/nvtest; mkdir -p $S/{config,data,state,cache}; cp -R ~/.config/nvim $S/config/
  export XDG_CONFIG_HOME=$S/config XDG_DATA_HOME=$S/data XDG_STATE_HOME=$S/state XDG_CACHE_HOME=$S/cache
  nvim --headless +'lua print(vim.fn.stdpath("data"))' +qa   # must print the scratch path
  nvim --headless '+Lazy! install' +qa                       # or '+Lazy! update'
  ```
  Then copy the changed `lazy-lock.json` back and check `git diff` shows only the intended plugins.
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
- Insert-mode `Ctrl-h/l` belong to nvim-cmp; don't rebind them globally.

## Commits
One self-contained change per commit, message says why. The user decides when to push.
