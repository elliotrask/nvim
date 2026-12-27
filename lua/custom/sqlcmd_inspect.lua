-- Inspect tables from the cached schema: hover (K) and a Telescope picker.
local sqlcmd = require 'custom.sqlcmd'
local schema = require 'custom.sqlcmd_schema'

local M = {}

--- Lines describing a table: aligned PK / name / type / null columns.
function M.describe_lines(t)
  local lines = { ('%s.%s%s  (%d columns)'):format(t.schema, t.name, t.view and '  [view]' or '', #t.columns), '' }
  local wn, wt = 0, 0
  for _, c in ipairs(t.columns) do
    wn, wt = math.max(wn, #c.name), math.max(wt, #c.type)
  end
  for _, c in ipairs(t.columns) do
    lines[#lines + 1] = ('%s %-' .. wn .. 's  %-' .. wt .. 's  %s'):format(c.pk and '🔑' or '  ', c.name, c.type, c.nullable and 'null' or 'not null')
  end
  return lines
end

local function with_schema(cb)
  local conn = sqlcmd.current_connection(0)
  if not (conn and conn.database) then
    return vim.notify('sqlcmd: no connection/database (use <leader>xc or a header comment)', vim.log.levels.WARN)
  end
  schema.load(conn, function(data)
    if data.needs_password then
      return vim.notify('sqlcmd: run a query first so the password is known, then try again', vim.log.levels.WARN)
    end
    if data.failed then
      return vim.notify('sqlcmd: schema fetch failed (see the earlier error); <leader>xr to retry', vim.log.levels.WARN)
    end
    cb(data)
  end)
end

local function highlight(buf)
  vim.api.nvim_buf_call(buf, function()
    vim.fn.matchadd('Title', [[\%1l.*]])
    vim.fn.matchadd('Comment', [[\<\(not \)\?null$]])
    vim.fn.matchadd('Type', [[\s\zs\w\+\((\w\+)\)\?\ze\s\+\(not \)\?null$]])
  end)
end

--- K: describe table/alias under cursor, fall back to LSP hover.
function M.hover()
  local word = vim.fn.expand('<cWORD>'):match('[%w_%.%[%]$]+') or ''
  local cur = vim.api.nvim_get_current_buf()
  with_schema(function(data)
    -- try "schema.table", then the part under the cursor, then alias resolution
    local t = schema.resolve_table(data.tables, word, cur) or schema.resolve_table(data.tables, vim.fn.expand '<cword>', cur)
    if not t then
      if #vim.lsp.get_clients { bufnr = cur, method = 'textDocument/hover' } > 0 then
        return vim.lsp.buf.hover()
      end
      return vim.notify(
        ("sqlcmd: no table/alias '%s' in cache (%d tables cached; <leader>xr to refresh)"):format(word, vim.tbl_count(data.tables)),
        vim.log.levels.INFO
      )
    end
    local buf = vim.lsp.util.open_floating_preview(M.describe_lines(t), 'text', { border = 'rounded', focus_id = 'sqlcmd-describe' })
    highlight(buf)
  end)
end

local function select_top(t, n)
  sqlcmd.run(('SELECT TOP %d * FROM [%s].[%s];'):format(n or 100, t.schema, t.name))
end

--- Telescope picker over all tables, preview shows columns.
function M.pick()
  with_schema(function(data)
    local pickers, finders, previewers = require 'telescope.pickers', require 'telescope.finders', require 'telescope.previewers'
    local actions, state = require 'telescope.actions', require 'telescope.actions.state'
    local list = vim.tbl_values(data.tables)
    table.sort(list, function(a, b)
      return (a.schema .. '.' .. a.name):lower() < (b.schema .. '.' .. b.name):lower()
    end)
    local origin_win = vim.api.nvim_get_current_win()

    pickers
      .new({}, {
        prompt_title = 'Tables  (<CR> insert, <C-s> select top 100)',
        finder = finders.new_table {
          results = list,
          entry_maker = function(t)
            local full = t.schema .. '.' .. t.name
            return { value = t, display = full .. (t.view and '  [view]' or ''), ordinal = full }
          end,
        },
        sorter = require('telescope.config').values.generic_sorter {},
        previewer = previewers.new_buffer_previewer {
          title = 'Columns',
          define_preview = function(self, entry)
            vim.api.nvim_buf_set_lines(self.state.bufnr, 0, -1, false, M.describe_lines(entry.value))
            highlight(self.state.bufnr)
          end,
        },
        attach_mappings = function(bufnr, map)
          actions.select_default:replace(function()
            local t = state.get_selected_entry().value
            actions.close(bufnr)
            vim.api.nvim_set_current_win(origin_win)
            vim.api.nvim_put({ t.schema == 'dbo' and t.name or (t.schema .. '.' .. t.name) }, 'c', true, true)
          end)
          map({ 'i', 'n' }, '<C-s>', function()
            local t = state.get_selected_entry().value
            actions.close(bufnr)
            vim.api.nvim_set_current_win(origin_win)
            select_top(t)
          end)
          return true
        end,
      })
      :find()
  end)
end

return M
