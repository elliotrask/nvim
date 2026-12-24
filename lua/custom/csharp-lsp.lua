-- Custom C# Language Server with dynamic version selection
local M = {}

-- Cache for .NET version detection to avoid repeated file system calls
local version_cache = {}

-- Function to detect .NET version from project files (optimized)
local function get_dotnet_version(root_dir)
  -- Check cache first
  if version_cache[root_dir] then
    return version_cache[root_dir]
  end

  local global_json_path = root_dir .. '/global.json'

  -- Check global.json first (fastest)
  if vim.fn.filereadable(global_json_path) == 1 then
    local global_json = vim.fn.readfile(global_json_path)
    local content = table.concat(global_json, '\n')
    local version = content:match '"version"%s*:%s*"([^"]+)"'
    if version then
      local major = tonumber(version:match '^(%d+)')
      version_cache[root_dir] = major
      return major
    end
  end

  -- Only search immediate subdirectories, not recursive (much faster)
  local immediate_csproj = vim.fn.glob(root_dir .. '/*.csproj', true, true)
  local one_level_csproj = vim.fn.glob(root_dir .. '/*/*.csproj', true, true)

  -- Combine and limit search to first few non-test projects
  local csproj_files = {}
  vim.list_extend(csproj_files, immediate_csproj)
  vim.list_extend(csproj_files, one_level_csproj)

  -- Check only first few non-test .csproj files for speed
  local checked = 0
  for _, csproj_path in ipairs(csproj_files) do
    if checked >= 3 then
      break
    end -- Limit to first 3 projects for speed

    -- Skip test projects for version detection
    if not csproj_path:match '%.Tests?/' and not csproj_path:match '%.Tests?%.csproj$' then
      if vim.fn.filereadable(csproj_path) == 1 then
        -- Read only first 20 lines for performance
        local csproj_content = vim.fn.readfile(csproj_path, '', 20)
        local content = table.concat(csproj_content, '\n')
        local target_framework = content:match '<TargetFramework>net(%d+)'
        if target_framework then
          local version = tonumber(target_framework)
          version_cache[root_dir] = version
          return version
        end
      end
      checked = checked + 1
    end
  end

  -- Default to latest if can't determine
  version_cache[root_dir] = 10
  return 10
end

-- Function to install and backup C# LSP 0.20.0 version
local function ensure_csharp_020_exists()
  local backup_dir = vim.fn.stdpath 'config' .. '/lsp-servers/csharp-ls-0.20.0'
  local backup_path = backup_dir .. '/csharp-ls'

  if vim.fn.executable(backup_path) == 1 then
    return backup_path -- Already exists
  end

  print '[C# LSP] Installing csharp-language-server@0.20.0 for .NET 9 projects...'

  local install_cmd = 'nvim --headless -c "MasonInstall csharp-language-server@0.20.0" -c "qa!"'
  local install_result = vim.fn.system(install_cmd)

  if vim.v.shell_error ~= 0 then
    print('[C# LSP] Failed to install csharp-language-server@0.20.0: ' .. install_result)
    return nil
  end

  -- Create backup directory
  vim.fn.mkdir(backup_dir, 'p')

  -- Copy the installed version to backup location (use /. to include dotfiles like .store/)
  local mason_package_dir = vim.fn.stdpath 'data' .. '/mason/packages/csharp-language-server'
  local copy_cmd = string.format('cp -rp "%s/." "%s/"', mason_package_dir, backup_dir)
  local copy_result = vim.fn.system(copy_cmd)

  if vim.v.shell_error ~= 0 then
    print('[C# LSP] Failed to backup csharp-language-server@0.20.0: ' .. copy_result)
    return nil
  end

  -- Now reinstall the latest version
  local reinstall_cmd = 'nvim --headless -c "MasonInstall csharp-language-server" -c "qa!"'
  vim.fn.system(reinstall_cmd)

  print '[C# LSP] Successfully installed and backed up csharp-language-server@0.20.0'
  return backup_path
end

-- Function to install and backup C# LSP 0.10.0 version
local function ensure_csharp_010_exists()
  local backup_dir = vim.fn.stdpath 'config' .. '/lsp-servers/csharp-ls-0.10.0'
  local backup_path = backup_dir .. '/csharp-ls'

  if vim.fn.executable(backup_path) == 1 then
    return backup_path -- Already exists
  end

  print '[C# LSP] Installing csharp-language-server@0.10.0 for .NET 7 projects...'

  -- Install 0.10.0 version via Mason
  local install_cmd = 'nvim --headless -c "MasonInstall csharp-language-server@0.10.0" -c "qa!"'
  local install_result = vim.fn.system(install_cmd)

  if vim.v.shell_error ~= 0 then
    print('[C# LSP] Failed to install csharp-language-server@0.10.0: ' .. install_result)
    return nil
  end

  -- Create backup directory
  vim.fn.mkdir(backup_dir, 'p')

  -- Copy the installed version to backup location (use /. to include dotfiles like .store/)
  local mason_package_dir = vim.fn.stdpath 'data' .. '/mason/packages/csharp-language-server'
  local copy_cmd = string.format('cp -rp "%s/." "%s/"', mason_package_dir, backup_dir)
  local copy_result = vim.fn.system(copy_cmd)

  if vim.v.shell_error ~= 0 then
    print('[C# LSP] Failed to backup csharp-language-server@0.10.0: ' .. copy_result)
    return nil
  end

  -- Now reinstall the latest version
  local reinstall_cmd = 'nvim --headless -c "MasonInstall csharp-language-server" -c "qa!"'
  vim.fn.system(reinstall_cmd)

  print '[C# LSP] Successfully installed and backed up csharp-language-server@0.10.0'
  return backup_path
end

-- Function to get the appropriate C# LSP command
local function get_csharp_cmd(root_dir)
  local dotnet_version = get_dotnet_version(root_dir)
  local mason_bin = vim.fn.stdpath 'data' .. '/mason/bin'

  if dotnet_version <= 7 then
    -- Use backed up 0.10.0 version for .NET 7 and below
    local backup_path = ensure_csharp_010_exists()
    if backup_path then
      return { backup_path }
    else
      print('[C# LSP] Warning: Could not install 0.10.0 version, using Mason version for .NET ' .. dotnet_version)
      return { mason_bin .. '/csharp-ls' }
    end
  elseif dotnet_version <= 9 then
    -- Use backed up 0.20.0 version for .NET 8-9 (latest LSP requires .NET 10+)
    local backup_path = ensure_csharp_020_exists()
    if backup_path then
      return { backup_path }
    else
      print('[C# LSP] Warning: Could not install 0.20.0 version, using Mason version for .NET ' .. dotnet_version)
      return { mason_bin .. '/csharp-ls' }
    end
  else
    -- Use latest version from Mason for .NET 10+
    return { mason_bin .. '/csharp-ls' }
  end
end

-- Setup function to configure the C# LSP
function M.setup()
  local configs = require 'lspconfig.configs'

  -- Disable the built-in csharp_ls to avoid conflicts
  if not configs.csharp_ls then
    configs.csharp_ls = {
      default_config = {
        cmd = { 'true' }, -- Dummy command that does nothing
        filetypes = {}, -- No filetypes so it never starts
      },
    }
  end

  if not configs.csharp_ls_dynamic then
    configs.csharp_ls_dynamic = {
      default_config = {
        cmd = { vim.fn.stdpath 'data' .. '/mason/bin/csharp-ls' }, -- Default fallback
        filetypes = { 'cs' },
        -- Look for .sln first, then .csproj, then global.json
        root_dir = require('lspconfig.util').root_pattern('*.sln', '*.csproj', 'global.json'),
        settings = {},
        on_new_config = function(new_config, new_root_dir)
          new_config.cmd = get_csharp_cmd(new_root_dir)
        end,
      },
    }
  end
  require('lspconfig').csharp_ls_dynamic.setup {
    handlers = {
      ['textDocument/publishDiagnostics'] = function(err, result, ctx, config)
        if result and result.diagnostics and #result.diagnostics > 50 then
          result.diagnostics = vim.list_slice(result.diagnostics, 1, 50)
        end
        vim.lsp.diagnostic.on_publish_diagnostics(err, result, ctx, config)
      end,
    },
  }
end

return M

