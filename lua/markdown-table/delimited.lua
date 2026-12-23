-- Text tables other than TSV: CSV and whitespace-separated columns

local M = {}

--- Quoted CSV field starting at `pos`, or nil when its quote is never closed
--- @param line string
--- @param pos integer 1-based position of the opening quote
--- @return string? field
--- @return integer? next_pos past the closing quote
local function read_quoted(line, pos)
	local parts = {}
	pos = pos + 1
	while true do
		local close = line:find('"', pos, true)
		if not close then
			return nil
		end
		parts[#parts + 1] = line:sub(pos, close - 1)
		if line:sub(close + 1, close + 1) ~= '"' then
			return table.concat(parts), close + 1
		end
		parts[#parts + 1] = '"'
		pos = close + 2
	end
end

--- @param line string
--- @return string[]
local function split_csv(line)
	local cells, pos = {}, 1
	while true do
		local field, after_quote
		local quote = line:match('^%s*()"', pos)
		if quote then
			field, after_quote = read_quoted(line, quote)
		end
		local text_start = after_quote or pos
		local comma = line:find(",", text_start, true)
		-- text after a closing quote is malformed CSV: kept, so nothing is lost
		local text = line:sub(text_start, comma and comma - 1)
		cells[#cells + 1] = vim.trim((field or "") .. text)
		if not comma then
			return cells
		end
		pos = comma + 1
	end
end

--- Leading whitespace common to all non-blank lines
--- @param lines string[]
--- @return string
local function shared_indent(lines)
	local shared
	for _, line in ipairs(lines) do
		if vim.trim(line) ~= "" then
			shared = shared or line:match("^%s*")
			while not vim.startswith(line, shared) do
				shared = shared:sub(1, -2)
			end
		end
	end
	return shared or ""
end

--- @param line string
--- @param min_spaces integer
--- @return string[]
local function split_whitespace(line, min_spaces)
	local spaces = (" "):rep(min_spaces) .. " *"
	local tabbed = line:gsub("%s+$", ""):gsub(" *\t *", "\t"):gsub(spaces, "\t")
	return vim.tbl_map(vim.trim, vim.split(tabbed, "\t", { plain = true }))
end

--- Rows of raw cell text, one per line; blank lines are skipped
--- @param lines string[]
--- @param split fun(line: string): string[]
--- @return string[][]
function M.read_rows(lines, split)
	local rows = {}
	for _, line in ipairs(lines) do
		if vim.trim(line) ~= "" then
			rows[#rows + 1] = split(line)
		end
	end
	return rows
end

--- Rows of raw cell text from CSV lines; blank lines are skipped.
--- A quoted field can't span lines.
--- @param lines string[]
--- @return string[][]
function M.read_csv(lines)
	return M.read_rows(lines, split_csv)
end

--- Rows of raw cell text from lines split on tabs or runs of at least `min_spaces`
--- spaces; blank lines are skipped
--- @param lines string[]
--- @param min_spaces integer
--- @return string[][]
function M.read_whitespace(lines, min_spaces)
	local indent = shared_indent(lines)
	return M.read_rows(lines, function(line)
		-- past the shared indent, a wide gap is a blank first cell; with single spaces
		-- it's more likely uneven indentation
		line = min_spaces > 1 and line:sub(#indent + 1) or vim.trim(line)
		return split_whitespace(line, min_spaces)
	end)
end

return M
