local EditTable = require("markdown-table.edit-table")
local TableParser = require("markdown-table.parser")
local Ops = require("markdown-table.ops")

local M = {}

---Leave visual mode like native `y`/`d` do; `gv` reselects. Call after reading the selection.
local function exit_visual()
	if EditTable.is_visual_mode() then
		vim.cmd("normal! \27")
	end
end

function M.create_table()
	local opts = require("markdown-table.config").options
	local CreateTable = require("markdown-table.create-table")
	local input_str = vim.fn.input({
		prompt = opts.new_table.prompt,
	})
	if input_str == "" then
		return
	end
	local x, y = CreateTable.tokenize_create_table_input(input_str)
	local lines = CreateTable.create_table_lines(x, y, opts.new_table)
	vim.api.nvim_put(lines, "l", true, false)
end

---@class PasteColumnArgs
---@field paste_mode? "before" | "after" paste the column before or after current column, default to after
---@field search_mode? SearchMode: where to search for closes table. If not provided, inferred from paste_mode
---@field from_reg? string | string[] | boolean register to paste columns from. A name, list of names, or `true` to route by 'clipboard'. nil adds a blank column
---@field keep_cursor? boolean stay in the cursor's cell instead of moving into the new column

---Paste or add column
---@param args? PasteColumnArgs
function M.paste_column(args)
	args = args or {}
	local is_paste_after = args.paste_mode ~= "before"
	local search_mode = args.search_mode or (is_paste_after and "forward" or "backward")

	local pos = vim.fn.getcurpos()

	local table_pos = EditTable.find_closest_markdown_table({
		pos = pos,
		search_mode = search_mode,
	})
	if table_pos == nil then
		vim.notify("No markdown table found")
		return
	end

	local cursor_col = EditTable.is_cursor_inside_table(pos, table_pos)
		and EditTable.get_column_under_pos({
			table_pos = table_pos,
			cursor_pos = pos,
		})
	local column_idx = cursor_col or (is_paste_after and math.huge or 0)

	if is_paste_after and column_idx ~= math.huge then
		column_idx = column_idx + 1
	end
	local columns
	if args.from_reg then
		local Registers = require("markdown-table.registers")
		columns = Registers.add_missing_separator(
			Registers.cols_from_reg(args.from_reg),
			require("markdown-table.config").options.paste.missing_separator
		)
	end
	local line_before = vim.fn.getline(pos[2])
	EditTable.add_column({
		table_pos = table_pos,
		column_idx = column_idx,
		columns = columns,
		config = require("markdown-table.config").options.new_column,
	})
	if not require("markdown-table.config").options.align.on_edit then
		if args.keep_cursor and cursor_col and not is_paste_after then
			-- no realign: shift by the bytes inserted before the cursor on its row
			local shift = #vim.fn.getline(pos[2]) - #line_before
			vim.api.nvim_win_set_cursor(0, { pos[2], pos[3] - 1 + shift })
		end
		return
	end
	local ninserted = columns and #columns > 0 and #columns or 1
	EditTable.apply(table_pos.line_start, table_pos.line_end, function(model, cur)
		if not cur then
			return true
		end
		if args.keep_cursor and cursor_col then
			-- columns pasted before push the cursor's own one right; 0 = left of the leading pipe
			return { row = cur.row, col = math.max(1, cursor_col) + (is_paste_after and 0 or ninserted), offset = 0 }
		end
		local idx = math.max(1, math.min(model.ncols - ninserted + 1, column_idx))
		return { row = cur.row, col = idx, offset = 0 }
	end)
end

---@class DeleteColumnArgs
---@field search_mode? SearchMode: where to search for closes table. If not provided, inferred from paste_mode
---@field to_reg? string | string[] | boolean register(s) to yank the removed columns into. A name, a list of names, or `true` to route by 'clipboard'. nil to skip

---Delete (optionally cut into a register) the column(s) under the cursor/selection
---@param args? DeleteColumnArgs
function M.delete_column(args)
	args = args or {}
	local cursors = EditTable.get_start_stop_cursors_pos()
	exit_visual()

	local table_pos = EditTable.find_closest_markdown_table({
		pos = cursors.current,
		search_mode = "exact",
	})
	if table_pos == nil then
		vim.notify("No markdown table found")
		return
	end
	local current_column = EditTable.get_column_under_pos({
		table_pos = table_pos,
		cursor_pos = cursors.current,
	})
	local end_column
	if cursors.other_end ~= nil then
		end_column = EditTable.get_column_under_pos({
			table_pos = table_pos,
			cursor_pos = cursors.other_end,
		})
	end
	local deleted = EditTable.delete_column({
		table_pos = table_pos,
		column_idx = current_column,
		to_column_idx = end_column,
	})
	if args.to_reg then
		require("markdown-table.registers").cols_to_reg(deleted, args.to_reg)
	end
	if require("markdown-table.config").options.align.on_edit then
		local first_deleted = math.min(current_column, end_column or current_column)
		EditTable.apply(table_pos.line_start, table_pos.line_end, function(_, cur)
			return cur and { row = cur.row, col = first_deleted, offset = 0 } or true
		end)
	end
end

---@class YankConvertedArgs: ConvertOpts
---@field to_reg? RegisterParam register(s) to put the result into, default `true` (route by 'clipboard')
---@field no_notify? boolean skip the yank notification (see `yank.message` config)

---@param line string
---@return boolean
local function is_tsv(line)
	return not TableParser.is_table_row(line) and line:find("\t", 1, true) ~= nil
end

---Rows converted right below a table line are more rows for that table
---@param first integer 1-based first line to convert
---@return boolean
local function continues_table(first)
	return first > 1 and TableParser.is_table_row(vim.fn.getline(first - 1))
end

---@return integer? first 1-based, nil without a visual selection
---@return integer? last 1-based, inclusive
local function selected_range()
	local cursors = EditTable.get_start_stop_cursors_pos()
	if not cursors.other_end then
		return nil
	end
	local cur, other = cursors.current[2], cursors.other_end[2]
	return math.min(cur, other), math.max(cur, other)
end

---Block of lines around the cursor accepted by the first predicate that accepts its line
---@param predicates (fun(line: string): boolean)[]
---@return integer? first 1-based
---@return integer? last 1-based, inclusive
local function block_at_cursor(predicates)
	local cur = vim.fn.line(".")
	for _, is_block_line in ipairs(predicates) do
		if is_block_line(vim.fn.getline(cur)) then
			return EditTable.grow_range(cur, cur, is_block_line)
		end
	end
	return nil
end

---Line range to convert: the visual selection, else the box table or the block of
---tab-containing lines around the cursor, else the markdown table under it.
---@return integer?, integer? 1-based start and end lines (inclusive)
local function get_convert_range()
	local first, last = selected_range()
	if not first then
		-- checked before the table: treesitter counts pipe-less lines right after a table
		-- (GFM continuation) as its rows, so TSV pasted there would convert the whole table
		first, last = block_at_cursor({ require("markdown-table.box").is_box_line, is_tsv })
	end
	if first then
		return first, last
	end

	local table_pos = EditTable.find_closest_markdown_table({ pos = vim.fn.getpos("."), search_mode = "exact" })
	if table_pos then
		return table_pos.line_start, table_pos.line_end
	end
	return nil
end

---Leave visual mode and read the lines to convert (see get_convert_range)
---@return string[]? lines
---@return integer? first 1-based
---@return integer? last 1-based, inclusive
local function read_convert_lines()
	local first, last = get_convert_range()
	exit_visual()
	if not first then
		vim.notify("No markdown table or TSV found")
		return nil
	end
	return vim.api.nvim_buf_get_lines(0, first - 1, last, false), first, last
end

---Convert lines between a markdown table, TSV and a box-drawing table
---@param lines string[]
---@param args? ConvertOpts
---@return string[]
function M.convert_lines(lines, args)
	return require("markdown-table.convert").convert(lines, args)
end

---Convert the table under the cursor/selection between markdown, TSV and a box table, in place
---@param args? ConvertOpts
function M.convert_table(args)
	local lines, first, last = read_convert_lines()
	if not lines then
		return
	end
	args = args or {}
	local Convert = require("markdown-table.convert")
	if
		(args.direction == nil or args.direction == "auto")
		and Convert.resolve_direction(lines) == "to_markdown"
		and continues_table(first)
	then
		args = vim.tbl_extend("force", args, { skip_header = true })
	end
	vim.api.nvim_buf_set_lines(0, first - 1, last, false, M.convert_lines(lines, args))
end

---@param opts? ImportOpts
---@return ImportOpts
local function resolve_import_opts(opts)
	opts = vim.tbl_extend("force", { box = require("markdown-table.config").options.convert.box }, opts or {})
	if not opts.separator and vim.v.count > 0 then
		opts.separator = vim.v.count
	end
	if opts.separator then
		opts.box = false
	end
	return opts
end

---Convert text lines to a markdown table in place
---@param first integer 1-based
---@param last integer 1-based, inclusive
---@param opts ImportOpts
---@return boolean # false when there was nothing to convert
local function import_range(first, last, opts)
	-- a selection starting on the blank line below a table is a new table, not more of its rows
	while first < last and vim.trim(vim.fn.getline(first)) == "" do
		first = first + 1
	end
	local lines = vim.api.nvim_buf_get_lines(0, first - 1, last, false)
	local Convert = require("markdown-table.convert")
	-- TODO: decide whether an explicit separator (or a count) should skip this check, as it
	-- forces the format for everything else; now text starting with `|` is refused anyway
	if Convert.detect_format(lines) == "markdown" then
		vim.notify("Already a markdown table", vim.log.levels.WARN)
		return false
	end
	if opts.skip_header == nil then
		opts.skip_header = continues_table(first)
	end
	local converted = Convert.import(lines, opts)
	if #converted == 0 then
		vim.notify("Nothing to convert to a table", vim.log.levels.WARN)
		return false
	end
	vim.api.nvim_buf_set_lines(0, first - 1, last, false, converted)
	return true
end

---Lines to import around the cursor: neighbouring box lines, else everything up to a
---blank line or another table
---@param opts ImportOpts
---@return integer? first 1-based
---@return integer? last 1-based, inclusive
local function import_block_range(opts)
	local Box = require("markdown-table.box")
	local function is_box(line)
		return opts.box == true and Box.is_box_line(line)
	end
	local function is_text(line)
		return vim.trim(line) ~= "" and not TableParser.is_table_row(line) and not is_box(line)
	end
	return block_at_cursor({ is_box, is_text })
end

---Convert the block of text around the cursor to a markdown table, e.g. right after
---pasting it, or the selected lines. Reads a box table, TSV, CSV or whitespace-separated
---columns. A count N splits on N or more spaces.
---@param opts? ImportOpts
---@return boolean # false when there was nothing to convert
function M.convert_under_cursor(opts)
	opts = resolve_import_opts(opts)
	local first, last = selected_range()
	if not first then
		first, last = import_block_range(opts)
	end
	exit_visual()
	local cur = vim.fn.line(".")
	return import_range(first or cur, last or cur, opts)
end

---Convert the selected lines like convert_under_cursor, or, without a selection, prompt
---for a size and create a table (org's `C-c |` / Doom's `\bc`)
---@param opts? ImportOpts
function M.create_or_convert(opts)
	if EditTable.is_visual_mode() then
		M.convert_under_cursor(opts)
	else
		M.create_table()
	end
end

---Yank the converted (markdown <-> TSV) table under the cursor/selection into a register
---@param args? YankConvertedArgs
function M.yank_converted(args)
	args = args or {}
	local lines = read_convert_lines()
	if not lines then
		return
	end
	local direction = require("markdown-table.convert").resolve_direction(lines, args.direction)
	local converted = M.convert_lines(lines, { direction = direction, skip_header = args.skip_header })
	require("markdown-table.registers").lines_to_reg(converted, args.to_reg or true)

	if args.no_notify then
		return
	end
	local message = require("markdown-table.config").options.yank.message({
		count = #converted,
		direction = direction,
		skip_header = args.skip_header == true,
	})
	if message then
		vim.notify(message)
	end
end

---Run a model transform on the table under the cursor
---@param transform TableTransform
---@param allow_headerless? boolean act on `|` lines with no separator row, which are
---only a table to next_cell's header completion and plain text to everything else
---@param move_only? boolean only move the cursor, see `EditTable.apply`
---@return boolean # false when not in a table or there was nothing to do
local function on_table_at_cursor(transform, allow_headerless, move_only)
	local first, last = EditTable.table_range_at(vim.api.nvim_win_get_cursor(0)[1])
	if not first or not last then
		return false
	end
	return EditTable.apply(first, last, function(model, ...)
		if not model.has_separator and not allow_headerless then
			return nil
		end
		return transform(model, ...)
	end, move_only)
end

---@class TableNavArgs
---@field align? boolean default true. false moves without touching the text: no realign,
---no added rows or header completion; the action returns false where it'd need those

---Run a navigation op; with `align = false` it only moves the cursor, so a headerless
---table is left alone too, and the op gets `no_grow` so it never adds rows
---@param op fun(model: TableModel, cur: TableCursor, no_grow?: boolean): TableCursor?
---@param args? TableNavArgs
---@param allow_headerless? boolean
---@return boolean
local function navigate(op, args, allow_headerless)
	local move_only = args ~= nil and args.align == false
	return on_table_at_cursor(function(model, cur)
		return op(model, cur, move_only)
	end, allow_headerless and not move_only, move_only)
end

---Whether next_row should leave the table here, like org's RET: before a row's first pipe
---or past its last one. A header with no separator, or a separator with no rows below it,
---doesn't count, so next_row still completes the table.
---@return boolean
local function at_table_exit()
	local lnum, col = unpack(vim.api.nvim_win_get_cursor(0))
	local first, last = EditTable.table_range_at(lnum)
	if not first or not last then
		return false
	end
	local model = require("markdown-table.model").parse(vim.api.nvim_buf_get_lines(0, first - 1, last, false))
	if not model or not model.has_separator then
		return false
	end
	-- #rows == 1: the last line is the separator, where next_row adds the first body row
	if #model.rows == 1 and lnum == last then
		return false
	end
	local line = vim.api.nvim_get_current_line()
	-- outside insert mode the cursor sits on a char, so col 0 is on a leading `|`, not before it
	local on_char = vim.api.nvim_get_mode().mode:sub(1, 1) == "i" and 0 or 1
	local before_first = line:sub(1, col + on_char):match("^%s*$") ~= nil
	local past_last = line:sub(col + 1):match("^%s*$") ~= nil and line:sub(1, col):match("|%s*$") ~= nil
	return before_first or past_last
end

---@class InTableArgs
---@field headerless? boolean also true on `|` lines with no separator row, which only
---next_cell acts on (completing them into a table)
---@field next_row? boolean false where next_row would leave the table instead of acting
---@field cell? boolean false on the separator row, where blank_cell has nothing to blank

---Whether the cursor is in a table outside a code or HTML block. Changes nothing, so
---it's safe in expression mappings, e.g. as a mini.keymap step condition.
---@param args? InTableArgs
---@return boolean
function M.in_table(args)
	if args and args.next_row and at_table_exit() then
		return false
	end
	local first, last = EditTable.table_range_at(vim.api.nvim_win_get_cursor(0)[1])
	if not first or not last then
		return false
	end
	if args and args.headerless then
		return true
	end
	local model = require("markdown-table.model").parse(vim.api.nvim_buf_get_lines(0, first - 1, last, false))
	if not model or not model.has_separator then
		return false
	end
	return not (args and args.cell) or M.cursor_cell().row ~= 0
end

---Normalize and align the table under the cursor (org's `C-c C-c` / Doom's `\ba`).
---Every function below returns false when it didn't act (not in a table, at an edge),
---so a key mapped to it can fall back to its usual action.
---@return boolean
function M.align()
	return on_table_at_cursor(function(_, cur)
		return cur
	end)
end

---Align and go to the next cell, appending a row past the last one. On a header with
---no separator (`| A | B`), or a partial separator (`|-`), completes it into a table.
---@param args? TableNavArgs
---@return boolean
function M.next_cell(args)
	return navigate(Ops.next_cell, args, true)
end

---Align and go to the same column in the next row, adding a blank row past the end or
---below the header. Completes a header with no separator into a table, like next_cell.
---Before a row's first pipe or past its last one it does nothing, so `<CR>` there can
---fall back to a plain newline, leaving or splitting the table, like org's RET.
---@param args? TableNavArgs
---@return boolean
function M.next_row(args)
	if at_table_exit() then
		return false
	end
	return navigate(Ops.next_row, args, true)
end

---Align and go to the previous cell, skipping the separator
---@param args? TableNavArgs
---@return boolean
function M.prev_cell(args)
	return navigate(Ops.prev_cell, args)
end

---@class InsertRowArgs
---@field position? "before" | "after" default "after"
---@field insert? boolean start insert mode in the new row, for `o`/`O` mappings
---@field keep_cursor? boolean stay in the cursor's cell instead of moving into the new row

---Insert a blank row and put the cursor in its first cell
---@param args? InsertRowArgs
---@return boolean
function M.insert_row(args)
	args = args or {}
	local acted = on_table_at_cursor(function(model, cur)
		return Ops.insert_row(model, cur, args.position, args.keep_cursor)
	end)
	if acted and args.insert then
		vim.cmd.startinsert()
	end
	return acted
end

---Swap the cursor row with the one above/below (org's `M-up`/`M-down`).
---The header moves too unless `move_row.header` is "fixed".
---@param direction "up" | "down"
---@return boolean
function M.move_row(direction)
	local header_mode = require("markdown-table.config").options.move_row.header
	return on_table_at_cursor(function(model, cur)
		return Ops.move_row(model, cur, direction, header_mode)
	end)
end

---Swap the cursor column with the one left/right of it (org's `M-left`/`M-right`)
---@param direction "left" | "right"
---@return boolean
function M.move_column(direction)
	return on_table_at_cursor(function(model, cur)
		return Ops.move_column(model, cur, direction)
	end)
end

---Cell under the cursor, in table coordinates that survive realignment; nil outside a table
---@return TableCursor?
function M.cursor_cell()
	local lnum, byte_col = unpack(vim.api.nvim_win_get_cursor(0))
	local first, last = EditTable.table_range_at(lnum)
	if not first or not last then
		return nil
	end
	local lines = vim.api.nvim_buf_get_lines(0, first - 1, last, false)
	local Model = require("markdown-table.model")
	local model = Model.parse(lines)
	if not model or not model.has_separator then
		return nil
	end
	return Model.locate(model, lines, lnum - first + 1, byte_col)
end

---Swap the cursor cell with its neighbour (org's `S-arrows`)
---@param direction Direction
---@param carry? CellCarry pass the same (initially empty) table to each move to carry
---one cell: each move then swaps only that cell and the target
---@return boolean
function M.move_cell(direction, carry)
	return on_table_at_cursor(function(model, cur)
		return Ops.move_cell(model, cur, direction, carry)
	end)
end

---@class BlankCellArgs
---@field insert? boolean start insert mode in the blanked cell, e.g. for a normal mode `<CR>`

---Empty the cell under the cursor, or every cell in the visual selection (org's
---blank-field). Nothing goes to a register. Returns false on the separator row.
---@param args? BlankCellArgs
---@return boolean
function M.blank_cell(args)
	local cursors = EditTable.get_start_stop_cursors_pos()
	local linewise = vim.fn.mode() == "V"
	exit_visual()
	local acted = on_table_at_cursor(function(model, cur, locate)
		local other_end = cursors.other_end and locate(cursors.other_end[2], cursors.other_end[3] - 1)
		if other_end and linewise then
			cur.col = 1
			other_end.col = model.ncols
		end
		return Ops.blank_cells(model, cur, other_end)
	end)
	if acted and args and args.insert then
		vim.cmd.startinsert()
	end
	return acted
end

---One-key sort method prompt, like org's: the method's key, uppercase to reverse
---@param methods table<string, SortMethod|false>
---@return string?, boolean? method name and reverse
local function prompt_sort_method(methods)
	local by_key, hints = {}, {}
	for name, method in pairs(methods) do
		if method and method.key then
			by_key[method.key] = name
			hints[#hints + 1] = string.format("[%s]%s", method.key, name)
		end
	end
	table.sort(hints)
	vim.api.nvim_echo({ { "Sort " .. table.concat(hints, " ") .. ", uppercase reverses: " } }, false, {})
	local ok, char = pcall(vim.fn.getcharstr)
	vim.api.nvim_echo({ { "" } }, false, {})
	if not ok then
		return nil
	end
	if by_key[char] then
		return by_key[char], false
	end
	if by_key[char:lower()] then
		return by_key[char:lower()], true
	end
	return nil
end

---@class TableSortArgs
---@field method? string a `sort.methods` name; prompts for one when omitted
---@field reverse? boolean

---Sort the body rows by the cursor column (org's `C-c ^`), only the selected rows in visual mode
---@param args? TableSortArgs
---@return boolean
function M.sort(args)
	args = args or {}
	local cursors = EditTable.get_start_stop_cursors_pos()
	exit_visual()
	local methods = require("markdown-table.config").options.sort.methods --[[@as table<string, SortMethod|false>]]
	local name, reverse = args.method, args.reverse
	-- check before prompting, so a key mapped with a fallback doesn't eat a keypress
	if not M.in_table() then
		return false
	end
	if not name then
		name, reverse = prompt_sort_method(methods)
		if not name then
			return false
		end
	end
	local method = methods[name]
	if not method then
		vim.notify("Unknown sort method: " .. name, vim.log.levels.WARN)
		return false
	end
	return on_table_at_cursor(function(model, cur, locate)
		local first_row, last_row
		if cursors.other_end then
			local other_row = locate(cursors.other_end[2], 0).row
			first_row, last_row = math.min(cur.row, other_row), math.max(cur.row, other_row)
		end
		return Ops.sort(model, cur, {
			get = method.get,
			reverse = reverse,
			first_row = first_row,
			last_row = last_row,
		})
	end)
end

---Visually select the cell or the table under the cursor, for `x` and `o` mappings.
---Around a cell includes its padding and right pipe, around a table the blank lines below.
---@param kind TextobjectKind
---@param ai_type TextobjectType
---@return boolean # false when not in a table, or for a cell, on the separator row
function M.select_textobject(kind, ai_type)
	local Textobject = require("markdown-table.textobject")
	local region = Textobject[kind](ai_type)
	if not region then
		return false
	end
	Textobject.select(region)
	return true
end

---Same textobjects as a mini.ai spec:
---`custom_textobjects = { e = require("markdown-table").mini_ai_spec("cell") }`
---@param kind TextobjectKind
---@return fun(ai_type: TextobjectType, id: string, opts: table): table
function M.mini_ai_spec(kind)
	return function(ai_type, _, opts)
		local Textobject = require("markdown-table.textobject")
		local method = opts and opts.search_method
		if kind == "cell" and (method == "next" or method == "prev") then
			return Textobject.other_cells(ai_type)
		end
		local region = Textobject[kind](ai_type)
		if kind == "cell" and region then
			-- not a list to search: with the cursor on the padding, mini.ai would take the next cell
			return region
		end
		return { region }
	end
end

---Whether the table is realigned on leaving insert mode in a buffer:
---`vim.b.markdown_table_auto_align`, else `vim.g.markdown_table_auto_align`, else
---the `align.on_insert_leave` option
---@param buf? integer default current
---@return boolean
function M.auto_align_enabled(buf)
	return vim.F.if_nil(
		vim.b[buf or 0].markdown_table_auto_align,
		vim.g.markdown_table_auto_align,
		require("markdown-table.config").options.align.on_insert_leave
	) == true
end

---MarkdownTable plugin initializer
---@param opts? MarkdownTablePluginConfig
function M.setup(opts)
	require("markdown-table.config").setup(opts)
	vim.api.nvim_create_autocmd("InsertLeave", {
		group = vim.api.nvim_create_augroup("markdown-table-align", { clear = true }),
		-- markdown only: a line starting with `|` is a table there, not e.g. a Haskell guard
		callback = function(ev)
			if vim.bo[ev.buf].filetype == "markdown" and M.auto_align_enabled(ev.buf) then
				M.align()
			end
		end,
	})
end

return M
