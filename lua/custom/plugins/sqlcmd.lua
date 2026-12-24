-- Local module (lua/custom/sqlcmd.lua), not a real plugin; set it up here so it lives with the other specs.
require('custom.sqlcmd').setup {
  confirm_writes = true,
  connections = {
    -- { name = 'dev', server = 'myserver-dev.database.windows.net', database = 'mydb' },
    -- { name = 'prod', server = 'myserver.database.windows.net', database = 'mydb', confirm = true },
  },
}

return {}
