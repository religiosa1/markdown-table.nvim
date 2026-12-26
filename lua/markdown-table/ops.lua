-- Pure table-model transforms. Each takes the model and the cursor cell, mutates the
-- model and returns where the cursor should go, or nil when there's nothing to do.
local Model = require("markdown-table.model")

local M = {}

---@param row integer
---@param col integer
---@return TableCursor
local function cell(row, col)
	return { row = row, col = col, offset = 0 }
end

---Cursor moved to another cell, keeping its offset
---@param cur TableCursor
---@param row integer
---@param col integer
---@return TableCursor
local function moved(cur, row, col)
	return { row = row, col = col, offset = cur.offset }
end

local deltas = { up = { -1, 0 }, down = { 1, 0 }, left = { 0, -1 }, right = { 0, 1 } }

---Next cell, appending a blank row past the last one (org's TAB)
---@param model TableModel
---@param cur TableCursor
---@param no_grow? boolean nil past the last cell instead of appending a row
---@return TableCursor?
function M.next_cell(model, cur, no_grow)
	local row, col = cur.row, cur.col
	if row == 0 then -- separator: carry on as from the end of the header
		row, col = 1, model.ncols
	end
	if col < model.ncols then
		return cell(row, col + 1)
	end
	if row == #model.rows then
		if no_grow then
			return nil
		end
		table.insert(model.rows, Model.blank_row(model.ncols))
	end
	return cell(row + 1, 1)
end

---Same column in the next row (org's RET). Like org, a blank row is added when the next
---line is past the table or an hline: here the header's separator, so from the header
---it's a new first body row.
---@param model TableModel
---@param cur TableCursor
---@param no_grow? boolean never add a row: nil past the last one, the next row from the header
---@return TableCursor?
function M.next_row(model, cur, no_grow)
	local target = cur.row == 0 and 2 or cur.row + 1
	if no_grow then
		return target <= #model.rows and cell(target, cur.col) or nil
	end
	if cur.row == 1 or target > #model.rows then
		table.insert(model.rows, target, Model.blank_row(model.ncols))
	end
	return cell(target, cur.col)
end

---Previous cell, skipping the separator (org's S-TAB)
---@param model TableModel
---@param cur TableCursor
---@return TableCursor?
function M.prev_cell(model, cur)
	local row, col = cur.row, cur.col
	if row == 0 then
		return cell(1, model.ncols)
	end
	if col > 1 then
		return cell(row, col - 1)
	end
	if row == 1 then
		return nil
	end
	return cell(row - 1, model.ncols)
end

---Blank row before/after the cursor row; on the header or separator it becomes the first body row
---@param model TableModel
---@param cur TableCursor
---@param position? "before" | "after" default "after"
---@param keep_cursor? boolean stay in the cursor's cell instead of moving into the new row
---@return TableCursor
function M.insert_row(model, cur, position, keep_cursor)
	local at
	if cur.row <= 1 then
		at = 2
	else
		at = position == "before" and cur.row or cur.row + 1
	end
	table.insert(model.rows, at, Model.blank_row(model.ncols))
	if keep_cursor then
		return moved(cur, at <= cur.row and cur.row + 1 or cur.row, cur.col)
	end
	return cell(at, 1)
end

---@alias Direction "up" | "down" | "left" | "right"
---@alias HeaderMoveMode "swap" | "fixed"

---@param model TableModel
---@param cur TableCursor
---@param direction "up" | "down"
---@param header_mode? HeaderMoveMode "swap" (default) lets the header and the first body row trade places
---@return TableCursor?
function M.move_row(model, cur, direction, header_mode)
	if cur.row == 0 then
		return nil
	end
	local target = cur.row + deltas[direction][1]
	if target < 1 or target > #model.rows then
		return nil
	end
	if (target == 1 or cur.row == 1) and header_mode == "fixed" then
		return nil
	end
	model.rows[cur.row], model.rows[target] = model.rows[target], model.rows[cur.row]
	return moved(cur, target, cur.col)
end

---Swap the cursor column with its neighbour; alignment markers go along
---@param model TableModel
---@param cur TableCursor
---@param direction "left" | "right"
---@return TableCursor?
function M.move_column(model, cur, direction)
	local col = cur.col
	local target = col + deltas[direction][2]
	if target < 1 or target > model.ncols then
		return nil
	end
	for _, row in ipairs(model.rows) do
		row[col], row[target] = row[target], row[col]
	end
	model.align[col], model.align[target] = model.align[target], model.align[col]
	return moved(cur, cur.row, target)
end

---Cell carried across several move_cell calls. move_cell fills it in: pass the same
---table to every move of one carry.
---@class CellCarry
---@field origin? TableCursor where the carried cell started
---@field at? TableCursor where it is now

---Swap the cursor cell with its neighbour; up/down crosses the separator, like org.
---With `carry`, the carried cell is swapped with the target and the previous swap is put
---back, so a series of moves swaps just two cells rather than shifting every cell on the
---path. If the cursor isn't on the carried cell any more, the carry restarts from it.
---@param model TableModel
---@param cur TableCursor
---@param direction Direction
---@param carry? CellCarry
---@return TableCursor?
function M.move_cell(model, cur, direction, carry)
	if cur.row == 0 then
		return nil
	end
	local delta = deltas[direction]
	local row, col = cur.row + delta[1], cur.col + delta[2]
	if row < 1 or row > #model.rows or col < 1 or col > model.ncols then
		return nil
	end
	local rows = model.rows
	local function swap(a, b)
		rows[a.row][a.col], rows[b.row][b.col] = rows[b.row][b.col], rows[a.row][a.col]
	end
	local target = cell(row, col)
	local origin = carry and carry.origin
	local at = carry and carry.at
	local continues = origin
		and at
		and at.row == cur.row
		and at.col == cur.col
		and origin.row >= 1
		and origin.row <= #rows
		and origin.col >= 1
		and origin.col <= model.ncols
	if continues then
		swap(origin, cur) -- put back the previous swap
		swap(origin, target)
	else
		swap(cur, target)
	end
	if carry then
		carry.origin = continues and origin or cell(cur.row, cur.col)
		carry.at = target
	end
	return moved(cur, row, col)
end

---Blank every cell in the rectangle between two cursors (the same cursor for one cell)
---@param model TableModel
---@param cur TableCursor
---@param other_end? TableCursor
---@return TableCursor? # nil when there's only the separator to blank
function M.blank_cells(model, cur, other_end)
	other_end = other_end or cur
	local row_from = math.max(1, math.min(cur.row, other_end.row))
	local row_to = math.max(cur.row, other_end.row)
	if row_to == 0 then
		return nil
	end
	for r = row_from, row_to do
		for c = math.min(cur.col, other_end.col), math.max(cur.col, other_end.col) do
			model.rows[r][c] = ""
		end
	end
	return cell(math.max(1, cur.row), cur.col)
end

---@class SortArgs
---@field get fun(text: string): any sort key of a cell
---@field reverse? boolean
---@field first_row? integer first model row to sort (clamped to the body)
---@field last_row? integer last model row to sort (clamped to the body)

---Stable sort of the body rows by the cursor column; the cursor stays on its line
---@param model TableModel
---@param cur TableCursor
---@param args SortArgs
---@return TableCursor
function M.sort(model, cur, args)
	local first = math.max(2, args.first_row or 2)
	local last = math.min(#model.rows, args.last_row or #model.rows)
	local items = {}
	for r = first, last do
		items[#items + 1] = { key = args.get(model.rows[r][cur.col]), idx = r, row = model.rows[r] }
	end
	table.sort(items, function(a, b)
		if a.key ~= b.key then
			if args.reverse then
				return a.key > b.key
			end
			return a.key < b.key
		end
		return a.idx < b.idx
	end)
	for i, item in ipairs(items) do
		model.rows[first + i - 1] = item.row
	end
	return cur
end

return M
