-- Cell and table textobjects, with evil-org's (`ae`/`ar`) idea of around and inner.
-- Regions are in mini.ai's format, the native mappings select the same ones.
local EditTable = require("markdown-table.edit-table")
local TableParser = require("markdown-table.parser")
local Model = require("markdown-table.model")

local M = {}

---@alias TextobjectKind "cell" | "table"
---@alias TextobjectType "a" | "i"

---@class TextobjectPosition
---@field line integer 1-based
---@field col integer 1-based byte column

---@class TextobjectRegion
---@field from TextobjectPosition
---@field to? TextobjectPosition inclusive; nil for an empty region, right before `from`
---@field vis_mode "v" | "V"

---Regions of a row's cells. Around is what `d` has to remove for a valid row: the padding
---and the pipe on the right. Inner is the trimmed content, empty in a blank cell.
---@param line string
---@param lnum integer
---@param max_cells integer see `TableParser.split_row`
---@param ai_type TextobjectType
---@return TextobjectRegion[]
local function row_regions(line, lnum, max_cells, ai_type)
	local segs = TableParser.split_row(line, max_cells)
	local regions = {}
	local start = #segs[1] + 2 -- past the leading pipe
	for i = 2, #segs do
		local seg = segs[i]
		local has_pipe = i < #segs
		local content = vim.trim(seg)
		if not has_pipe and content == "" then
			break -- right of the trailing pipe
		end
		local first, last
		if ai_type == "a" then
			first, last = start, start + #seg - (has_pipe and 0 or 1)
		elseif content == "" then
			first = start + math.min(1, #seg)
		else
			first = start + #seg:match("^%s*")
			last = first + #content - 1
		end
		regions[#regions + 1] = {
			from = { line = lnum, col = first },
			to = last and { line = lnum, col = last },
			vis_mode = "v",
		}
		start = start + #seg + 1
	end
	return regions
end

---@return integer? first 1-based
---@return integer? last 1-based, inclusive
---@return string[]? lines
---@return TableModel? model
local function table_at_cursor()
	local first, last = EditTable.table_range_at(vim.fn.line("."))
	if not first or not last then
		return nil
	end
	local lines = vim.api.nvim_buf_get_lines(0, first - 1, last, false)
	local model = Model.parse(lines)
	if not model or not model.has_separator then
		return nil
	end
	return first, last, lines, model
end

---Cell under the cursor; nil outside a table and on the separator row
---@param ai_type TextobjectType
---@return TextobjectRegion?
function M.cell(ai_type)
	local first, _, lines, model = table_at_cursor()
	if not first or not lines or not model then
		return nil
	end
	local lnum, byte_col = unpack(vim.api.nvim_win_get_cursor(0))
	local line_idx = lnum - first + 1
	local cur = Model.locate(model, lines, line_idx, byte_col)
	if cur.row == 0 then
		return nil
	end
	return row_regions(lines[line_idx], lnum, model.header_ncols, ai_type)[cur.col]
end

---Every cell of the table under the cursor but the cursor's own one
---@param ai_type TextobjectType
---@return TextobjectRegion[]
function M.other_cells(ai_type)
	local first, _, lines, model = table_at_cursor()
	if not first or not lines or not model then
		return {}
	end
	local current = M.cell(ai_type)
	local regions = {}
	for i, line in ipairs(lines) do
		if i ~= 2 then -- the separator
			for _, region in ipairs(row_regions(line, first + i - 1, model.header_ncols, ai_type)) do
				if not current or not vim.deep_equal(region.from, current.from) then
					regions[#regions + 1] = region
				end
			end
		end
	end
	return regions
end

---Table under the cursor, linewise; around includes the blank lines below it, like `ap`
---@param ai_type TextobjectType
---@return TextobjectRegion?
function M.table(ai_type)
	local first, last = table_at_cursor()
	if not first or not last then
		return nil
	end
	if ai_type == "a" then
		_, last = EditTable.grow_range(last, last, function(line)
			return vim.trim(line) == ""
		end)
	end
	return {
		from = { line = first, col = 1 },
		to = { line = last, col = math.max(1, #vim.fn.getline(last)) },
		vis_mode = "V",
	}
end

---Visually select a region, for `x` and `o` mappings
---@param region TextobjectRegion
function M.select(region)
	local from, to = region.from, region.to
	if not to then
		-- an operator can't act on nothing: take a space of the blank cell's padding
		local line = vim.fn.getline(from.line)
		local col = line:sub(from.col, from.col) == "|" and from.col - 1 or from.col
		if not line:sub(col, col):match("%s") then
			return -- `||`
		end
		from = { line = from.line, col = col }
		to = from
	end
	if EditTable.is_visual_mode() then
		vim.cmd("normal! \27")
	end
	vim.api.nvim_win_set_cursor(0, { from.line, from.col - 1 })
	vim.cmd("normal! " .. region.vis_mode)
	vim.api.nvim_win_set_cursor(0, { to.line, to.col - 1 })
end

return M
