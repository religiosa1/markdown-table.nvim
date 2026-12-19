-- Built-in sort key getters, modelled on org-table-sort-lines' a/n/t types.
local M = {}

---Case-insensitive text
---@param text string
---@return string
function M.alpha(text)
	return vim.fn.tolower(text)
end

---Leading number; anything else counts as 0, like org's string-to-number
---@param text string
---@return number
function M.numeric(text)
	return tonumber(text:match("^[+-]?%d*%.?%d+")) or 0
end

---Seconds: an ISO date with an optional time, else a `H:MM[:SS]` duration; unparsable is 0
---@param text string
---@return number
function M.time(text)
	local hour_str, min_str, sec_str = text:match("(%d+):(%d%d):?(%d?%d?)")
	local hour, min, sec = tonumber(hour_str) or 0, tonumber(min_str) or 0, tonumber(sec_str) or 0
	local year, month, day = text:match("(%d%d%d%d)-(%d%d)-(%d%d)")
	if year then
		return os.time({
			year = tonumber(year) --[[@as integer]],
			month = tonumber(month) --[[@as integer]],
			day = tonumber(day) --[[@as integer]],
			hour = hour,
			min = min,
			sec = sec,
		})
	end
	return hour * 3600 + min * 60 + sec -- 0 when unparsable
end

return M
