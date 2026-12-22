local TableParser = require("markdown-table.parser")
local Model = require("markdown-table.model")
local Tsv = require("markdown-table.tsv")
local Box = require("markdown-table.box")

local M = {}

---@alias TableFormat "markdown" | "tsv" | "box"
---@alias ConvertDirection "auto" | "to_tsv" | "to_markdown" | "to_box"

--- Format of the first non-blank line: a markdown table row, a box table line, else TSV
--- @param lines string[]
--- @return TableFormat
function M.detect_format(lines)
	for _, line in ipairs(lines) do
		if vim.trim(line) ~= "" then
			if TableParser.is_table_row(line) then
				return "markdown"
			end
			return Box.is_box_line(line) and "box" or "tsv"
		end
	end
	return "tsv"
end

-- format each direction outputs
local TARGET_FORMAT = { to_markdown = "markdown", to_tsv = "tsv", to_box = "box" }

--- @param format TableFormat of the lines
--- @param direction? ConvertDirection
--- @return "to_tsv" | "to_markdown" | "to_box"
local function resolve(format, direction)
	if direction == nil or direction == "auto" then
		return format == "markdown" and "to_tsv" or "to_markdown"
	end
	return direction --[[@as "to_tsv" | "to_markdown" | "to_box"]]
end

--- Resolve "auto" (or nil): a markdown table into TSV, anything else into markdown
--- @param lines string[]
--- @param direction? ConvertDirection
--- @return "to_tsv" | "to_markdown" | "to_box"
function M.resolve_direction(lines, direction)
	return resolve(M.detect_format(lines), direction)
end

--- Only the second row can be a separator, so a body row of `-` (n/a) cells survives.
--- @param lines string[]
--- @return TableModel cells unescaped, as raw text
local function read_markdown(lines)
	local model = Model.parse(vim.tbl_filter(TableParser.is_table_row, lines)) or Model.from_rows({})
	for _, row in ipairs(model.rows) do
		for c, cell in ipairs(row) do
			row[c] = TableParser.unescape_pipes(cell)
		end
	end
	return model
end

--- A table in any format, with cells as raw text (no markdown escapes)
--- @param lines string[]
--- @param format TableFormat
--- @return TableModel
local function read(lines, format)
	if format == "markdown" then
		return read_markdown(lines)
	elseif format == "box" then
		return Model.from_rows(Box.read(lines))
	end
	return Model.from_rows(Tsv.read(lines))
end

--- @param tbl TableModel cells as raw text
--- @param skip_header? boolean every row is a body row; no header or separator is emitted
--- @return string[]
local function render_markdown(tbl, skip_header)
	local rows = {}
	if skip_header then
		rows[1] = {} -- blank header, dropped after rendering
	end
	for _, row in ipairs(tbl.rows) do
		rows[#rows + 1] = vim.tbl_map(TableParser.escape_pipes, row)
	end
	if #rows == (skip_header and 1 or 0) then
		return {}
	end
	local model = Model.from_rows(rows, tbl.indent)
	model.align = tbl.align
	local out = Model.render(model)
	return skip_header and vim.list_slice(out, 3) or out
end

---@class ConvertOpts
---@field direction? ConvertDirection default "auto": a markdown table into TSV, TSV or a box table into markdown
---@field skip_header? boolean drop the header row (to TSV or a box), or emit body rows only (to markdown)

--- Convert a table between markdown, TSV and box drawing. The source format is detected.
--- Pipes are escaped in markdown output and unescaped in the rest; TSV and box output
--- drop markdown's separator row, box output keeps its alignment.
--- @param lines string[]
--- @param opts? ConvertOpts
--- @return string[]
function M.convert(lines, opts)
	opts = opts or {}
	local format = M.detect_format(lines)
	local direction = resolve(format, opts.direction)
	-- a forced direction reads its own output format as TSV, e.g. `| x |` into markdown
	if TARGET_FORMAT[direction] == format then
		format = "tsv"
	end
	local tbl = read(lines, format)
	if direction == "to_tsv" then
		return Tsv.render(tbl.rows, opts.skip_header)
	elseif direction == "to_box" then
		return Box.render(tbl, opts.skip_header)
	end
	return render_markdown(tbl, opts.skip_header)
end

return M
