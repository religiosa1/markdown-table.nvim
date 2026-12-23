local Convert = require("markdown-table.convert")
local MdTable = require("markdown-table")

local function set_lines(lines, lnum)
	vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
	vim.fn.cursor(lnum or 1, 1)
end

local function get_lines()
	return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

local AB12 = { "| a   | b   |", "| --- | --- |", "| 1   | 2   |" }
local BOX = {
	"┌───┬───┐",
	"│ a │ b │",
	"├───┼───┤",
	"│ 1 │ 2 │",
	"└───┴───┘",
}

describe("import", function()
	it("detects the separator", function()
		assert.same(AB12, Convert.import({ "a\tb", "", "1\t2" }, {}))
		assert.same(AB12, Convert.import({ "a,b", "", "1 , 2" }, {}))
		assert.same(AB12, Convert.import({ "  a   b", "1 2  " }, {}))
	end)

	it("takes text with any tab as TSV, short rows included", function()
		assert.same({ "| a b | c   |", "| --- | --- |", "| x y |     |" }, Convert.import({ "a b\tc", "x y" }, {}))
	end)

	it("reads quoted CSV fields, an unclosed quote as text", function()
		assert.same({
			"| a    | b        | c   |",
			"| ---- | -------- | --- |",
			'| x, y | say "hi" |     |',
			'| 5"   | "z       | w   |',
		}, Convert.import({ "a,b,c", '"x, y", "say ""hi""",', '5","z,w' }, {}))
	end)

	it("splits on N or more spaces", function()
		assert.same(
			{ "| LAST SEEN | TYPE   |", "| --------- | ------ |", "| 5m ago    | Normal |" },
			Convert.import({ "LAST SEEN   TYPE", "5m ago      Normal" }, { separator = 2 })
		)
	end)

	it("keeps a blank first cell when splitting on 2 or more spaces", function()
		local expected = { "| A   | B   |", "| --- | --- |", "|     | x   |" }
		assert.same(expected, Convert.import({ "A  B", "   x" }, { separator = 2 }))
		assert.same(expected, Convert.import({ "    A  B", "", "       x" }, { separator = 2 }))
		assert.same(expected, Convert.import({ "\tA\tB", "\t\tx" }, { separator = 2 }))
		assert.same({ "| A   | B   |", "| --- | --- |", "| x   |     |" }, Convert.import({ "A B", "  x" }, {}))
	end)

	it("puts every row under a blank header", function()
		local expected = { "|     |     |", "| --- | --- |", "| a   | b   |", "| 1   | 2   |" }
		assert.same(expected, Convert.import({ "a,b", "1,2" }, { blank_header = true }))
		assert.same(expected, Convert.import(BOX, { box = true, blank_header = true }))
		assert.same({}, Convert.import({ "" }, { blank_header = true }))
	end)

	it("reads box tables only when enabled", function()
		assert.same(AB12, Convert.import(BOX, { box = true }))
		assert.is_true(Convert.import(BOX, { box = false })[1]:find("┌───┬───┐", 1, true) ~= nil)
	end)
end)

describe("create_or_convert / convert_under_cursor", function()
	local actions = { "create_or_convert", "convert_under_cursor" }

	before_each(function()
		for _, action in ipairs(actions) do
			vim.keymap.set({ "n", "x" }, "<Plug>(" .. action .. ")", MdTable[action])
		end
	end)

	local function press(keys)
		vim.api.nvim_feedkeys(vim.keycode(keys), "xt", false)
	end

	it("converts the selected lines and leaves visual mode", function()
		for _, action in ipairs(actions) do
			set_lines({ "intro", "a,b", "1,2", "outro" }, 2)
			press("vj<Plug>(" .. action .. ")")
			assert.same({ "intro", AB12[1], AB12[2], AB12[3], "outro" }, get_lines())
			assert.same("n", vim.fn.mode())
		end
	end)

	it("takes a count as the number of spaces", function()
		set_lines({ "a b  c", "1    2" })
		press("Vj2<Plug>(create_or_convert)")
		assert.same({ "| a b | c   |", "| --- | --- |", "| 1   | 2   |" }, get_lines())
	end)

	it("creates a table without a selection, even on a box table", function()
		local input = vim.fn.input
		vim.fn.input = function()
			return "1x1"
		end
		set_lines({ BOX[1] })
		MdTable.create_or_convert()
		vim.fn.input = input
		assert.same(BOX[1], get_lines()[1])
		assert.same(4, #get_lines())
	end)

	it("converts the block around the cursor, from any of its lines", function()
		local blocks = { BOX, { "a\tb", "1\t2" }, { "a,b", "1,2" }, { "a b", "1 2" } }
		for _, block in ipairs(blocks) do
			for lnum = 1, #block do
				local lines = { "intro", "" }
				vim.list_extend(lines, block)
				vim.list_extend(lines, { "", "outro" })
				set_lines(lines, lnum + 2)
				assert.is_true(MdTable.convert_under_cursor())
				assert.same({ "intro", "", AB12[1], AB12[2], AB12[3], "", "outro" }, get_lines())
			end
		end
	end)

	it("takes TSV rows without a tab into the block, from any of its lines", function()
		for lnum = 1, 3 do
			set_lines({ "a\tb", "x", "1\t2" }, lnum)
			MdTable.convert_under_cursor()
			assert.same({ AB12[1], AB12[2], "| x   |     |", AB12[3] }, get_lines())
		end
	end)

	it("makes a new table when the selection starts on the blank line below one", function()
		set_lines({ "| h   |", "| --- |", "", "a,b", "1,2" }, 3)
		press("VG<Plug>(create_or_convert)")
		assert.same({ "| h   |", "| --- |", "", AB12[1], AB12[2], AB12[3] }, get_lines())
	end)

	it("adds rows below a table to it", function()
		set_lines({ "| h   | i   |", "| --- | --- |", "a,b", "1,2" }, 4)
		MdTable.convert_under_cursor({ blank_header = true })
		assert.same({ "| h   | i   |", "| --- | --- |", "| a   | b   |", "| 1   | 2   |" }, get_lines())
	end)

	it("changes nothing on a markdown table, a blank line or a lone border", function()
		local notify = vim.notify
		vim.notify = function() end
		for _, lines in ipairs({ AB12, { "" }, { BOX[1] } }) do
			set_lines(lines)
			assert.is_true(MdTable.convert_under_cursor() == false)
			assert.same(lines, get_lines())
		end
		vim.notify = notify
	end)

	it("follows the convert.box option", function()
		MdTable.setup({ convert = { box = false } })
		set_lines(BOX, 2)
		MdTable.convert_under_cursor()
		MdTable.setup()
		assert.is_true(get_lines()[1]:find("┌───┬───┐", 1, true) ~= nil)
	end)
end)
