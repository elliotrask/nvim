-- blink.cmp source: tables/columns from the current sqlcmd connection (data: sqlcmd_schema.lua).
-- Registered in lua/custom/plugins/blink.lua for filetype sql.
local sqlcmd = require 'custom.sqlcmd'
local schema = require 'custom.sqlcmd_schema'

local source = {}

function source.new()
  return setmetatable({}, { __index = source })
end

function source:enabled()
  local c = vim.bo.filetype == 'sql' and sqlcmd.current_connection(0)
  return c and c.database ~= nil and c.database ~= '' or false
end

function source:get_trigger_characters()
  return { '.' }
end

function source:get_completions(ctx, callback)
  local done = function(items)
    callback { items = items, is_incomplete_forward = false, is_incomplete_backward = false }
  end
  local conn = sqlcmd.current_connection(ctx.bufnr)
  -- Completion never fetches: the header may still be half-typed. Fetches happen on save,
  -- after a successful query, or via <leader>xr / <leader>xt / K.
  local data = conn and schema.peek(conn)
  if not data then
    return done {}
  end
  local kinds = require('blink.cmp.types').CompletionItemKind
  local before = ctx.line:sub(1, ctx.cursor[2])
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
      local t = schema.resolve_table(data.tables, qualifier, ctx.bufnr)
      for _, c in ipairs(t and t.columns or {}) do
        table.insert(items, { label = c.name, kind = kinds.Field, detail = c.type .. '  (' .. t.name .. ')' })
      end
    end
  else
    -- "schema.table" contains a dot, so replace the typed word explicitly instead of letting blink guess
    local line = ctx.cursor[1] - 1
    local range = {
      start = { line = line, character = ctx.bounds.start_col - 1 },
      ['end'] = { line = line, character = ctx.bounds.start_col - 1 + ctx.bounds.length },
    }
    for full, t in pairs(data.tables) do
      local cols = {}
      for _, c in ipairs(t.columns) do
        table.insert(cols, ('- %s `%s`'):format(c.name, c.type))
      end
      table.insert(items, {
        label = t.name,
        filterText = t.name,
        textEdit = { newText = t.schema == 'dbo' and t.name or full, range = range },
        kind = t.view and kinds.Interface or kinds.Class,
        detail = full .. (t.view and ' (view)' or ''),
        documentation = { kind = 'markdown', value = table.concat(cols, '\n') },
      })
    end
  end
  done(items)
end

return source
