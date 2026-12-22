local TableParser = require("markdown-table.parser")
local CreateTable = require("markdown-table.create-table")

local M = {}

--- Normalize columns (column-major) to the target table's height and align them:
--- missing body cells are padded blank, overflow ignored. Keeps a pasted or generated
--- column aligned with the table.
--- @param columns string[][]
--- @param nrows integer target table line count (header + separator + body)
--- @return string[][]
local function normalize_columns(columns, nrows)
	local out = {}
	for i, col in ipairs(columns) do
		local sized = {}
		for r = 1, nrows do
			sized[r] = col[r] or ""
		end
		out[i] = TableParser.align_column(sized)
	end
	return out
end

local function read_buffer_line(buf_id, line_num)
	return vim.api.nvim_buf_get_lines(buf_id, line_num - 1, line_num, false)[1]
end

---Cursor position tuple. (as getpos returns it)
---1. `bufnum` - buffer number
---2. `lnum` - line number (1-indexed)
---3. `col` - column number (0-indexed)
---4. `off` - virtual offset
---@alias CursorPosition [integer, integer, integer, integer ]

--- @class SelectionCursorsPosition
--- @field current CursorPosition current cursor position
--- @field other_end? CursorPosition "other end" of selection in visual mode

local visual_modes = { v = true, V = true, ["\22"] = true } -- \22 is <C-v>, blockwise

--- @return boolean
function M.is_visual_mode()
	return visual_modes[vim.fn.mode()] == true
end

--- get start-stop cursors position in visual mode, or current cursor in other modes
--- @return SelectionCursorsPosition
function M.get_start_stop_cursors_pos()
	---@type SelectionCursorsPosition
	local cursors = {
		current = vim.fn.getpos("."),
	}
	if M.is_visual_mode() then
		cursors.other_end = vim.fn.getpos("v")
	end
	return cursors
end

---@class TablePosition position of a markdown table in a buffer
---@field line_start integer 1-based line of the header row
---@field line_end integer 1-based line of the last table row (inclusive)

--- How to search for a table - forward or backward of cursor, or cursor must be exactly in a table
---@alias SearchMode 'forward' | 'backward' | 'exact'

---@class FindMarkdownTableArgs
---@field search_mode SearchMode
---@field pos CursorPosition

--- Search the closest markdown table from the current cursor position
--- @param args? FindMarkdownTableArgs
--- @return TablePosition? position of table or nil, if nothing was found
function M.find_closest_markdown_table(args)
	args = args or {}
	local pos = args.pos or vim.fn.getcurpos()
	local search_mode = args.search_mode or "backward"
	local cur = pos[2] - 1 -- 0-based cursor row

	local ok, parser = pcall(vim.treesitter.get_parser, 0, "markdown")
	if not ok or parser == nil then
		return nil
	end
	local trees = parser:parse()
	if trees == nil or trees[1] == nil then
		return nil
	end
	local root = trees[1]:root()
	local query = vim.treesitter.query.parse("markdown", "(pipe_table) @table")

	local best, best_dist = nil, nil
	for _, node in query:iter_captures(root, 0) do
		local sr, _, er, ec = node:range()
		-- a pipe_table's end usually points at the start of the following line
		local last = (ec == 0 and er > sr) and (er - 1) or er
		-- whitespace-only cells make the markdown grammar split one visual table into several
		-- pipe_table nodes (or end it early, the rest in an ERROR node), so grow each one over
		-- the contiguous block of table rows before matching the cursor against it
		local first_line, last_line = M.grow_range(sr + 1, last + 1, TableParser.is_table_row)
		sr, last = first_line - 1, last_line - 1

		local candidate, dist = false, nil
		if cur >= sr and cur <= last then
			candidate, dist = true, 0
		elseif search_mode == "backward" and last < cur then
			candidate, dist = true, cur - last
		elseif search_mode == "forward" and sr > cur then
			candidate, dist = true, sr - cur
		end

		if candidate and (best_dist == nil or dist < best_dist) then
			best_dist = dist
			best = { line_start = sr + 1, line_end = last + 1 }
		end
	end

	return best
end

--- Grow a 1-based inclusive line range while the adjacent lines satisfy `pred`
--- @param first integer
--- @param last integer
--- @param pred fun(line: string): boolean
--- @return integer, integer
function M.grow_range(first, last, pred)
	while first > 1 and pred(read_buffer_line(0, first - 1)) do
		first = first - 1
	end
	local nlines = vim.api.nvim_buf_line_count(0)
	while last < nlines and pred(read_buffer_line(0, last + 1)) do
		last = last + 1
	end
	return first, last
end

--- @param table_pos TablePosition
--- @return integer
local function header_ncols(table_pos)
	return TableParser.header_ncols(read_buffer_line(0, table_pos.line_start))
end

---@class GetColumnUnderPosArgs
---@field table_pos TablePosition
---@field cursor_pos CursorPosition

---Determines the column index under the cursor.
---The rightmost separator is considered to be the last column. For the rest
---of separators, cursor on the separator is considered to be a part of the col
---next to it.
---@param args GetColumnUnderPosArgs
---@return integer index of the current column, 1-based. 0 if no column is under a cursor
function M.get_column_under_pos(args)
	local pos = args.cursor_pos
	local col = pos[3] -- 1-based byte column of the cursor
	local line = read_buffer_line(0, pos[2])
	if line == nil then
		return 0
	end
	local segs = TableParser.split_row(line, header_ncols(args.table_pos))

	-- count the delimiting pipes at or before the cursor, but the rightmost one; a pipe
	-- belongs to the cell on its right, so the leading pipe yields column 1
	local count, pipe_pos = 0, 0
	for i = 1, #segs - 2 do
		pipe_pos = pipe_pos + #segs[i] + 1
		if pipe_pos > col then
			break
		end
		count = count + 1
	end
	return count
end

---@class AddColumnArgs
---@field table_pos TablePosition position of a md table in a buffer
---@field column_idx integer index at which to insert
---@field columns? string[][] columns to insert (column-major); a blank one is generated if nil/empty
---@field config? CreateColumnConfig config for the generated blank column

--- Insert one or more columns into a markdown table. Columns are normalized to the
--- table's height/width, so a pasted column that's too short is expanded automatically.
--- @param args AddColumnArgs
function M.add_column(args)
	local table_pos = args.table_pos
	local lines = vim.api.nvim_buf_get_lines(0, table_pos.line_start - 1, table_pos.line_end, false)
	local nrows = #lines
	if nrows == 0 then
		return
	end

	local max_cells = TableParser.header_ncols(lines[1])
	local columns = args.columns
	if not columns or #columns == 0 then
		-- actual insert position, as clamped below (column_idx may be math.huge)
		local ncols = max_cells
		local idx = math.max(1, math.min(ncols + 1, args.column_idx))
		columns = { CreateTable.create_column(args.config, nrows, idx) }
	end
	columns = normalize_columns(columns, nrows)

	for line_n, line in ipairs(lines) do
		local cells = TableParser.split_row(line, max_cells)
		if #cells >= 2 then
			-- clamp into the inner-column range; +1 skips the left extra (cells[1])
			local at = math.max(1, math.min(#cells - 1, args.column_idx)) + 1
			for k, col in ipairs(columns) do
				table.insert(cells, at + k - 1, col[line_n])
			end
			lines[line_n] = TableParser.join_row(cells)
		end
	end

	vim.api.nvim_buf_set_lines(0, table_pos.line_start - 1, table_pos.line_end, false, lines)
end

---@class DeleteColumnsArgs
---@field table_pos TablePosition position of the table in a buffer
---@field column_idx integer index of column to remove
---@field to_column_idx? integer end index when removing multiple columns

--- Delete a column or multiple columns in a markdown table
--- @param opts DeleteColumnsArgs
--- @return string[][] deleted columns, column-major (see parser.pluck_columns)
function M.delete_column(opts)
	local table_pos = opts.table_pos
	local lines = vim.api.nvim_buf_get_lines(0, table_pos.line_start - 1, table_pos.line_end, false)
	if #lines == 0 then
		return {}
	end

	local max_cells = TableParser.header_ncols(lines[1])
	local columns = vim.iter(lines)
		:map(function(row)
			return TableParser.split_row(row, max_cells)
		end)
		:totable()

	-- Maybe do that on per cell basis in the loop below? To account for messed up tables
	local ncols = vim.iter(columns):fold(0, function(acc, cur)
		-- -2 for left and right garbage before and after a row
		return math.max(acc, #cur - 2)
	end)

	local col_idx = math.max(1, math.min(ncols, opts.column_idx))
	local end_col_idx = math.max(1, math.min(ncols, opts.to_column_idx or opts.column_idx))
	if end_col_idx < col_idx then
		col_idx, end_col_idx = end_col_idx, col_idx
	end

	-- pluck before the loop below mutates `columns` in place
	local deleted = TableParser.pluck_columns(columns, col_idx, end_col_idx)

	for idx, cells in ipairs(columns) do
		-- calling remove multiple times for each column to remove, but always providing
		-- the first col idx and just shifting the rest of the table
		for _ = col_idx, end_col_idx do
			if #cells > 3 then -- we have some cell to remove
				table.remove(cells, col_idx + 1)
				lines[idx] = TableParser.join_row(cells)
			else -- the last cell, just concatenating left-right garbage without a separator
				lines[idx] = cells[1] .. cells[#cells]
				break
			end
		end
	end

	vim.api.nvim_buf_set_lines(0, table_pos.line_start - 1, table_pos.line_end, false, lines)
	return deleted
end

--- Whether a line is inside a markdown code or HTML block, where `|` lines aren't tables;
--- false without the markdown parser
--- @param lnum integer 1-based
--- @return boolean
function M.in_non_table_block(lnum)
	local ok, parser = pcall(vim.treesitter.get_parser, 0, "markdown")
	if not ok or parser == nil then
		return false
	end
	parser:parse()
	local node = parser:named_node_for_range({ lnum - 1, 0, lnum - 1, 0 }, { ignore_injections = true })
	while node do
		local type = node:type()
		if type == "fenced_code_block" or type == "indented_code_block" or type == "html_block" then
			return true
		end
		node = node:parent()
	end
	return false
end

--- Contiguous table-row lines around `lnum`. Line based rather than treesitter, as a
--- header with no separator yet isn't a pipe_table, but next_cell has to turn it into one.
--- @param lnum integer 1-based
--- @return integer? first 1-based
--- @return integer? last 1-based, inclusive
function M.table_range_at(lnum)
	if not TableParser.is_table_row(read_buffer_line(0, lnum)) or M.in_non_table_block(lnum) then
		return nil
	end
	return M.grow_range(lnum, lnum, TableParser.is_table_row)
end

---Locates a buffer position (clamped into the table) as a model cell
---@alias LocateFn fun(lnum: integer, byte_col: integer): TableCursor

---Model transform: returns the new cursor cell, `true` to keep the cursor where it is,
---or nil when there's nothing to do. `cur` is nil if the cursor is outside the table.
---@alias TableTransform fun(model: TableModel, cur: TableCursor?, locate: LocateFn): TableCursor|true|nil

--- Parse the table at lines `first..last`, transform it, write it back aligned and
--- move the cursor. The buffer is only written when the text changes.
--- @param first integer 1-based
--- @param last integer 1-based, inclusive
--- @param transform TableTransform
--- @param move_only? boolean only move the cursor, in the text as it is; the transform
--- must not change the model
--- @return boolean false when there's no table or the transform had nothing to do
function M.apply(first, last, transform, move_only)
	local Model = require("markdown-table.model")
	local lines = vim.api.nvim_buf_get_lines(0, first - 1, last, false)
	local model = Model.parse(lines)
	if not model then
		return false
	end
	local function locate(lnum, byte_col)
		lnum = math.max(first, math.min(last, lnum))
		return Model.locate(model, lines, lnum - first + 1, byte_col)
	end
	local row, col = unpack(vim.api.nvim_win_get_cursor(0))
	local cur = (row >= first and row <= last) and locate(row, col) or nil

	local target = transform(model, cur, locate)
	if target == nil then
		return false
	end
	if move_only then
		if type(target) == "table" then
			local line_idx, byte_col = Model.source_position(model, lines, target)
			vim.api.nvim_win_set_cursor(0, { first + line_idx - 1, byte_col })
		end
		return true
	end
	local out, starts = Model.render(model)
	if not vim.deep_equal(out, lines) then
		vim.api.nvim_buf_set_lines(0, first - 1, last, false, out)
	end
	if type(target) == "table" then
		local line = Model.row_to_line(target.row)
		local target_col = math.max(1, math.min(model.ncols, target.col))
		local content = target.row > 0 and model.rows[target.row][target_col] or ""
		local offset = math.min(target.offset, #content)
		vim.api.nvim_win_set_cursor(0, { first + line - 1, starts[line][target_col] + offset })
	end
	return true
end

--- check if provided position is inside table position
--- @param pos CursorPosition
--- @param table_pos TablePosition
--- @return boolean
function M.is_cursor_inside_table(pos, table_pos)
	return pos[2] >= table_pos.line_start and pos[2] <= table_pos.line_end
end

return M
