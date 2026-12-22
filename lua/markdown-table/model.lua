local TableParser = require("markdown-table.parser")

local M = {}

---Parsed table: trimmed cells only, the separator row is regenerated on render.
---@class TableModel
---@field indent string text left of the leading pipe
---@field rows string[][] `rows[1]` is the header, the rest is the body; every row has `ncols` cells
---@field align ColumnAlign[] per column, from the separator's `:` markers
---@field ncols integer
---@field has_separator boolean whether the source had a separator on its 2nd line
---@field header_ncols? integer cell count of the source header, for re-splitting source lines

---Cell under the cursor. `row` is a model row, 0 when on the separator line.
---@class TableCursor
---@field row integer
---@field col integer 1-based column
---@field offset integer byte offset into the trimmed cell content

---Inner cells of a row. A missing trailing pipe makes the tail a cell, like org does with `|q`.
---@param line string
---@param max_cells integer see `TableParser.split_row`
---@return string[] cells untrimmed
local function get_row_cells(line, max_cells)
	local segs = TableParser.split_row(line, max_cells)
	local cells = { unpack(segs, 2, #segs - 1) }
	if #segs > 1 and vim.trim(segs[#segs]) ~= "" then
		cells[#cells + 1] = segs[#segs]
	end
	return cells
end

---Trimmed cell content, with code span pipes escaped (see `TableParser.split_row`)
---@param cell string
---@return string
local function normalize_cell(cell)
	return (TableParser.escape_bare_pipes(vim.trim(cell)))
end

---@param cells string[]
---@return boolean
local function is_separator(cells)
	if #cells == 0 then
		return false
	end
	for _, cell in ipairs(cells) do
		if not TableParser.is_separator_cell(cell) then
			return false
		end
	end
	return true
end

---Pad every row to `ncols` cells and default the missing alignments
---@param model TableModel
---@return TableModel
local function fill(model)
	for c = 1, model.ncols do
		model.align[c] = model.align[c] or false
	end
	for _, row in ipairs(model.rows) do
		M.pad_row(row, model.ncols)
	end
	return model
end

---@param lines string[] table lines, header first
---@return TableModel? nil if there are no cells at all
function M.parse(lines)
	if #lines == 0 then
		return nil
	end
	local model = {
		indent = TableParser.split_row(lines[1])[1]:match("^%s*"),
		rows = {},
		align = {},
		ncols = 0,
		has_separator = false,
		header_ncols = TableParser.header_ncols(lines[1]),
	}
	for i, line in ipairs(lines) do
		local cells = get_row_cells(line, model.header_ncols)
		if i == 2 and is_separator(cells) then
			model.has_separator = true
			for c, cell in ipairs(cells) do
				model.align[c] = TableParser.parse_align(cell)
			end
		else
			model.rows[#model.rows + 1] = vim.tbl_map(normalize_cell, cells)
		end
		model.ncols = math.max(model.ncols, #cells)
	end
	if model.ncols == 0 then
		return nil
	end
	return fill(model)
end

---Model of rows of cell content, with a separator and no alignment
---@param rows string[][] header first; short rows are padded in place
---@param indent? string
---@return TableModel
function M.from_rows(rows, indent)
	local ncols = 0
	for _, row in ipairs(rows) do
		ncols = math.max(ncols, #row)
	end
	return fill({ indent = indent or "", rows = rows, align = {}, ncols = ncols, has_separator = true })
end

---@param row string[]
---@param ncols integer
function M.pad_row(row, ncols)
	for c = #row + 1, ncols do
		row[c] = ""
	end
end

---@param ncols integer
---@return string[]
function M.blank_row(ncols)
	local row = {}
	M.pad_row(row, ncols)
	return row
end

---Line index of a model row in the rendered table (separator always present)
---@param row integer model row, 0 for the separator
---@return integer
function M.row_to_line(row)
	if row == 0 then
		return 2
	end
	return row == 1 and 1 or row + 1
end

---Inverse of `row_to_line`
---@param line integer
---@return integer
local function line_to_row(line)
	if line == 2 then
		return 0
	end
	return line == 1 and 1 or line - 1
end

---Aligned table lines, see `TableParser.align_column` for the layout
---@param model TableModel
---@return string[] lines
---@return integer[][] starts `starts[line][col]` 0-based byte column of each cell's content
function M.render(model)
	local columns, lefts = {}, {}
	for c = 1, model.ncols do
		local col = { model.rows[1][c], "" }
		for r = 2, #model.rows do
			col[r + 1] = model.rows[r][c]
		end
		columns[c], lefts[c] = TableParser.align_column(col, model.align[c])
	end

	local lines, starts = TableParser.render_columns(columns), {}
	for line_idx, line in ipairs(lines) do
		lines[line_idx] = model.indent .. line
		starts[line_idx] = {}
		local pos = #model.indent + 1 -- past "|"
		for c = 1, model.ncols do
			starts[line_idx][c] = pos + 1 + lefts[c][line_idx]
			pos = pos + #columns[c][line_idx] + 1
		end
	end
	return lines, starts
end

---Where a model cell's content starts in the source lines it was parsed from, for moving
---the cursor without rerendering; one space into a blank cell, like the rendered layout
---@param model TableModel
---@param lines string[]
---@param target TableCursor
---@return integer line_idx 1-based index into `lines`
---@return integer byte_col 0-based
function M.source_position(model, lines, target)
	local line_idx = model.has_separator and M.row_to_line(target.row) or target.row
	local segs = TableParser.split_row(lines[line_idx], model.header_ncols)
	-- a short row has no such cell: its last one
	local col = math.max(1, math.min(target.col, #segs - 2))
	local pos = col -- the pipes before the cell
	for i = 1, col do
		pos = pos + #segs[i]
	end
	local seg = segs[col + 1] or ""
	local content = vim.trim(seg)
	if content == "" then
		return line_idx, pos + math.min(1, #seg)
	end
	return line_idx, pos + #seg:match("^%s*") + math.min(target.offset, #content)
end

---Cell under a byte position of a source table line.
---A pipe belongs to the cell on its right; text past the last pipe to the last cell.
---@param model TableModel
---@param lines string[] source lines the model was parsed from
---@param line_idx integer 1-based index into `lines`
---@param byte_col integer 0-based byte column
---@return TableCursor
function M.locate(model, lines, line_idx, byte_col)
	local row = model.has_separator and line_to_row(line_idx) or line_idx

	local segs = TableParser.split_row(lines[line_idx], model.header_ncols)
	local hit, hit_start = #segs, 0
	local pos = 0
	for i, seg in ipairs(segs) do
		hit_start = pos
		-- a pipe sits at pos + #seg: not < that, so it falls through to the next segment
		if byte_col < pos + #seg then
			hit = i
			break
		end
		pos = pos + #seg + 1
	end

	if hit == 1 then -- indent or the leading pipe
		return { row = row, col = 1, offset = 0 }
	end
	if hit == #segs and hit > 2 and vim.trim(segs[hit]) == "" then
		-- past the trailing pipe: end of the last cell
		hit = hit - 1
		byte_col = math.huge
	end
	local seg = segs[hit]
	local content = vim.trim(seg)
	local offset = math.max(0, math.min(#content, byte_col - (hit_start + #seg:match("^%s*"))))
	-- parse escapes code span pipes: count the backslashes it adds before the cursor
	local _, added = TableParser.escape_bare_pipes(content:sub(1, offset))
	return {
		row = row,
		col = math.min(hit - 1, model.ncols),
		offset = offset + added,
	}
end

return M
