local MT = require("markdown-table")

local tbl = { "| a | b |", "| --- | --- |", "| foo  | b\\|r |", "|     | y |", "", "", "text" }

local function set_buf(lines, row, col)
	vim.bo.filetype = "markdown"
	vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
	vim.api.nvim_win_set_cursor(0, { row, col })
end
local function get_line(row)
	return vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1]
end
local function type_keys(keys)
	vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
end

describe("select_textobject", function()
	local objects = { e = "cell", r = "table" }
	before_each(function()
		for lhs, kind in pairs(objects) do
			for _, ai_type in ipairs({ "a", "i" }) do
				vim.keymap.set({ "x", "o" }, ai_type .. lhs, function()
					MT.select_textobject(kind, ai_type)
				end)
			end
		end
	end)
	after_each(function()
		for lhs in pairs(objects) do
			vim.keymap.del({ "x", "o" }, "a" .. lhs)
			vim.keymap.del({ "x", "o" }, "i" .. lhs)
		end
	end)

	it("changes the trimmed content, also from the padding or the pipe on the left", function()
		for _, col in ipairs({ 0, 1, 3, 6 }) do
			set_buf(tbl, 3, col)
			type_keys("cienew<Esc>")
			assert.same("| new  | b\\|r |", get_line(3))
		end
	end)

	it("keeps escaped pipes in the cell", function()
		set_buf(tbl, 3, 10)
		type_keys("cienew<Esc>")
		assert.same("| foo  | new |", get_line(3))
	end)

	it("deletes a cell with its right pipe", function()
		set_buf(tbl, 3, 3)
		type_keys("dae")
		assert.same("| b\\|r |", get_line(3))
	end)

	it("handles a last cell without a trailing pipe", function()
		set_buf({ "| a | b |", "| - | - |", "| x | long" }, 3, 7)
		type_keys("cienew<Esc>")
		assert.same("| x | new", get_line(3))
		type_keys("dae")
		assert.same("| x |", get_line(3))
	end)

	it("types into a blank cell", function()
		set_buf(tbl, 4, 4)
		type_keys("cienew<Esc>")
		assert.same("| new   | y |", get_line(4))
		set_buf({ "| a | b |", "| - | - |", "| | y |" }, 3, 1)
		type_keys("cienew<Esc>")
		assert.same("|new| y |", get_line(3))
	end)

	it("replaces an existing visual selection, whatever its mode", function()
		set_buf(tbl, 3, 3)
		type_keys("Viecnew<Esc>")
		assert.same("| new  | b\\|r |", get_line(3))
	end)

	it("selects the table, around with the blank lines below", function()
		set_buf(tbl, 3, 3)
		type_keys("dir")
		assert.same({ "", "", "text" }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
		set_buf(tbl, 2, 3)
		type_keys("dar")
		assert.same({ "text" }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
	end)

	it("returns false outside a table, for a cell on the separator too", function()
		set_buf(tbl, 7, 0)
		assert.is_false(MT.select_textobject("cell", "i"))
		assert.is_false(MT.select_textobject("table", "i"))
		set_buf(tbl, 2, 3)
		assert.is_false(MT.select_textobject("cell", "i"))
		set_buf({ "```", "| a |", "| - |", "```" }, 2, 2)
		assert.is_false(MT.select_textobject("table", "i"))
		assert.same("n", vim.fn.mode())
	end)
end)

describe("mini_ai_spec", function()
	it("gives the cell under the cursor, empty for a blank one", function()
		set_buf(tbl, 3, 6) -- trailing padding
		local spec = MT.mini_ai_spec("cell")
		assert.same(
			{ from = { line = 3, col = 3 }, to = { line = 3, col = 5 }, vis_mode = "v" },
			spec("i", "e", { search_method = "cover_or_next" })
		)
		set_buf(tbl, 4, 1)
		assert.same({ from = { line = 4, col = 3 }, vis_mode = "v" }, spec("i", "e", {}))
	end)

	it("lists the other cells for next and last", function()
		set_buf(tbl, 3, 1)
		local regions = MT.mini_ai_spec("cell")("i", "e", { search_method = "next" })
		assert.same(5, #regions) -- header, b\|r and the last row
		assert.same({ line = 3, col = 10 }, regions[3].from)
	end)

	it("gives no regions outside a table", function()
		set_buf(tbl, 7, 0)
		assert.same({}, MT.mini_ai_spec("cell")("i", "e", {}))
		assert.same({}, MT.mini_ai_spec("table")("a", "r", {}))
	end)
end)
