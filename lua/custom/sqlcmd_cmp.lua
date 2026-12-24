-- nvim-cmp source: tables/columns from the current sqlcmd connection.
-- Schema is fetched once per server/db, cached in memory and on disk
-- (stdpath('cache')/sqlcmd/*.json). :SqlSchemaRefresh refetches.
local sqlcmd = require 'custom.sqlcmd'

local M = {}
local cache = {} -- key -> { tables = { ['schema.table'] = { schema=, name=, columns = { {name, type} } } } }
local loading = {} -- key -> list of waiting callbacks
local failed_at = {} -- key -> os.time() of last failed fetch (failures aren't cached)
local RETRY_AFTER = 30 -- seconds

-- Hand an empty result to everyone waiting, without caching it.
local function fail(key)
  failed_at[key] = os.time()
  local waiting = loading[key] or {}
  loading[key] = nil
  for _, w in ipairs(waiting) do
    w { tables = {}, failed = true }
  end
end

local cache_dir = vim.fn.stdpath 'cache' .. '/sqlcmd'

local function key_for(conn)
  return (conn.server .. '_' .. (conn.database or 'default')):gsub('[^%w%._-]', '_')
end

local CACHE_VERSION = 2

local QUERY = [[
SET NOCOUNT ON;
SELECT c.TABLE_SCHEMA, c.TABLE_NAME, c.COLUMN_NAME, c.DATA_TYPE, t.TABLE_TYPE,
  c.IS_NULLABLE, ISNULL(CAST(c.CHARACTER_MAXIMUM_LENGTH AS varchar(20)), ''),
  CASE WHEN EXISTS (
    SELECT 1 FROM INFORMATION_SCHEMA.TABLE_CONSTRAINTS tc
    JOIN INFORMATION_SCHEMA.KEY_COLUMN_USAGE k
      ON k.CONSTRAINT_NAME = tc.CONSTRAINT_NAME AND k.TABLE_SCHEMA = tc.TABLE_SCHEMA
    WHERE tc.CONSTRAINT_TYPE = 'PRIMARY KEY'
      AND k.TABLE_SCHEMA = c.TABLE_SCHEMA AND k.TABLE_NAME = c.TABLE_NAME AND k.COLUMN_NAME = c.COLUMN_NAME
  ) THEN 1 ELSE 0 END
FROM INFORMATION_SCHEMA.COLUMNS c
JOIN INFORMATION_SCHEMA.TABLES t ON t.TABLE_SCHEMA = c.TABLE_SCHEMA AND t.TABLE_NAME = c.TABLE_NAME
ORDER BY c.TABLE_SCHEMA, c.TABLE_NAME, c.ORDINAL_POSITION;
]]

local function parse(stdout)
  local tables = {}
  for line in stdout:gmatch '[^\r\n]+' do
    local f = vim.split(line, '|', { plain = true })
    if #f == 8 then
      local schema, tname, col, dtype, ttype, nullable, maxlen, pk = unpack(f)
      if maxlen == '-1' then
        dtype = dtype .. '(max)'
      elseif maxlen ~= '' then
        dtype = dtype .. '(' .. maxlen .. ')'
      end
      local full = schema .. '.' .. tname
      tables[full] = tables[full] or { schema = schema, name = tname, view = ttype == 'VIEW', columns = {} }
      table.insert(tables[full].columns, { name = col, type = dtype, nullable = nullable == 'YES', pk = pk == '1' })
    end
  end
  return tables
end

local function finish(key, data)
  cache[key] = data
  for _, cb in ipairs(loading[key] or {}) do
    cb(data)
  end
  loading[key] = nil
end

local function read_disk(key)
  local file = cache_dir .. '/' .. key .. '.json'
  if vim.fn.filereadable(file) == 1 then
    local ok, data = pcall(vim.json.decode, table.concat(vim.fn.readfile(file), '\n'))
    if ok and data and data.tables and data.version == CACHE_VERSION then
      return data
    end
  end
end

--- Cached schema (memory, then disk) without ever touching the database.
function M.peek(conn)
  local key = key_for(conn)
  if not cache[key] then
    cache[key] = read_disk(key)
  end
  return cache[key]
end

function M.load(conn, cb, force)
  local key = key_for(conn)
  if cache[key] and not force then
    return cb(cache[key])
  end
  if loading[key] then
    return table.insert(loading[key], cb)
  end
  if not force and failed_at[key] and os.time() - failed_at[key] < RETRY_AFTER then
    return cb { tables = {}, failed = true }
  end
  loading[key] = { cb }

  local file = cache_dir .. '/' .. key .. '.json'
  if not force then
    local data = read_disk(key)
    if data then
      return finish(key, data)
    end
  end

  -- never prompt from completion; a password is available once you've run a query
  local cmd, env = sqlcmd.build_cmd(conn, { '-h', '-1', '-W', '-s', '|', '-w', '65535', '-Q', QUERY })
  if not cmd then
    -- not cached: retried after the first query supplies a password
    local waiting = loading[key]
    loading[key] = nil
    for _, w in ipairs(waiting) do
      w { tables = {}, needs_password = true }
    end
    return
  end
  vim.notify('sqlcmd: fetching schema for ' .. conn.server .. '/' .. (conn.database or ''))
  vim.system(cmd, { text = true, env = env }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        vim.notify(
          ('sqlcmd: schema fetch failed (retrying in %ds, or <leader>xr)\n%s'):format(RETRY_AFTER, vim.trim((res.stdout or '') .. (res.stderr or ''))),
          vim.log.levels.ERROR
        )
        return fail(key)
      end
      failed_at[key] = nil
      local data = { version = CACHE_VERSION, fetched = os.time(), tables = parse(res.stdout or '') }
      vim.fn.mkdir(cache_dir, 'p')
      vim.fn.writefile({ vim.json.encode(data) }, file)
      vim.notify(('sqlcmd: cached %d tables'):format(vim.tbl_count(data.tables)))
      finish(key, data)
    end)
  end)
end

-- Find the table an alias/name refers to, by scanning FROM/JOIN clauses in the buffer.
local function resolve_table(tables, ident, bufnr)
  ident = ident:lower():gsub('[%[%]]', '')
  -- direct table name (with or without schema)
  for full, t in pairs(tables) do
    if full:lower() == ident or t.name:lower() == ident then
      return t
    end
  end
  local text = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), '\n'):gsub('[%[%]]', '')
  for ref, alias in text:gmatch '[%s,][Ff][Rr][Oo][Mm]%s+([%w_%.]+)%s+[Aa]?[Ss]?%s*([%w_]+)' do
    if alias:lower() == ident then
      return resolve_table(tables, ref, bufnr)
    end
  end
  for ref, alias in text:gmatch '[Jj][Oo][Ii][Nn]%s+([%w_%.]+)%s+[Aa]?[Ss]?%s*([%w_]+)' do
    if alias:lower() == ident then
      return resolve_table(tables, ref, bufnr)
    end
  end
end

M.resolve_table = resolve_table

local source = {}

function source.new()
  return setmetatable({}, { __index = source })
end

function source:is_available()
  local c = vim.bo.filetype == 'sql' and sqlcmd.current_connection(0)
  return c and c.database ~= nil and c.database ~= '' or false
end

function source:get_trigger_characters()
  return { '.' }
end

function source:get_keyword_pattern()
  return [[\k\+]]
end

function source:complete(params, callback)
  local conn = sqlcmd.current_connection(0)
  if not conn then
    return callback {}
  end
  local bufnr = vim.api.nvim_get_current_buf()
  local before = params.context.cursor_before_line
  local kinds = require('cmp.types').lsp.CompletionItemKind

  -- Completion never fetches: the header may still be half-typed. Fetches happen on save,
  -- after a successful query, or via <leader>xr / <leader>xt / K.
  local data = M.peek(conn)
  if not data then
    return callback {}
  end
  do
    local items = {}
    local qualifier = before:match '([%w_%[%]]+)%.[%w_]*$'
    if qualifier then
      local q = qualifier:lower():gsub('[%[%]]', '')
      -- schema.  -> tables in that schema
      for _, t in pairs(data.tables) do
        if t.schema:lower() == q then
          table.insert(items, { label = t.name, kind = t.view and kinds.Interface or kinds.Class, detail = t.schema })
        end
      end
      -- alias. / table.  -> columns
      if #items == 0 then
        local t = resolve_table(data.tables, qualifier, bufnr)
        for _, c in ipairs(t and t.columns or {}) do
          table.insert(items, { label = c.name, kind = kinds.Field, detail = c.type .. '  (' .. t.name .. ')' })
        end
      end
    else
      for full, t in pairs(data.tables) do
        local cols = {}
        for _, c in ipairs(t.columns) do
          table.insert(cols, ('- %s `%s`'):format(c.name, c.type))
        end
        table.insert(items, {
          label = t.name,
          filterText = t.name,
          insertText = t.schema == 'dbo' and t.name or full,
          kind = t.view and kinds.Interface or kinds.Class,
          detail = full .. (t.view and ' (view)' or ''),
          documentation = { kind = 'markdown', value = table.concat(cols, '\n') },
        })
      end
    end
    callback { items = items, isIncomplete = false }
  end
end

function M.setup()
  local ok, cmp = pcall(require, 'cmp')
  if not ok then
    return
  end
  cmp.register_source('sqlcmd', source.new())
  cmp.setup.filetype('sql', {
    sources = cmp.config.sources({ { name = 'sqlcmd' }, { name = 'nvim_lsp' }, { name = 'luasnip' } }, { { name = 'path' } }),
  })

  vim.api.nvim_create_user_command('SqlSchemaRefresh', function()
    local conn = sqlcmd.current_connection(0)
    if not conn then
      return vim.notify('sqlcmd: no connection (use :SqlConn)', vim.log.levels.WARN)
    end
    M.load(conn, function() end, true)
  end, { desc = 'Refetch table/column cache for current sqlcmd connection' })
end

return M
