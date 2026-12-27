-- Run SQL through sqlcmd and show results in a horizontal split.
--
-- Connection resolution (first hit wins):
--   1. vim.b.sqlcmd_conn  (buffer-local, e.g. set from a modeline/autocmd)
--   2. a header comment in the file:  -- sqlcmd: server=foo.database.windows.net db=mydb
--   3. the connection picked this session via :SqlConn
--   4. $SQLCMDSERVER / $SQLCMDDBNAME (sqlcmd's own env vars, e.g. from direnv)
--   5. prompt (picker over `connections` if configured, else free-text input)
local M = {}

M.config = {
  -- { name = 'dev', server = '...', database = '...' , confirm = false }
  -- confirm = true makes *every* query on that connection ask first (useful for prod).
  connections = {},
  confirm_writes = true, -- ask before running anything that isn't a plain SELECT
  -- output formatting; auth flags are added per connection (see build_cmd)
  -- '\31' (unit separator) keeps '|' inside values from breaking columns.
  -- '-y 8000': show (n)varchar(max)/xml values up to 8000 chars (default cap is 256).
  -- '-y 0' (unlimited) makes sqlcmd drop the column headers, so we avoid it.
  args = { '-W', '-s', '\31', '-w', '65535', '-y', '8000' },
  max_cell_width = 60, -- display truncation; yc / yr / <CR> use the full value
  split_height = 15,
  max_results = 10, -- result buffers kept in the history winbar
  align = true, -- pretty-align the pipe-separated result sets
}

local session_conn = nil
local results = {} -- list of { id, buf, label, running }, oldest first
local next_id = 1
local result_win = nil -- the main results split
local running = nil -- { proc = vim.SystemObj, conn = ..., cancelled = bool }

local WRITE_KEYWORDS = {
  'insert', 'update', 'delete', 'merge', 'drop', 'alter', 'truncate', 'create',
  'exec', 'execute', 'grant', 'revoke', 'deny', 'into', 'sp_rename', 'dbcc', 'backup', 'restore',
}

local function strip_comments_and_strings(sql)
  sql = sql:gsub('/%*.-%*/', ' ')
  sql = sql:gsub('%-%-[^\n]*', ' ')
  sql = sql:gsub("'[^']*'", "''")
  sql = sql:gsub('%[[^%]]*%]', '[]') -- [bracketed identifiers]
  return sql:lower()
end

--- Returns the first write-ish keyword found, or nil if the batch looks read-only.
local function find_write(sql)
  local clean = strip_comments_and_strings(sql)
  for word in clean:gmatch('[%w_]+') do
    for _, kw in ipairs(WRITE_KEYWORDS) do
      if word == kw then
        return kw
      end
    end
  end
  return nil
end

local function conn_label(c)
  return (c.name and (c.name .. ' ') or '')
    .. (c.user and (c.user .. '@') or '')
    .. ('%s/%s'):format(c.server, c.database or '<default>')
end

local passwords = {} -- session cache: 'user@server' -> password (never written to disk)

local function is_local(server)
  local host = server:lower():gsub('^tcp:', ''):gsub('[,\\].*$', '')
  return host == 'localhost' or host == '127.0.0.1' or host == '.' or host == '(local)' or host == '::1'
end

--- Build the sqlcmd command + env for a connection.
--- With `user`: SQL auth (-U, password via $SQLCMDPASSWORD so it never shows in `ps`).
--- Without: Entra ID via ActiveDirectoryDefault.
--- Returns nil if a password is needed but none is available and prompting is not allowed.
function M.build_cmd(conn, extra, opts)
  opts = opts or {}
  local cmd = { 'sqlcmd', '-S', conn.server }
  local env = nil
  if conn.database then
    vim.list_extend(cmd, { '-d', conn.database })
  end
  if conn.user then
    local key = conn.user .. '@' .. conn.server
    local pw = conn.password
      or (conn.password_env and vim.env[conn.password_env])
      or passwords[key]
      or vim.env.SQLCMDPASSWORD
    if not pw or pw == '' then
      if not opts.prompt then
        return nil
      end
      pw = vim.fn.inputsecret(('Password for %s: '):format(key))
      if pw == '' then
        return nil
      end
      passwords[key] = pw
    end
    vim.list_extend(cmd, { '-U', conn.user })
    env = { SQLCMDPASSWORD = pw }
  else
    vim.list_extend(cmd, { '--authentication-method', 'ActiveDirectoryDefault' })
  end
  local trust = conn.trust_cert
  if trust == nil then
    trust = is_local(conn.server)
  end
  if trust then
    table.insert(cmd, '-C')
  end
  vim.list_extend(cmd, extra or {})
  return cmd, env
end

local function conn_from_header(bufnr)
  for _, line in ipairs(vim.api.nvim_buf_get_lines(bufnr, 0, 5, false)) do
    local spec = line:match('^%s*%-%-%s*sqlcmd:%s*(.*)$')
    if spec then
      local c = {}
      for k, v in spec:gmatch('(%w+)=(%S+)') do
        c[k] = v
      end
      c.database = c.database or c.db
      c.server = c.server or c.s
      if c.name and not c.server then
        for _, known in ipairs(M.config.connections) do
          if known.name == c.name then
            return known
          end
        end
      end
      if c.server then
        c.confirm = c.confirm == 'true'
        c.user = c.user or c.u
        if c.trust_cert ~= nil then
          c.trust_cert = c.trust_cert == 'true'
        end
        c.password = nil -- never take passwords from the file; use password_env / prompt
        return c
      end
    end
  end
end

local function conn_from_env()
  local server = vim.env.SQLCMDSERVER
  if server and server ~= '' then
    return { name = 'env', server = server, database = vim.env.SQLCMDDBNAME }
  end
end

function M.pick_connection(cb)
  cb = cb or function() end
  local set = function(c)
    if c then
      session_conn = c
      vim.notify('sqlcmd: using ' .. conn_label(c))
    end
    cb(c)
  end
  if #M.config.connections > 0 then
    vim.ui.select(M.config.connections, { prompt = 'sqlcmd connection', format_item = conn_label }, set)
  else
    vim.ui.input({ prompt = 'Server: ', default = session_conn and session_conn.server or '' }, function(server)
      if not server or server == '' then
        return cb(nil)
      end
      vim.ui.input({ prompt = 'Database: ', default = session_conn and session_conn.database or '' }, function(db)
        if not db or db == '' then
          vim.notify('sqlcmd: database is required (master usually rejects AAD logins)', vim.log.levels.WARN)
          return cb(nil)
        end
        set { server = server, database = db }
      end)
    end)
  end
end

--- Connection for a buffer without prompting (nil if none configured yet).
function M.current_connection(bufnr)
  bufnr = (bufnr == nil or bufnr == 0) and vim.api.nvim_get_current_buf() or bufnr
  return vim.b[bufnr].sqlcmd_conn or conn_from_header(bufnr) or session_conn or conn_from_env()
end

local function resolve_connection(bufnr, cb)
  local c = M.current_connection(bufnr)
  if not c then
    return M.pick_connection(cb)
  end
  if c.database and c.database ~= '' then
    return cb(c)
  end
  -- Without -d, sqlcmd connects to master, where AAD users usually don't exist
  -- ("Login failed for user '<token-identified principal>'"). Ask instead.
  vim.ui.input({ prompt = ('Database on %s: '):format(c.server) }, function(db)
    if not db or db == '' then
      return cb(nil)
    end
    c = vim.tbl_extend('force', c, { database = db })
    session_conn = c
    cb(c)
  end)
end

-- Columns are separated by the ASCII unit separator so '|' inside values (JSON...) is safe.
local SEP = '\31'

local function truncate(cell, max)
  if not max or max <= 0 or vim.fn.strdisplaywidth(cell) <= max then
    return cell
  end
  return vim.fn.strcharpart(cell, 0, max - 1) .. '…'
end

--- Render one result set. `rows` are split cells; `header` (names) is shown with a dash line
--- under it when `show_header` is true. Appends to out/meta.
local function render_block(out, meta, header, rows, show_header)
  local max = M.config.max_cell_width
  local widths = {}
  local all = show_header and { header } or {}
  vim.list_extend(all, rows)
  for _, row in ipairs(all) do
    for col, cell in ipairs(row) do
      widths[col] = math.max(widths[col] or 0, vim.fn.strdisplaywidth(truncate(cell, max)))
    end
  end
  local function emit(row, kind) -- kind: 'header' | 'dashes' | 'row'
    local parts, ranges, pos = {}, {}, 0
    local sep = kind == 'dashes' and '-+-' or ' | '
    for col = 1, #widths do
      local shown
      if kind == 'dashes' then
        shown = string.rep('-', widths[col])
      else
        local t = truncate(row[col] or '', max)
        shown = t .. string.rep(' ', widths[col] - vim.fn.strdisplaywidth(t))
      end
      if col > 1 then
        pos = pos + #sep
      end
      ranges[col] = { pos, pos + #shown }
      pos = pos + #shown
      parts[col] = shown
    end
    table.insert(out, (table.concat(parts, sep):gsub('%s+$', '')))
    if kind ~= 'dashes' then
      meta[#out] = { header = header, cells = row, ranges = ranges, is_header = kind == 'header' }
    end
  end
  if show_header then
    emit(header, 'header')
    emit(nil, 'dashes')
  end
  for _, row in ipairs(rows) do
    emit(row, 'row')
  end
end

local function is_block_end(line)
  return line == nil or line == '' or line:match('^%(%d+ rows? affected%)$')
end

--- Align result sets. Returns display lines plus `meta[i]` for each data/header line:
--- { header = {names}, cells = {full values}, ranges = {{start, stop}} (0-based bytes), is_header }
--- Handles sqlcmd output with headers (header line + dashes line) and without (e.g. -h -1,
--- or -y 0 which drops headers): then consecutive separator lines form a block named col1..N.
local function align_blocks(lines)
  local out, meta, i = {}, {}, 1
  while i <= #lines do
    local dashes = lines[i + 1]
    if dashes and dashes:find('-', 1, true) and dashes:match('^[%-' .. SEP .. ']+$') then
      local header = vim.split(lines[i], SEP, { plain = true })
      local rows, j = {}, i + 2
      while not is_block_end(lines[j]) do
        table.insert(rows, vim.split(lines[j], SEP, { plain = true }))
        j = j + 1
      end
      render_block(out, meta, header, rows, true)
      i = j
    elseif lines[i]:find(SEP, 1, true) then
      local rows, j = {}, i
      while not is_block_end(lines[j]) and lines[j]:find(SEP, 1, true) do
        table.insert(rows, vim.split(lines[j], SEP, { plain = true }))
        j = j + 1
      end
      local header = {}
      for c = 1, #rows[1] do
        header[c] = 'col' .. c
      end
      render_block(out, meta, header, rows, false)
      i = j
    else
      table.insert(out, lines[i])
      i = i + 1
    end
  end
  return out, meta
end

-- Cell actions -------------------------------------------------------------------
-- Results show cells truncated to `max_cell_width`; the full values are kept per result
-- (r.meta, keyed by line number) so these act on the complete value.

local function cell_at_cursor(r)
  local lnum, col = unpack(vim.api.nvim_win_get_cursor(0))
  local m = r and r.meta and r.meta[lnum]
  if not m then
    return nil
  end
  for c, range in ipairs(m.ranges) do
    local next_start = m.ranges[c + 1] and m.ranges[c + 1][1] or math.huge
    if col >= range[1] and col < next_start then
      return m, c
    end
  end
end

local function yank(text, what)
  vim.fn.setreg('"', text)
  pcall(vim.fn.setreg, '+', text)
  vim.notify(('sqlcmd: yanked %s (%d chars)'):format(what, #text))
end

local function json_value(v)
  if v == 'NULL' then
    return 'null'
  end
  if v:match('^%-?%d+%.?%d*$') and not v:match('^%-?0%d') then
    return v
  end
  if v:match('^%s*[%[{]') then
    local ok = pcall(vim.json.decode, v)
    if ok then
      return v -- embed valid JSON as-is
    end
  end
  return vim.json.encode(v)
end

function M._yank_cell(r)
  local m, c = cell_at_cursor(r)
  if not m then
    return vim.notify('sqlcmd: no cell under cursor', vim.log.levels.WARN)
  end
  yank(m.cells[c] or '', 'cell ' .. (m.header[c] or c))
end

function M._yank_row(r)
  local m = cell_at_cursor(r)
  if not m or m.is_header then
    return vim.notify('sqlcmd: no row under cursor', vim.log.levels.WARN)
  end
  local fields = {}
  for c, name in ipairs(m.header) do
    fields[#fields + 1] = ('%s: %s'):format(vim.json.encode(name), json_value(m.cells[c] or ''))
  end
  yank('{ ' .. table.concat(fields, ', ') .. ' }', 'row as JSON')
end

function M._open_cell(r)
  local m, c = cell_at_cursor(r)
  if not m then
    return vim.notify('sqlcmd: no cell under cursor', vim.log.levels.WARN)
  end
  local value = m.cells[c] or ''
  local ft, lines = 'text', nil
  if value:match('^%s*[%[{]') and pcall(vim.json.decode, value) then
    ft = 'json'
    if vim.fn.executable('jq') == 1 then
      local res = vim.system({ 'jq', '.' }, { stdin = value, text = true }):wait()
      if res.code == 0 then
        lines = vim.split(vim.trim(res.stdout), '\n', { plain = true })
      end
    end
  elseif value:match('^%s*<') then
    ft = 'xml'
  elseif value:match('^%s*[%[{]') then
    vim.notify(
      ('sqlcmd: value looks like JSON but does not parse (%d chars) - likely cut off by the sqlcmd -y limit (8000 in args)'):format(#value),
      vim.log.levels.WARN
    )
  end
  lines = lines or vim.split(value, '\n', { plain = true })

  vim.cmd('botright vnew')
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'wipe'
  pcall(vim.api.nvim_buf_set_name, buf, ('sqlcmd://cell/%d/%s/%d'):format(r.id, m.header[c] or c, buf))
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype = ft
  vim.keymap.set('n', 'q', '<cmd>close<cr>', { buffer = buf, desc = 'Close cell view' })
end

-- Result history ---------------------------------------------------------------
-- Every run gets its own buffer; the results split shows a clickable winbar of the
-- last `max_results` runs. Keys (only in result buffers):
--   [r / ]r  previous / next result      g1..g9  jump to result N
--   s        open current result in a vertical split (compare)
--   yc / yr  yank full cell / row as JSON   <CR>  open full cell value in a split
--   q        close window                <C-c>   cancel running query

local function result_of(buf)
  for i, r in ipairs(results) do
    if r.buf == buf then
      return r, i
    end
  end
end

local function is_valid_win(win)
  return win and vim.api.nvim_win_is_valid(win)
end

local function show_in(win, r)
  vim.api.nvim_win_set_buf(win, r.buf)
  vim.cmd.redrawstatus { bang = true }
end

local function goto_result(delta_or_index, absolute)
  local win = vim.api.nvim_get_current_win()
  local _, i = result_of(vim.api.nvim_win_get_buf(win))
  if not i then
    return
  end
  local target = absolute and delta_or_index or (i + delta_or_index)
  local r = results[target]
  if r then
    show_in(win, r)
  end
end

function M.winbar()
  local win = vim.g.statusline_winid
  local cur = vim.api.nvim_win_get_buf(win)
  local parts = {}
  for i, r in ipairs(results) do
    local hl = r.buf == cur and '%#TabLineSel#' or '%#TabLine#'
    local label = (r.running and '⏳ ' or '') .. r.label:gsub('%%', '%%%%')
    parts[#parts + 1] = ('%%%d@v:lua.SqlcmdResultClick@%s %d %s %%X'):format(r.id, hl, i, label)
  end
  return table.concat(parts, '%#TabLineFill# ') .. '%#TabLineFill#'
end

function _G.SqlcmdResultClick(id)
  for _, r in ipairs(results) do
    if r.id == id then
      -- clicking a winbar focuses its window first, so show it there
      return show_in(vim.api.nvim_get_current_win(), r)
    end
  end
end

local function setup_result_buf(buf)
  local map = function(lhs, rhs, desc)
    vim.keymap.set('n', lhs, rhs, { buffer = buf, desc = desc })
  end
  map('q', '<cmd>close<cr>', 'Close sqlcmd results')
  map('<C-c>', function()
    M.cancel()
  end, 'Cancel running sqlcmd query')
  map('[r', function()
    goto_result(-1)
  end, 'Previous sqlcmd result')
  map(']r', function()
    goto_result(1)
  end, 'Next sqlcmd result')
  for n = 1, 9 do
    map('g' .. n, function()
      goto_result(n, true)
    end, 'sqlcmd result ' .. n)
  end
  map('R', function()
    local r = result_of(buf)
    if not (r and r.raw) then
      return vim.notify('sqlcmd: no raw output for this result', vim.log.levels.WARN)
    end
    vim.cmd('botright vnew')
    local rb = vim.api.nvim_get_current_buf()
    vim.bo[rb].buftype = 'nofile'
    vim.bo[rb].bufhidden = 'wipe'
    vim.wo.wrap = false
    vim.wo.list = false
    pcall(vim.api.nvim_buf_set_name, rb, ('sqlcmd://raw/%d/%d'):format(r.id, rb))
    -- make the unit separator visible as ^_
    vim.api.nvim_buf_set_lines(rb, 0, -1, false, vim.tbl_map(function(l)
      return (l:gsub(SEP, '^_'))
    end, r.raw))
    vim.keymap.set('n', 'q', '<cmd>close<cr>', { buffer = rb, desc = 'Close raw view' })
  end, 'Show raw sqlcmd output (debug)')
  map('yc', function()
    M._yank_cell(result_of(buf))
  end, 'Yank full cell value')
  map('yr', function()
    M._yank_row(result_of(buf))
  end, 'Yank row as JSON')
  map('<CR>', function()
    M._open_cell(result_of(buf))
  end, 'Open full cell value in a split')
  map('s', function()
    vim.cmd 'rightbelow vsplit' -- inherits the winbar; ]r / [r work per window
  end, 'Open sqlcmd result in vertical split (compare)')
end

local function new_result(sql)
  local label = vim.trim(sql:gsub('%-%-[^\n]*', ''):gsub('%s+', ' '))
  if #label > 24 then
    label = label:sub(1, 23) .. '…'
  end
  local r = { id = next_id, label = label, buf = vim.api.nvim_create_buf(false, true) }
  next_id = next_id + 1
  vim.bo[r.buf].bufhidden = 'hide'
  vim.bo[r.buf].filetype = 'sqlcmd-result'
  pcall(vim.api.nvim_buf_set_name, r.buf, 'sqlcmd://results/' .. r.id)
  setup_result_buf(r.buf)
  table.insert(results, r)

  while #results > M.config.max_results do
    local old = table.remove(results, 1)
    for _, w in ipairs(vim.fn.win_findbuf(old.buf)) do
      vim.api.nvim_win_set_buf(w, results[1].buf)
    end
    pcall(vim.api.nvim_buf_delete, old.buf, { force = true })
  end
  return r
end

local function ensure_result_win()
  if is_valid_win(result_win) then
    return result_win
  end
  local cur = vim.api.nvim_get_current_win()
  vim.cmd(('botright %dsplit'):format(M.config.split_height))
  result_win = vim.api.nvim_get_current_win()
  vim.wo[result_win].wrap = false
  vim.wo[result_win].number = false
  vim.wo[result_win].relativenumber = false
  vim.wo[result_win].winbar = "%!v:lua.require'custom.sqlcmd'.winbar()"
  vim.api.nvim_set_current_win(cur)
  return result_win
end

local function set_lines(r, lines)
  vim.bo[r.buf].modifiable = true
  vim.api.nvim_buf_set_lines(r.buf, 0, -1, false, lines)
  vim.bo[r.buf].modifiable = false
  for _, w in ipairs(vim.fn.win_findbuf(r.buf)) do
    vim.api.nvim_win_set_cursor(w, { 1, 0 })
  end
end

--- Append lines to a result buffer, following the tail in windows whose cursor is at the end.
local function append_lines(r, lines)
  if not vim.api.nvim_buf_is_valid(r.buf) then
    return
  end
  local count = vim.api.nvim_buf_line_count(r.buf)
  local cur = vim.api.nvim_get_current_win()
  local follow = {}
  for _, w in ipairs(vim.fn.win_findbuf(r.buf)) do
    if w ~= cur or vim.api.nvim_win_get_cursor(w)[1] >= count then
      follow[#follow + 1] = w
    end
  end
  vim.bo[r.buf].modifiable = true
  vim.api.nvim_buf_set_lines(r.buf, -1, -1, false, lines)
  vim.bo[r.buf].modifiable = false
  for _, w in ipairs(follow) do
    vim.api.nvim_win_set_cursor(w, { vim.api.nvim_buf_line_count(r.buf), 0 })
  end
end

local function execute(sql, conn)
  if running then
    return vim.notify('sqlcmd: a query is already running (<leader>xk / :SqlCancel to stop it)', vim.log.levels.WARN)
  end

  local tmp = vim.fn.tempname() .. '.sql'
  vim.fn.writefile(vim.split(sql, '\n', { plain = true }), tmp)

  local cmd, env = M.build_cmd(conn, vim.list_extend(vim.deepcopy(M.config.args), { '-i', tmp }), { prompt = true })
  if not cmd then
    os.remove(tmp)
    return vim.notify('sqlcmd: no password given, cancelled', vim.log.levels.WARN)
  end

  local started = vim.uv.hrtime()
  local r = new_result(sql)
  r.running = true
  set_lines(r, { ('-- running on %s ...  (<C-c> to stop)'):format(conn_label(conn)) })
  show_in(ensure_result_win(), r)

  local job = { conn = conn, result = r }
  running = job

  -- Stream output as it arrives (stdout and stderr interleaved in arrival order), so
  -- PRINT / RAISERROR ... WITH NOWAIT show up live. Re-render aligned when done.
  local output, partial = {}, ''
  local function on_data(err, data)
    if err or not data then
      return
    end
    vim.schedule(function()
      local text = partial .. data:gsub('\r', '')
      local lines = vim.split(text, '\n', { plain = true })
      partial = table.remove(lines) -- last piece may be an incomplete line
      if #lines == 0 then
        return
      end
      vim.list_extend(output, lines)
      append_lines(r, vim.tbl_map(function(l)
        return (l:gsub(SEP, ' | '))
      end, lines))
    end)
  end

  job.proc = vim.system(cmd, { text = true, env = env, stdout = on_data, stderr = on_data }, function(res)
    vim.schedule(function()
      running = nil
      r.running = false
      os.remove(tmp)
      if partial ~= '' then
        table.insert(output, partial)
      end
      local ms = math.floor((vim.uv.hrtime() - started) / 1e6)
      local body = vim.split(table.concat(output, '\n'):gsub('%s+$', ''), '\n', { plain = true })
      r.raw = vim.deepcopy(body)
      if M.config.align then
        body, r.meta = align_blocks(body)
        -- meta is keyed by body line; shift past the 2 header lines added below
        local shifted = {}
        for lnum, m in pairs(r.meta) do
          shifted[lnum + 2] = m
        end
        r.meta = shifted
      end
      local header = ('-- %s | %d ms | exit %d%s'):format(conn_label(conn), ms, res.code,
        job.cancelled and ' | CANCELLED' or '')
      if vim.api.nvim_buf_is_valid(r.buf) then
        set_lines(r, vim.list_extend({ header, '' }, body))
      end
      if res.code == 0 and not job.cancelled then
        require('custom.sqlcmd_schema').load(conn, function() end) -- warm completion cache
      end
      vim.cmd.redrawstatus { bang = true }
    end)
  end)
end

--- Cancel the running query: SIGINT makes sqlcmd send a TDS attention (server aborts the
--- batch and rolls back the open transaction). Escalate to SIGKILL if it doesn't exit;
--- the dropped connection also makes the server roll back.
function M.cancel()
  local job = running
  if not job then
    return vim.notify('sqlcmd: nothing running')
  end
  job.cancelled = true
  job.proc:kill('sigint')
  vim.notify('sqlcmd: cancelling...')
  vim.defer_fn(function()
    if running == job then
      vim.notify('sqlcmd: still running after 5s, killing the client', vim.log.levels.WARN)
      job.proc:kill('sigkill')
    end
  end, 5000)
end

--- Run `sql` (string). Resolves the connection and confirms writes if needed.
function M.run(sql, bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not sql or sql:match('^%s*$') then
    return vim.notify('sqlcmd: nothing to run', vim.log.levels.WARN)
  end
  if vim.fn.executable('sqlcmd') == 0 then
    return vim.notify('sqlcmd: executable not found', vim.log.levels.ERROR)
  end

  resolve_connection(bufnr, function(conn)
    if not conn then
      return
    end
    local reason
    if conn.confirm then
      reason = 'connection is marked confirm'
    elseif M.config.confirm_writes then
      local kw = find_write(sql)
      reason = kw and ('query contains ' .. kw:upper()) or nil
    end
    if reason then
      local choice = vim.fn.confirm(('Run on %s?\n(%s)'):format(conn_label(conn), reason), '&Yes\n&No', 2, 'Warning')
      if choice ~= 1 then
        return vim.notify('sqlcmd: cancelled')
      end
    end
    execute(sql, conn)
  end)
end

local function get_range_text(bufnr, line1, line2)
  return table.concat(vim.api.nvim_buf_get_lines(bufnr, line1 - 1, line2, false), '\n')
end

local function get_visual_text()
  local mode = vim.fn.mode()
  local lines = vim.fn.getregion(vim.fn.getpos('v'), vim.fn.getpos('.'), { type = mode })
  vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'nx', false)
  return table.concat(lines, '\n')
end

function M.setup(opts)
  M.config = vim.tbl_deep_extend('force', M.config, opts or {})

  vim.api.nvim_create_user_command('SqlRun', function(o)
    local bufnr = vim.api.nvim_get_current_buf()
    local line1, line2 = o.line1, o.line2
    if o.range == 0 then
      line1, line2 = 1, vim.api.nvim_buf_line_count(bufnr)
    end
    M.run(get_range_text(bufnr, line1, line2), bufnr)
  end, { range = true, desc = 'Run range (or whole buffer) through sqlcmd' })

  vim.api.nvim_create_user_command('SqlCancel', function()
    M.cancel()
  end, { desc = 'Cancel the running sqlcmd query' })

  vim.api.nvim_create_user_command('SqlConn', function()
    M.pick_connection()
  end, { desc = 'Pick sqlcmd connection for this session' })

  vim.api.nvim_create_autocmd('FileType', {
    pattern = 'sql',
    group = vim.api.nvim_create_augroup('custom-sqlcmd', { clear = true }),
    callback = function(ev)
      local map = function(mode, lhs, rhs, desc)
        vim.keymap.set(mode, lhs, rhs, { buffer = ev.buf, desc = desc })
      end
      map('x', '<leader>x', function()
        M.run(get_visual_text(), ev.buf)
      end, 'E[x]ecute selection with sqlcmd')
      map('n', '<leader>xx', function()
        -- current paragraph = statement under cursor
        local s, e = vim.fn.line("'{"), vim.fn.line("'}")
        M.run(get_range_text(ev.buf, s, e), ev.buf)
      end, 'E[x]ecute paragraph with sqlcmd')
      map('n', '<leader>xf', '<cmd>SqlRun<cr>', 'E[x]ecute whole [f]ile with sqlcmd')
      map('n', '<leader>xc', '<cmd>SqlConn<cr>', 'sqlcmd [c]onnection')
      map('n', '<leader>xk', '<cmd>SqlCancel<cr>', 'sqlcmd [k]ill running query')
      map('n', '<leader>xr', '<cmd>SqlSchemaRefresh<cr>', 'sqlcmd [r]efresh schema cache')
      map('n', '<leader>xt', function()
        require('custom.sqlcmd_inspect').pick()
      end, 'sqlcmd browse [t]ables')
      local map_k = function()
        map('n', 'K', function()
          require('custom.sqlcmd_inspect').hover()
        end, 'Describe table under cursor (falls back to LSP hover)')
      end
      map_k()
      -- LspAttach (kickstart lsp.lua) maps K to vim.lsp.buf.hover after FileType; take it back.
      vim.api.nvim_create_autocmd('LspAttach', {
        buffer = ev.buf,
        callback = function()
          vim.schedule(map_k)
        end,
      })
      -- header is finished once the file is saved: warm the completion cache then
      vim.api.nvim_create_autocmd('BufWritePost', {
        buffer = ev.buf,
        callback = function()
          local c = M.current_connection(ev.buf)
          if c and c.database and c.database ~= '' then
            require('custom.sqlcmd_schema').load(c, function() end)
          end
        end,
      })
      -- :SqlSchemaRefresh (completion itself is the blink source custom.sqlcmd_blink)
      if not M._schema_registered then
        M._schema_registered = true
        require('custom.sqlcmd_schema').setup()
      end
    end,
  })
end

M._internal = { find_write = find_write, align_blocks = align_blocks }

return M
