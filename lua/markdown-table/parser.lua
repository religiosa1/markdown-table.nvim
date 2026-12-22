local M = {}

--- Check if a string is a markdown-table-row-like (starts with an optional indent + `|`)
--- @param line string? line to test, nil is treated as not-a-row
--- @return boolean value of whether the line looks like a markdown table row
function M.is_table_row(line)
	return line ~= nil and line:match("^%s*|") ~= nil
end

--- Position past the code span opened by the backtick run at `pos`, or past the run
--- alone when no run of the same length closes it (its backticks are literal then).
--- @param line string
--- @param pos integer 1-based start of the backtick run
--- @return integer
local function skip_code_span(line, pos)
	local run = #line:match("^`+", pos)
	local from = pos + run
	while true do
		local s, e = line:find("`+", from)
		if not s then
			return pos + run
		end
		if e - s + 1 == run then
			return e + 1
		end
		from = e + 1
	end
end

--- @param line string
--- @param code_spans boolean a bare `|` inside a code span doesn't split
--- @return string[]
local function scan_row(line, code_spans)
	-- byte scan so a `\|` stays inside its cell, and the char before each pipe is
	-- kept (a regex split would eat both). there's seemingly a discrepancy between
	-- how CommonMark and github-flavored parsers handle r'\\|' vs '\|', but it's
	-- such an edge case that I just ignore it.
	local cells = {}
	local seg_start = 1
	local pos = 1
	while pos <= #line do
		local c = line:sub(pos, pos)
		if c == "\\" then
			pos = pos + 2 -- skip the escaped char
		elseif c == "`" and code_spans then
			pos = skip_code_span(line, pos)
		elseif c == "|" then
			table.insert(cells, line:sub(seg_start, pos - 1))
			seg_start = pos + 1
			pos = pos + 1
		else
			pos = pos + 1
		end
	end
	table.insert(cells, line:sub(seg_start))
	return cells
end

--- Split a table row into segments delimited by unescaped `|`.
--- `cells[1]` is the text left of the leading pipe (usually indentation), `cells[#cells]`
--- is the text right of the trailing pipe; the actual columns are `cells[2 .. #cells-1]`.
--- Unlike GFM, a row that'd have more cells than `max_cells` doesn't split on a bare `|`
--- inside a code span: it's a common slip, and `escape_bare_pipes` writes it back as
--- GFM's `\|`. Only past `max_cells`, as backticks in two cells (`` ` `` | `` ` ``) pair
--- up into a span too, and would merge valid cells.
--- @param line string
--- @param max_cells? integer the header's cell count, see `header_ncols`
--- @return string[]
function M.split_row(line, max_cells)
	local cells = scan_row(line, false)
	if max_cells and #cells - 2 > max_cells then
		local lenient = scan_row(line, true)
		if #lenient < #cells then
			return lenient
		end
	end
	return cells
end

--- Cell count of a table's header row, the `max_cells` of `split_row` for its rows
--- @param header string
--- @return integer
function M.header_ncols(header)
	return #M.split_row(header) - 2
end

--- Escape every `|` that isn't escaped yet. Within a cell those can only come from code
--- spans (see `split_row`), where GFM needs `\|` too.
--- @param text string
--- @return string
--- @return integer count of escaped pipes
function M.escape_bare_pipes(text)
	if not text:find("|", 1, true) then -- runs on every cell of every realign
		return text, 0
	end
	local out, count = {}, 0
	local pos = 1
	while pos <= #text do
		local c = text:sub(pos, pos)
		if c == "\\" then
			out[#out + 1] = text:sub(pos, pos + 1)
			pos = pos + 2
		else
			if c == "|" then
				out[#out + 1] = "\\"
				count = count + 1
			end
			out[#out + 1] = c
			pos = pos + 1
		end
	end
	return table.concat(out), count
end

--- Raw text into cell content: every `|` escaped
--- @param text string
--- @return string
function M.escape_pipes(text)
	return (text:gsub("|", "\\|"))
end

--- Cell content into raw text: `\|` unescaped
--- @param text string
--- @return string
function M.unescape_pipes(text)
	return (text:gsub("\\|", "|"))
end

--- Join cells with `|`. Inner cells only yields a borderless row; a full `split_row`
--- list (empty outer extras included) yields a bordered row. Same op either way, so a
--- borderless register block and a real table row can't drift apart.
--- @param cells string[]
--- @return string
function M.join_inner(cells)
	return table.concat(cells, "|")
end

-- This is literally the same thing, but just keeping it here for semantic difference
--
--- Rebuild a bordered row from a full `split_row` list (outer extras + inner columns).
--- @type fun(cells: string[]): string cells as split_row returns them, with left and right extras
M.join_row = M.join_inner

--- A header separator cell, e.g. ` :--: `
--- @param cell string
--- @return boolean
function M.is_separator_cell(cell)
	return cell:match("^%s*:?%-+:?%s*$") ~= nil
end

---@alias ColumnAlign "left" | "center" | "right" | false

--- Alignment from a separator cell's `:` markers; false for a non-separator cell
--- @param cell string?
--- @return ColumnAlign
function M.parse_align(cell)
	if cell == nil or not M.is_separator_cell(cell) then
		return false
	end
	cell = vim.trim(cell)
	local left, right = cell:sub(1, 1) == ":", cell:sub(-1) == ":"
	if left and right then
		return "center"
	end
	return right and "right" or left and "left" or false
end

--- @param width integer at least 3
--- @param align ColumnAlign
--- @return string
local function separator_cell(width, align)
	if align == "center" then
		return ":" .. string.rep("-", width - 2) .. ":"
	elseif align == "right" then
		return string.rep("-", width - 1) .. ":"
	elseif align == "left" then
		return ":" .. string.rep("-", width - 1)
	end
	return string.rep("-", width)
end

--- Pad cell content to a column's display width, as `" content "`
--- @param text string trimmed content
--- @param text_width integer its display width
--- @param width integer the column's display width
--- @param align ColumnAlign
--- @return string padded
--- @return integer left padding of the content, past the leading space
function M.pad_cell(text, text_width, width, align)
	local gap = width - text_width
	local left = align == "right" and gap or align == "center" and math.floor(gap / 2) or 0
	return " " .. string.rep(" ", left) .. text .. string.rep(" ", gap - left) .. " ", left
end

--- Align one column (column-major, header first), loosely matching prettier's layout: trim every
--- cell and pad it to the column's display width (min 3, center pads left-floor); row 2
--- becomes the header separator. The single place that decides cell width and padding.
--- @param cells string[]
--- @param align? ColumnAlign defaults to the markers of the separator cell (row 2)
--- @return string[] cells as `" content "`, ready for join_row
--- @return integer[] lefts left padding of each cell's content, past the leading space
function M.align_column(cells, align)
	if align == nil then
		align = M.parse_align(cells[2])
	end
	local width = 3 -- a separator needs at least 3 dashes
	local trimmed, widths = {}, {}
	for r, cell in ipairs(cells) do
		trimmed[r] = vim.trim(cell)
		if r ~= 2 then
			widths[r] = vim.fn.strdisplaywidth(trimmed[r])
			width = math.max(width, widths[r])
		end
	end
	local out, lefts = {}, {}
	for r, cell in ipairs(trimmed) do
		if r == 2 then
			out[r], lefts[r] = " " .. separator_cell(width, align) .. " ", 0
		else
			out[r], lefts[r] = M.pad_cell(cell, widths[r], width, align)
		end
	end
	return out, lefts
end

--- Bordered table lines from column-major cells of equal height.
--- @param columns string[][]
--- @return string[]
function M.render_columns(columns)
	local lines = {}
	for r = 1, #columns[1] do
		local row = { "" } -- empty outer extras yield the border pipes
		for c, col in ipairs(columns) do
			row[c + 1] = col[r]
		end
		row[#row + 1] = ""
		lines[r] = M.join_row(row)
	end
	return lines
end

--- Pluck a range of inner columns from already-split rows into a column-major 2d list.
--- `result[i]` is the i-th plucked column: its cell for every input row (header,
--- separator, body). Serialization to/from a register lives in the `registers` module.
--- @param rows string[][] each element is a `split_row` result for one line
--- @param from integer 1-based inner column index (inclusive)
--- @param to integer 1-based inner column index (inclusive)
--- @return string[][] column-major cells
function M.pluck_columns(rows, from, to)
	local columns = {}
	for _, cells in ipairs(rows) do
		for c = from, to do
			local col = c - from + 1
			columns[col] = columns[col] or {}
			-- inner column c lives at cells[c + 1] (cells[1] is the left extra)
			columns[col][#columns[col] + 1] = cells[c + 1] or ""
		end
	end
	return columns
end

return M
