local TableParser = require("markdown-table.parser")

local M = {}

---Parsed table: trimmed cells only, the separator row is regenerated on render.
---@class TableModel
---@field indent string text left of the leading pipe
---@field rows string[][] `rows[1]` is the header, the rest is the body; every row has `ncols` cells
---@field align ColumnAlign[] per column, from the separator's `:` markers
---@field ncols integer
---@field has_separator boolean whether the source had a separator on its 2nd line

---Cell under the cursor. `row` is a model row, 0 when on the separator line.
---@class TableCursor
---@field row integer
---@field col integer 1-based column
---@field offset integer byte offset into the trimmed cell content

---Inner cells of a row. A missing trailing pipe makes the tail a cell, like org does with `|q`.
---@param line string
---@return string[] cells untrimmed
local function get_row_cells(line)
	local segs = TableParser.split_row(line)
	local cells = { unpack(segs, 2, #segs - 1) }
	if #segs > 1 and vim.trim(segs[#segs]) ~= "" then
		cells[#cells + 1] = segs[#segs]
	end
	return cells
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
	}
	for i, line in ipairs(lines) do
		local cells = get_row_cells(line)
		if i == 2 and is_separator(cells) then
			model.has_separator = true
			for c, cell in ipairs(cells) do
				model.align[c] = TableParser.parse_align(cell)
			end
		else
			model.rows[#model.rows + 1] = vim.tbl_map(vim.trim, cells)
		end
		model.ncols = math.max(model.ncols, #cells)
	end
	if model.ncols == 0 then
		return nil
	end
	for c = 1, model.ncols do
		model.align[c] = model.align[c] or false
	end
	for _, row in ipairs(model.rows) do
		M.pad_row(row, model.ncols)
	end
	return model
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

---Cell under a byte position of a source table line.
---A pipe belongs to the cell on its right; text past the last pipe to the last cell.
---@param model TableModel
---@param lines string[] source lines the model was parsed from
---@param line_idx integer 1-based index into `lines`
---@param byte_col integer 0-based byte column
---@return TableCursor
function M.locate(model, lines, line_idx, byte_col)
	local row = model.has_separator and line_to_row(line_idx) or line_idx

	local segs = TableParser.split_row(lines[line_idx])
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
	local offset = byte_col - (hit_start + #seg:match("^%s*"))
	return {
		row = row,
		col = math.min(hit - 1, model.ncols),
		offset = math.max(0, math.min(#vim.trim(seg), offset)),
	}
end

return M
