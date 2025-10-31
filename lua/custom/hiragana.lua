local M = {}

-- Load ASCII art
local ascii_art = require('custom.hiragana_ascii')

-- Calculate max ASCII art height for consistent window size
local max_art_height = 0
for _, art in pairs(ascii_art) do
  if #art > max_art_height then
    max_art_height = #art
  end
end

-- Pre-calculate max width for each character's ASCII art
local art_max_widths = {}
for roma, art in pairs(ascii_art) do
  local max_width = 0
  for _, art_line in ipairs(art) do
    local art_width = vim.fn.strwidth(art_line)
    if art_width > max_width then
      max_width = art_width
    end
  end
  art_max_widths[roma] = max_width
end

-- Complete hiragana table with romanization
local hiragana_table = {
  { char = 'あ', roma = 'a' },
  { char = 'い', roma = 'i' },
  { char = 'う', roma = 'u' },
  { char = 'え', roma = 'e' },
  { char = 'お', roma = 'o' },
  { char = 'か', roma = 'ka' },
  { char = 'き', roma = 'ki' },
  { char = 'く', roma = 'ku' },
  { char = 'け', roma = 'ke' },
  { char = 'こ', roma = 'ko' },
  { char = 'さ', roma = 'sa' },
  { char = 'し', roma = 'shi' },
  { char = 'す', roma = 'su' },
  { char = 'せ', roma = 'se' },
  { char = 'そ', roma = 'so' },
  { char = 'た', roma = 'ta' },
  { char = 'ち', roma = 'chi' },
  { char = 'つ', roma = 'tsu' },
  { char = 'て', roma = 'te' },
  { char = 'と', roma = 'to' },
  { char = 'な', roma = 'na' },
  { char = 'に', roma = 'ni' },
  { char = 'ぬ', roma = 'nu' },
  { char = 'ね', roma = 'ne' },
  { char = 'の', roma = 'no' },
  { char = 'は', roma = 'ha' },
  { char = 'ひ', roma = 'hi' },
  { char = 'ふ', roma = 'fu' },
  { char = 'へ', roma = 'he' },
  { char = 'ほ', roma = 'ho' },
  { char = 'ま', roma = 'ma' },
  { char = 'み', roma = 'mi' },
  { char = 'む', roma = 'mu' },
  { char = 'め', roma = 'me' },
  { char = 'も', roma = 'mo' },
  { char = 'や', roma = 'ya' },
  { char = 'ゆ', roma = 'yu' },
  { char = 'よ', roma = 'yo' },
  { char = 'ら', roma = 'ra' },
  { char = 'り', roma = 'ri' },
  { char = 'る', roma = 'ru' },
  { char = 'れ', roma = 're' },
  { char = 'ろ', roma = 'ro' },
  { char = 'わ', roma = 'wa' },
  { char = 'を', roma = 'wo' },
  { char = 'ん', roma = 'n' },
  { char = 'が', roma = 'ga' },
  { char = 'ぎ', roma = 'gi' },
  { char = 'ぐ', roma = 'gu' },
  { char = 'げ', roma = 'ge' },
  { char = 'ご', roma = 'go' },
  { char = 'ざ', roma = 'za' },
  { char = 'じ', roma = 'ji' },
  { char = 'ず', roma = 'zu' },
  { char = 'ぜ', roma = 'ze' },
  { char = 'ぞ', roma = 'zo' },
  { char = 'だ', roma = 'da' },
  { char = 'ぢ', roma = 'di' },
  { char = 'づ', roma = 'du' },
  { char = 'で', roma = 'de' },
  { char = 'ど', roma = 'do' },
  { char = 'ば', roma = 'ba' },
  { char = 'び', roma = 'bi' },
  { char = 'ぶ', roma = 'bu' },
  { char = 'べ', roma = 'be' },
  { char = 'ぼ', roma = 'bo' },
  { char = 'ぱ', roma = 'pa' },
  { char = 'ぴ', roma = 'pi' },
  { char = 'ぷ', roma = 'pu' },
  { char = 'ぺ', roma = 'pe' },
  { char = 'ぽ', roma = 'po' },
}

local state = {
  remaining = {},
  failed = {},
  history = {},  -- Track cards we've seen
  current = nil,
  round = 1,
  round_correct = 0,
  round_total = 0,
  buf = nil,
  win = nil,
}

-- Shuffle a table
local function shuffle(tbl)
  for i = #tbl, 2, -1 do
    local j = math.random(i)
    tbl[i], tbl[j] = tbl[j], tbl[i]
  end
  return tbl
end

-- Initialize or reset the deck
local function reset_deck()
  state.remaining = {}
  for _, item in ipairs(hiragana_table) do
    table.insert(state.remaining, item)
  end
  shuffle(state.remaining)  -- Shuffle the initial deck too
  state.failed = {}
  state.history = {}
  state.round = 1
  state.round_correct = 0
  state.round_total = 0
end

-- Start a new round with failed cards
local function start_new_round()
  if #state.failed == 0 then
    return false
  end
  state.remaining = shuffle(state.failed)
  state.failed = {}
  state.history = {}  -- Clear history for new round
  state.round = state.round + 1
  state.round_correct = 0
  state.round_total = #state.remaining
  return true
end

-- Get a random card from remaining
local function get_next_card()
  if #state.remaining == 0 then
    return nil
  end
  local idx = math.random(1, #state.remaining)
  local card = state.remaining[idx]
  table.remove(state.remaining, idx)

  -- Add to history
  table.insert(state.history, {
    card = card,
    was_correct = nil,  -- Will be set when answered
  })

  return card
end

-- Forward declaration
local show_card

-- Go back to previous card
local function go_back()
  if #state.history < 2 then
    return nil  -- Can't go back, no history
  end

  -- Remove current card from history
  local current_entry = table.remove(state.history)

  -- Get previous card
  local prev_entry = table.remove(state.history)

  -- Put current card back in remaining if it exists
  if current_entry and current_entry.card then
    table.insert(state.remaining, current_entry.card)
  end

  -- Adjust score if the previous answer was counted
  if prev_entry.was_correct == true then
    state.round_correct = state.round_correct - 1
  elseif prev_entry.was_correct == false then
    -- Remove from failed list if it was added
    for i, failed_card in ipairs(state.failed) do
      if failed_card == prev_entry.card then
        table.remove(state.failed, i)
        break
      end
    end
  end

  -- Re-add to history (will be re-added in get_next_card, but with card back in play)
  table.insert(state.remaining, prev_entry.card)

  return prev_entry.card
end

-- Show result with color
local function show_result(is_correct, user_input)
  if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
    return
  end

  -- Get ASCII art for current character
  local art = ascii_art[state.current.roma] or {}

  local width = 40
  local progress = string.format('Round %d | Card %d/%d | Score: %d/%d',
    state.round,
    state.round_total - #state.remaining,
    state.round_total,
    state.round_correct,
    state.round_total)

  local result_text
  local hl_group
  if is_correct then
    result_text = state.current.roma
    hl_group = 'DiagnosticOk'
  else
    result_text = state.current.roma .. ' (you: ' .. user_input .. ')'
    hl_group = 'DiagnosticError'
  end

  -- Build header with Japanese character
  local header_text = ' ' .. state.current.char .. ' '
  local header_padding = (width - 2 - vim.fn.strwidth(header_text)) / 2
  local header = '╭' .. string.rep('─', math.floor(header_padding)) .. header_text .. string.rep('─', math.ceil(header_padding)) .. '╮'

  local lines = { header }

  -- Get pre-calculated max width for this character
  local max_art_width = art_max_widths[state.current.roma] or 0

  -- Calculate left padding to center the entire block
  local block_left_padding = math.floor((width - 2 - max_art_width) / 2)

  -- Add ASCII art lines (padded to max height, with consistent left padding)
  for i = 1, max_art_height do
    local art_line = art[i] or ''
    local art_width = vim.fn.strwidth(art_line)
    local right_padding = width - 2 - block_left_padding - art_width
    table.insert(lines, '│' .. string.rep(' ', block_left_padding) .. art_line .. string.rep(' ', math.max(0, right_padding)) .. '│')
  end

  -- Add result line (replaces the empty line from the question phase and centered)
  local result_width = vim.fn.strwidth(result_text)
  local result_left_padding = math.floor((width - 2 - result_width) / 2)
  local result_right_padding = width - 2 - result_left_padding - result_width
  table.insert(lines, '│' .. string.rep(' ', result_left_padding) .. result_text .. string.rep(' ', result_right_padding) .. '│')
  local result_line_idx = #lines - 1  -- 0-indexed

  -- Add spacing and progress
  table.insert(lines, '│' .. string.rep(' ', width - 2) .. '│')
  table.insert(lines, '│ ' .. progress .. string.rep(' ', width - 3 - #progress) .. '│')
  table.insert(lines, '╰' .. string.rep('─', width - 2) .. '╯')

  vim.api.nvim_buf_set_option(state.buf, 'modifiable', true)
  vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, lines)
  vim.api.nvim_buf_set_option(state.buf, 'modifiable', false)

  -- Clear previous highlights
  vim.api.nvim_buf_clear_namespace(state.buf, -1, 0, -1)

  -- Highlight only the text portion of the result line (accounting for centering)
  -- Start after '│' (3 bytes) and left padding (in spaces), end before right padding
  local highlight_start = 3 + result_left_padding  -- 3 bytes for '│' + spaces
  local highlight_end = highlight_start + #result_text  -- byte length of result text
  vim.api.nvim_buf_add_highlight(state.buf, -1, hl_group, result_line_idx, highlight_start, highlight_end)

  -- Wait for user input to continue (Enter=next, b=back, q=quit)
  vim.defer_fn(function()
    vim.fn.inputsave()
    local action = vim.fn.getchar()
    vim.fn.inputrestore()
    vim.cmd('redraw')

    -- Convert to character if it's a number
    if type(action) == 'number' then
      action = vim.fn.nr2char(action)
    end

    if action == 'b' or action == 'B' then
      -- Go back
      local prev_card = go_back()
      if prev_card then
        state.current = prev_card
        show_card()
      else
        vim.notify('No previous card', vim.log.levels.WARN)
        vim.defer_fn(show_card, 100)
      end
    elseif action == 'q' or action == 'Q' or action == '\27' then  -- 27 is ESC
      -- Quit
      if state.win and vim.api.nvim_win_is_valid(state.win) then
        vim.api.nvim_win_close(state.win, true)
      end
    else
      -- Continue (Enter, Space, or any other key)
      show_card()
    end
  end, 100)
end

-- Show the flashcard interface
show_card = function()
  state.current = get_next_card()

  if not state.current then
    -- Round finished
    if #state.failed > 0 then
      -- Ask if they want to retry failed cards
      local choice = vim.fn.confirm(
        string.format('Round %d complete! Score: %d/%d\n%d cards to retry. Continue?',
          state.round,
          state.round_correct,
          state.round_total,
          #state.failed),
        "&Continue\n&Quit",
        1
      )

      if choice == 1 then
        start_new_round()
        vim.defer_fn(show_card, 100)
      else
        if state.win and vim.api.nvim_win_is_valid(state.win) then
          vim.api.nvim_win_close(state.win, true)
        end
        vim.notify('Session ended. Great work!', vim.log.levels.INFO)
      end
    else
      -- Perfect round!
      if state.win and vim.api.nvim_win_is_valid(state.win) then
        vim.api.nvim_win_close(state.win, true)
      end
      vim.notify(string.format('Perfect! Completed in %d round(s)!', state.round), vim.log.levels.INFO)
    end
    return
  end

  -- Create buffer if it doesn't exist
  if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
    state.buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_option(state.buf, 'buftype', 'nofile')
    vim.api.nvim_buf_set_option(state.buf, 'filetype', 'hiragana')
  end

  -- Get ASCII art for current character
  local art = ascii_art[state.current.roma] or {}

  -- Calculate window size and position (use max height for consistency)
  local width = 40
  local height = max_art_height + 5  -- max art lines + header + answer line + spacing + progress + footer
  local row = math.floor((vim.o.lines - height) / 2)
  local col = math.floor((vim.o.columns - width) / 2)

  -- Set buffer content
  local progress = string.format('Round %d | Card %d/%d | Score: %d/%d',
    state.round,
    state.round_total - #state.remaining,
    state.round_total,
    state.round_correct,
    state.round_total)

  -- Build header with Japanese character
  local header_text = ' ' .. state.current.char .. ' '
  local header_padding = (width - 2 - vim.fn.strwidth(header_text)) / 2
  local header = '╭' .. string.rep('─', math.floor(header_padding)) .. header_text .. string.rep('─', math.ceil(header_padding)) .. '╮'

  local lines = { header }

  -- Get pre-calculated max width for this character
  local max_art_width = art_max_widths[state.current.roma] or 0

  -- Calculate left padding to center the entire block
  local block_left_padding = math.floor((width - 2 - max_art_width) / 2)

  -- Add ASCII art lines (padded to max height, with consistent left padding)
  for i = 1, max_art_height do
    local art_line = art[i] or ''
    local art_width = vim.fn.strwidth(art_line)
    local right_padding = width - 2 - block_left_padding - art_width
    table.insert(lines, '│' .. string.rep(' ', block_left_padding) .. art_line .. string.rep(' ', math.max(0, right_padding)) .. '│')
  end

  -- Add empty answer line (will be filled when result is shown)
  table.insert(lines, '│' .. string.rep(' ', width - 2) .. '│')

  -- Add spacing and progress
  table.insert(lines, '│' .. string.rep(' ', width - 2) .. '│')
  table.insert(lines, '│ ' .. progress .. string.rep(' ', width - 3 - #progress) .. '│')
  table.insert(lines, '╰' .. string.rep('─', width - 2) .. '╯')

  vim.api.nvim_buf_set_option(state.buf, 'modifiable', true)
  vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, lines)
  vim.api.nvim_buf_set_option(state.buf, 'modifiable', false)

  -- Clear any previous highlights
  vim.api.nvim_buf_clear_namespace(state.buf, -1, 0, -1)

  -- Create window if it doesn't exist
  if not state.win or not vim.api.nvim_win_is_valid(state.win) then
    state.win = vim.api.nvim_open_win(state.buf, false, {
      relative = 'editor',
      width = width,
      height = height,
      row = row,
      col = col,
      style = 'minimal',
      border = 'none',
    })
  end

  -- Use command line input (stays at bottom, no jumping)
  vim.defer_fn(function()
    local ok, input = pcall(vim.fn.input, 'Romanization: ')

    if not ok or input == '' then
      -- User cancelled (Ctrl-C) or empty input
      if state.win and vim.api.nvim_win_is_valid(state.win) then
        vim.api.nvim_win_close(state.win, true)
      end
      vim.cmd('redraw')
      return
    end

    vim.cmd('redraw')  -- Clear the input prompt

    -- Check answer
    local is_correct = input:lower() == state.current.roma:lower()
    if is_correct then
      state.round_correct = state.round_correct + 1
    else
      -- Add to failed list for retry
      table.insert(state.failed, state.current)
    end

    -- Record in history
    if #state.history > 0 then
      state.history[#state.history].was_correct = is_correct
    end

    -- Show colored result (which will then wait for user to press b/enter/q)
    show_result(is_correct, input)
  end, 100)
end

-- Start flashcard session
M.start = function()
  -- Seed random number generator for better randomization
  math.randomseed(os.time())
  reset_deck()
  state.round_total = #state.remaining
  show_card()
end

-- Quit current session
M.quit = function()
  if state.win and vim.api.nvim_win_is_valid(state.win) then
    vim.api.nvim_win_close(state.win, true)
  end
  state.remaining = {}
  state.failed = {}
  state.history = {}
end

-- Test function to show ASCII art
M.test_ascii = function()
  local ascii_art = {
    "       `;,",
    "        ;;",
    "   `;;;;;;;;;;'",
    "        ;;     ,",
    "        ;;`''''';,",
    "      ,;`;  ,'   ;,",
    "     ;;  ;,'     ;;",
    "     `; ,'`;;   ,;",
    "       `       ,;",
  }

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_option(buf, 'bufhidden', 'wipe')

  -- Add border and title
  local lines = { '╭─── あ (a) ─────────────────────╮' }
  for _, line in ipairs(ascii_art) do
    table.insert(lines, '│ ' .. line .. string.rep(' ', 30 - #line) .. ' │')
  end
  table.insert(lines, '╰────────────────────────────────╯')

  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)

  local width = 34
  local height = #lines
  local win = vim.api.nvim_open_win(buf, true, {
    relative = 'editor',
    width = width,
    height = height,
    row = math.floor((vim.o.lines - height) / 2),
    col = math.floor((vim.o.columns - width) / 2),
    style = 'minimal',
    border = 'none',
  })

  -- Press any key to close
  vim.keymap.set('n', '<CR>', function()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end, { buffer = buf })

  vim.keymap.set('n', 'q', function()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end, { buffer = buf })
end

-- Set up user commands and keymaps
M.setup = function()
  vim.api.nvim_create_user_command('HiraganaStart', M.start, { desc = 'Start hiragana flashcard session' })
  vim.api.nvim_create_user_command('HiraganaQuit', M.quit, { desc = 'Quit hiragana flashcard session' })
  vim.api.nvim_create_user_command('HiraganaTestAscii', M.test_ascii, { desc = 'Test hiragana ASCII art display' })

  vim.keymap.set('n', '<leader>hs', M.start, { desc = '[H]iragana [S]tart' })
  vim.keymap.set('n', '<leader>hq', M.quit, { desc = '[H]iragana [Q]uit' })
end

return M
