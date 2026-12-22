local M = {}

--- Rows of raw cell text from TSV lines; blank lines are skipped.
--- No TSV quoting: cells are split on tabs as is.
--- @param lines string[]
--- @return string[][]
function M.read(lines)
	local rows = {}
	for _, line in ipairs(lines) do
		if vim.trim(line) ~= "" then
			rows[#rows + 1] = vim.split(line, "\t", { plain = true })
		end
	end
	return rows
end

--- TSV lines from rows of raw cell text
--- @param rows string[][]
--- @param skip_header? boolean drop row 1
--- @return string[]
function M.render(rows, skip_header)
	local out = {}
	for r = skip_header and 2 or 1, #rows do
		out[#out + 1] = table.concat(rows[r], "\t")
	end
	return out
end

return M
