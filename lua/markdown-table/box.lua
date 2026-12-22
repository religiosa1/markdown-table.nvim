-- Box-drawing tables, as drawn by CLI tools (duckdb, LLM chats):
-- ┌──────┬──────┐
-- │ Name │ Pipe │
-- ├──────┼──────┤
-- │ Foo  │ a|b  │
-- └──────┴──────┘

local TableParser = require("markdown-table.parser")

local M = {}

-- U+2500..U+257F, the box-drawing block, is \226\148\128 .. \226\149\191 in UTF-8
local BOX_CHAR = "\226[\148\149][\128-\191]"
local VERTICALS = { "│", "┃", "║" }

--- A line of a box table: starts with a box-drawing char
--- @param line string?
--- @return boolean
function M.is_box_line(line)
	return line ~= nil and line:match("^%s*" .. BOX_CHAR) ~= nil
end

--- A border or row separator: box-drawing chars only, and not just verticals, as
--- those make a row of blank cells
--- @param line string
--- @return boolean
local function is_rule(line)
	for _, vertical in ipairs(VERTICALS) do
		line = line:gsub(vertical, "")
	end
	local rest, nbox = line:gsub(BOX_CHAR, "")
	return nbox > 0 and rest:match("^%s*$") ~= nil
end

--- Cells of a data row, trimmed. Like markdown rows, text past a missing right border
--- is the last cell.
--- @param line string
--- @return string[]
local function split_cells(line)
	for _, vertical in ipairs(VERTICALS) do
		line = line:gsub(vertical, "\0")
	end
	local segs = vim.split(vim.trim(line), "\0", { plain = true })
	local last = segs[#segs] == "" and #segs - 1 or #segs
	return vim.tbl_map(vim.trim, vim.list_slice(segs, 2, last))
end

--- Joins the cells of a row wrapped over several lines
--- @param lines string[][]
--- @return string[]
local function merge_wrapped(lines)
	local row = {}
	for _, cells in ipairs(lines) do
		for c, cell in ipairs(cells) do
			if cell ~= "" then
				row[c] = row[c] and row[c] .. " " .. cell or cell
			end
		end
	end
	for c = 1, #row do
		row[c] = row[c] or ""
	end
	return row
end

--- Rows of raw cell text from box table lines, header first. Lines that aren't table rows
--- (borders, captions, footers) are skipped.
--- When rules separate body rows too, the lines between two rules are one row wrapped
--- over several lines (LLM chats); otherwise every line is a row (duckdb).
--- @param lines string[]
--- @return string[][] rows
--- @return string indent of the first row
function M.read(lines)
	local groups, group, indent = {}, nil, nil
	for _, line in ipairs(lines) do
		if M.is_box_line(line) then
			if is_rule(line) then
				group = nil
			else
				indent = indent or line:match("^%s*")
				if not group then
					group = {}
					groups[#groups + 1] = group
				end
				group[#group + 1] = split_cells(line)
			end
		end
	end

	-- a ruled-off group narrower than the header is a footer, like duckdb's row count
	local header_width = groups[1] and #groups[1][1] or 0
	while #groups > 1 and #groups[#groups][1] < header_width do
		groups[#groups] = nil
	end

	local rows = {}
	-- header and a single body group: nothing separates body rows, so no wrapping either
	local wrapped = #groups > 2
	for _, lines_of_group in ipairs(groups) do
		if wrapped then
			rows[#rows + 1] = merge_wrapped(lines_of_group)
		else
			vim.list_extend(rows, lines_of_group)
		end
	end
	return rows, indent or ""
end

--- Box table lines; a rule separates the header (row 1)
--- @param model TableModel cells as raw text
--- @param skip_header? boolean drop row 1, and the header rule with it
--- @return string[]
function M.render(model, skip_header)
	local rows, align, indent = model.rows, model.align, model.indent
	if skip_header then
		rows = vim.list_slice(rows, 2)
	end
	if #rows == 0 then
		return {}
	end
	local widths, cell_widths = {}, {}
	for r, row in ipairs(rows) do
		cell_widths[r] = {}
		for c, cell in ipairs(row) do
			cell_widths[r][c] = vim.fn.strdisplaywidth(cell)
			widths[c] = math.max(widths[c] or 0, cell_widths[r][c])
		end
	end

	local function rule(left, mid, right)
		local segs = {}
		for c, width in ipairs(widths) do
			segs[c] = string.rep("─", width + 2)
		end
		return indent .. left .. table.concat(segs, mid) .. right
	end

	local function data_row(r)
		local parts = {}
		for c, cell in ipairs(rows[r]) do
			parts[c] = TableParser.pad_cell(cell, cell_widths[r][c], widths[c], align[c])
		end
		return indent .. "│" .. table.concat(parts, "│") .. "│"
	end

	local out = { rule("┌", "┬", "┐") }
	for r = 1, #rows do
		out[#out + 1] = data_row(r)
		if r == 1 and #rows > 1 and not skip_header then
			out[#out + 1] = rule("├", "┼", "┤")
		end
	end
	out[#out + 1] = rule("└", "┴", "┘")
	return out
end

return M
