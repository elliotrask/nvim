local M = {}
-- Lua implementation of PHP scandir function
function M.scandir(directory)
  local i, t, popen = 0, {}, io.popen
  local pfile = popen('find ' .. directory .. ' -mindepth 0 -maxdepth 1 -type d')
  if not pfile then
    return nil
  end
  for filename in pfile:lines() do
    i = i + 1
    t[i] = filename
  end
  return t
end

vim.api.nvim_create_user_command('Scandir', function(args)
  M.scandir(args['args'])
end, { nargs = 1 })

return M
