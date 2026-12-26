-- Buffer-level specs for the org-table-style actions; expectations follow emacs -Q
-- org-table behaviour, with org's `|---+---|` hlines as markdown separators.
local MT = require("markdown-table")
local Config = require("markdown-table.config")

local function set_buf(lines, row, col)
	vim.bo.filetype = "markdown"
	vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
	vim.api.nvim_win_set_cursor(0, { row, col })
end
local function get_buf()
	return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end
local function cursor()
	return vim.api.nvim_win_get_cursor(0)
end

local tbl = { "| a | b |", "| --- | --- |", "| x | y |", "| z | w |" }

describe("align", function()
	before_each(function()
		Config.setup()
	end)

	it("keeps the cursor in its cell", function()
		set_buf({ "|a|bbbb|", "|-|", "|  long cell |x|" }, 3, 8) -- on "cell"'s c
		assert.is_true(MT.align())
		assert.same({ "| a         | bbbb |", "| --------- | ---- |", "| long cell | x    |" }, get_buf())
		assert.same({ 3, 7 }, cursor())
	end)

	it("escapes pipes in code spans, keeping the cursor on its char", function()
		set_buf({ "| a | b |", "|-|-|", "| `x|y|z` | q |" }, 3, 7) -- on z
		assert.is_true(MT.align())
		assert.same({ "| a         | b   |", "| --------- | --- |", "| `x\\|y\\|z` | q   |" }, get_buf())
		assert.same({ 3, 9 }, cursor())
	end)

	it("keeps GFM cells with a backtick each, rather than pairing them up", function()
		set_buf({ "| Tick | Note |", "| --- | --- |", "| ` | one ` here |" }, 1, 2)
		assert.is_true(MT.align())
		assert.same({ "| Tick | Note       |", "| ---- | ---------- |", "| `    | one ` here |" }, get_buf())
	end)

	it("returns false outside a table, or in a code block", function()
		set_buf({ "text" }, 1, 0)
		assert.is_false(MT.align())
		set_buf({ "```", "|a|b|", "```" }, 2, 1)
		assert.is_false(MT.align())
		assert.same({ "```", "|a|b|", "```" }, get_buf())
		set_buf({ "<!--", "|a|b|", "-->" }, 2, 1)
		assert.is_false(MT.align())
		assert.is_false(MT.in_table({ headerless = true }))
	end)

	it("leaves pipe lines with no separator row alone", function()
		set_buf({ "| not a table, just text" }, 1, 3)
		assert.is_false(MT.align())
		assert.is_false(MT.insert_row())
		assert.is_false(MT.in_table())
		assert.is_true(MT.in_table({ headerless = true }))
		assert.same({ "| not a table, just text" }, get_buf())
	end)

	it("doesn't write an already aligned table", function()
		set_buf({ "| a   |", "| --- |" }, 1, 2)
		vim.bo.modified = false
		assert.is_true(MT.align())
		assert.is_false(vim.bo.modified)
	end)
end)

describe("next_cell / prev_cell", function()
	before_each(function()
		Config.setup()
	end)

	it("moves to the next cell, then wraps to the next row", function()
		set_buf(tbl, 3, 2)
		assert.is_true(MT.next_cell())
		assert.same({ 3, 8 }, cursor())
		assert.is_true(MT.next_cell())
		assert.same({ 4, 2 }, cursor())
	end)

	it("appends a row past the last cell", function()
		set_buf(tbl, 4, 8)
		assert.is_true(MT.next_cell())
		assert.same({ "| a   | b   |", "| --- | --- |", "| x   | y   |", "| z   | w   |", "|     |     |" }, get_buf())
		assert.same({ 5, 2 }, cursor())
	end)

	it("turns a header row into a table", function()
		set_buf({ "| Col A | Col B " }, 1, 10)
		assert.is_true(MT.next_cell())
		assert.same({ "| Col A | Col B |", "| ----- | ----- |", "|       |       |" }, get_buf())
		assert.same({ 3, 2 }, cursor())
	end)

	it("turns any line starting with a pipe into a table", function()
		set_buf({ "  | just text" }, 1, 5)
		assert.is_true(MT.next_cell())
		assert.same({ "  | just text |", "  | --------- |", "  |           |" }, get_buf())
	end)

	it("completes a partial separator", function()
		set_buf({ "| a | b |", "|-" }, 2, 2)
		assert.is_true(MT.next_cell())
		assert.same({ "| a   | b   |", "| --- | --- |", "|     |     |" }, get_buf())
		assert.same({ 3, 2 }, cursor())
	end)

	it("goes back over the separator, and stops at the first cell", function()
		set_buf(tbl, 3, 2)
		assert.is_true(MT.prev_cell())
		assert.same({ 1, 8 }, cursor())
		set_buf(tbl, 1, 2)
		assert.is_false(MT.prev_cell())
	end)
end)

describe("next_row", function()
	before_each(function()
		Config.setup()
	end)

	it("moves to the same column in the next row", function()
		set_buf(tbl, 3, 6) -- on y
		assert.is_true(MT.next_row())
		assert.same({ 4, 8 }, cursor())
		assert.same(4, #get_buf())
	end)

	it("appends a row past the last one", function()
		set_buf(tbl, 4, 6)
		assert.is_true(MT.next_row())
		assert.same("|     |     |", get_buf()[5])
		assert.same({ 5, 8 }, cursor())
	end)

	it("adds a first body row from the header, as org does above an hline", function()
		set_buf(tbl, 1, 6)
		assert.is_true(MT.next_row())
		assert.same({ "| a   | b   |", "| --- | --- |", "|     |     |", "| x   | y   |" }, { unpack(get_buf(), 1, 4) })
		assert.same({ 3, 8 }, cursor())
	end)

	it("goes from the separator into the first body row", function()
		set_buf(tbl, 2, 8)
		assert.is_true(MT.next_row())
		assert.same(4, #get_buf())
		assert.same({ 3, 8 }, cursor())
	end)

	it("completes a header row into a table", function()
		set_buf({ "| Col A | Col B " }, 1, 10)
		assert.is_true(MT.next_row())
		assert.same({ "| Col A | Col B |", "| ----- | ----- |", "|       |       |" }, get_buf())
		assert.same({ 3, 10 }, cursor())
	end)

	it("returns false outside a table", function()
		set_buf({ "text" }, 1, 0)
		assert.is_false(MT.next_row())
	end)

	it("returns false past the last pipe or before the first on the last row, like org's RET", function()
		vim.wo.virtualedit = "onemore" -- lets the cursor sit at the end, like insert mode `A`
		set_buf(tbl, 4, #tbl[4])
		assert.is_false(MT.next_row())
		assert.is_false(MT.in_table({ next_row = true }))
		assert.is_true(MT.in_table())
		vim.wo.virtualedit = ""
		local trailing = { "| a | b |", "| - | - |", "| x | y |  " }
		set_buf(trailing, 3, 9)
		assert.is_false(MT.next_row())
		assert.same(trailing, get_buf())
		local indented = { "  | a | b |", "  | - | - |", "  | x | y |" }
		set_buf(indented, 3, 0)
		assert.is_false(MT.next_row())
		assert.same(indented, get_buf())
	end)

	it("returns false past the last pipe of any other row too", function()
		vim.wo.virtualedit = "onemore"
		for row = 1, 3 do
			set_buf(tbl, row, #tbl[row])
			assert.is_false(MT.next_row())
			assert.is_false(MT.in_table({ next_row = true }))
			assert.same(tbl, get_buf())
		end
		vim.wo.virtualedit = ""
	end)

	it("adds the first body row past the last pipe of a separator with none", function()
		vim.wo.virtualedit = "onemore"
		set_buf({ tbl[1], tbl[2] }, 2, #tbl[2])
		assert.is_true(MT.in_table({ next_row = true }))
		assert.is_true(MT.next_row())
		vim.wo.virtualedit = ""
		assert.same(3, #get_buf())
		assert.same(3, cursor()[1])
	end)

	it("acts in normal mode with the cursor on the leading pipe", function()
		set_buf(tbl, 4, 0)
		assert.is_true(MT.next_row())
		assert.same(5, #get_buf())
	end)

	it("completes a header with a trailing pipe, with the cursor past it", function()
		vim.wo.virtualedit = "onemore"
		local header = "| Col A | Col B |"
		set_buf({ header }, 1, #header)
		assert.is_true(MT.in_table({ headerless = true, next_row = true }))
		assert.is_true(MT.next_row())
		vim.wo.virtualedit = ""
		assert.same({ "| Col A | Col B |", "| ----- | ----- |", "|       |       |" }, get_buf())
		assert.same(3, cursor()[1])
	end)
end)

describe("insert_row", function()
	before_each(function()
		Config.setup()
	end)

	it("inserts after/before the cursor row", function()
		set_buf(tbl, 3, 8)
		assert.is_true(MT.insert_row())
		assert.same("|     |     |", get_buf()[4])
		assert.same({ 4, 2 }, cursor())
		set_buf(tbl, 3, 8)
		assert.is_true(MT.insert_row({ position = "before" }))
		assert.same("|     |     |", get_buf()[3])
		assert.same({ 3, 2 }, cursor())
	end)

	it("adds the first body row from the header", function()
		set_buf(tbl, 1, 2)
		MT.insert_row({ position = "before" })
		assert.same("|     |     |", get_buf()[3])
	end)

	it("stays in the cursor's cell with keep_cursor", function()
		set_buf(tbl, 3, 6) -- on y
		assert.is_true(MT.insert_row({ position = "before", keep_cursor = true }))
		assert.same({ "|     |     |", "| x   | y   |" }, { get_buf()[3], get_buf()[4] })
		assert.same({ 4, 8 }, cursor())
		assert.is_true(MT.insert_row({ keep_cursor = true }))
		assert.same({ "| x   | y   |", "|     |     |" }, { get_buf()[4], get_buf()[5] })
		assert.same({ 4, 8 }, cursor())
	end)
end)

describe("move_row", function()
	it("swaps body rows, the cursor following", function()
		Config.setup()
		set_buf(tbl, 4, 6) -- on w
		assert.is_true(MT.move_row("up"))
		assert.same({ "| z   | w   |", "| x   | y   |" }, { get_buf()[3], get_buf()[4] })
		assert.same({ 3, 8 }, cursor())
		assert.is_false(MT.move_row("up") and MT.move_row("up") and MT.move_row("up"))
	end)

	it("promotes a body row to the header by default", function()
		Config.setup()
		set_buf(tbl, 3, 2)
		assert.is_true(MT.move_row("up"))
		assert.same({ "| x   | y   |", "| --- | --- |", "| a   | b   |" }, { unpack(get_buf(), 1, 3) })
	end)

	it("keeps the header fixed when configured", function()
		Config.setup({ move_row = { header = "fixed" } })
		set_buf(tbl, 3, 2)
		assert.is_false(MT.move_row("up"))
		set_buf(tbl, 1, 2)
		assert.is_false(MT.move_row("down"))
	end)
end)

describe("move_column / move_cell / blank_cell", function()
	before_each(function()
		Config.setup()
	end)

	it("moves a column with its alignment marker", function()
		set_buf({ "| a | b |", "| :-- | --: |", "| x | y |" }, 3, 2)
		assert.is_true(MT.move_column("right"))
		assert.same({ "|   b | a   |", "| --: | :-- |", "|   y | x   |" }, get_buf())
		assert.same({ 3, 8 }, cursor())
		assert.is_false(MT.move_column("right"))
	end)

	it("moves a cell across the separator", function()
		set_buf(tbl, 3, 2)
		assert.is_true(MT.move_cell("up"))
		assert.same({ "| x   | b   |", "| --- | --- |", "| a   | y   |", "| z   | w   |" }, get_buf())
		assert.same({ 1, 2 }, cursor())
		assert.is_false(MT.move_cell("up"))
	end)

	it("carries a cell from its origin, swapping only the two ends", function()
		set_buf({
			"| h1 | h2 | h3 |",
			"| --- | --- | --- |",
			"| a | b | c |",
			"| d | e | f |",
		}, 3, 2)
		assert.same({ row = 2, col = 1, offset = 0 }, MT.cursor_cell())
		local carry = {}
		for _, dir in ipairs({ "right", "down", "right" }) do
			assert.is_true(MT.move_cell(dir, carry))
		end
		assert.same({
			"| h1  | h2  | h3  |",
			"| --- | --- | --- |",
			"| f   | b   | c   |",
			"| d   | e   | a   |",
		}, get_buf())
		-- walking back onto the origin restores the table
		for _, dir in ipairs({ "left", "left", "up" }) do
			assert.is_true(MT.move_cell(dir, carry))
		end
		assert.same("| a   | b   | c   |", get_buf()[3])
		assert.same("| d   | e   | f   |", get_buf()[4])
	end)

	it("restarts a carry when the cursor left the carried cell", function()
		set_buf({ "| a | b | c |", "| - | - | - |", "| d | e | f |" }, 1, 2)
		local carry = {}
		assert.is_true(MT.move_cell("right", carry)) -- a <-> b, cursor on a at (1,2)
		vim.api.nvim_win_set_cursor(0, { 3, 8 }) -- onto e, in the realigned table
		assert.is_true(MT.move_cell("right", carry)) -- plain e <-> f, a stays put
		assert.same({ "| b   | a   | c   |", "| --- | --- | --- |", "| d   | f   | e   |" }, get_buf())
		assert.same({ row = 2, col = 2, offset = 0 }, carry.origin)
	end)

	it("ignores a carry origin outside the table", function()
		set_buf({ "| a | b |", "| - | - |", "| d | e |" }, 3, 2)
		local carry = { origin = { row = 0, col = 1, offset = 0 }, at = { row = 2, col = 1, offset = 0 } }
		assert.is_true(MT.move_cell("right", carry))
		assert.same({ "| a   | b   |", "| --- | --- |", "| e   | d   |" }, get_buf())
	end)

	it("moves a cell sideways", function()
		set_buf(tbl, 3, 2)
		assert.is_true(MT.move_cell("right"))
		assert.same("| y   | x   |", get_buf()[3])
	end)

	it("blanks the cell under the cursor", function()
		set_buf(tbl, 3, 2)
		assert.is_true(MT.blank_cell())
		assert.same("|     | y   |", get_buf()[3])
	end)

	it("blanks every cell of a visual selection", function()
		set_buf(tbl, 3, 2)
		vim.cmd("normal! \22j6l") -- blockwise from x to w
		assert.is_true(MT.blank_cell())
		assert.same({ "|     |     |", "|     |     |" }, { get_buf()[3], get_buf()[4] })
	end)

	it("returns false on the separator, as does in_table({ cell = true })", function()
		set_buf(tbl, 2, 3)
		assert.is_false(MT.blank_cell({ insert = true }))
		assert.is_false(MT.in_table({ cell = true }))
		assert.is_true(MT.in_table())
		assert.same(tbl, get_buf())
		set_buf(tbl, 3, 2)
		assert.is_true(MT.in_table({ cell = true }))
		set_buf({ "text" }, 1, 0)
		assert.is_false(MT.in_table({ cell = true }))
	end)

	it("starts insert mode in the blanked cell with insert = true", function()
		vim.keymap.set("n", "<CR>", function()
			MT.blank_cell({ insert = true })
		end)
		set_buf(tbl, 3, 6)
		vim.api.nvim_feedkeys(vim.keycode("<CR>new<Esc>"), "mx", false)
		vim.keymap.del("n", "<CR>")
		assert.same("| x   | new    |", get_buf()[3])
	end)
end)

describe("sort", function()
	before_each(function()
		Config.setup()
	end)
	local nums = { "| n |", "| --- |", "| 10 |", "| 9 |", "| b |", "| A |" }

	it("returns false outside a table without prompting", function()
		set_buf({ "text" }, 1, 0)
		local getcharstr, prompted = vim.fn.getcharstr, false
		vim.fn.getcharstr = function()
			prompted = true
			return "a"
		end
		local res = MT.sort()
		vim.fn.getcharstr = getcharstr
		assert.is_false(res)
		assert.is_false(prompted)
	end)

	it("sorts numerically, non-numbers as 0, stably", function()
		set_buf(nums, 3, 2)
		assert.is_true(MT.sort({ method = "numeric" }))
		assert.same({ "| b   |", "| A   |", "| 9   |", "| 10  |" }, { unpack(get_buf(), 3) })
	end)

	it("sorts alphabetically, case-insensitive, and in reverse", function()
		set_buf(nums, 3, 2)
		MT.sort({ method = "alpha" })
		assert.same({ "| 10  |", "| 9   |", "| A   |", "| b   |" }, { unpack(get_buf(), 3) })
		MT.sort({ method = "alpha", reverse = true })
		assert.same({ "| b   |", "| A   |", "| 9   |", "| 10  |" }, { unpack(get_buf(), 3) })
	end)

	it("sorts by time, dates and durations", function()
		set_buf({ "| t |", "| - |", "| 2024-02-01 |", "| 2023-12-31 23:59 |", "| 2024-01-15 |" }, 3, 2)
		MT.sort({ method = "time" })
		assert.same(
			{ "| 2023-12-31 23:59 |", "| 2024-01-15       |", "| 2024-02-01       |" },
			{ unpack(get_buf(), 3) }
		)
		set_buf({ "| t |", "| - |", "| 10:00 |", "| 1:30:15 |", "| 2:00 |" }, 3, 2)
		MT.sort({ method = "time" })
		assert.same({ "| 1:30:15 |", "| 2:00    |", "| 10:00   |" }, { unpack(get_buf(), 3) })
	end)

	it("only sorts the selected rows", function()
		set_buf(nums, 4, 2)
		vim.cmd("normal! Vj")
		MT.sort({ method = "alpha" })
		assert.same({ "| 10  |", "| 9   |", "| b   |", "| A   |" }, { unpack(get_buf(), 3) })
	end)

	it("takes custom methods", function()
		Config.setup({ sort = { methods = { len = { key = "l", get = string.len } } } })
		set_buf({ "| s |", "| - |", "| ccc |", "| a |", "| bb |" }, 3, 2)
		MT.sort({ method = "len" })
		assert.same({ "| a   |", "| bb  |", "| ccc |" }, { unpack(get_buf(), 3) })
	end)
end)

describe("column paste/delete realign", function()
	it("realigns the whole table and moves into the new column", function()
		Config.setup()
		set_buf({ "| a | b |", "|:-|-|", "| x | y |" }, 3, 2)
		MT.paste_column()
		assert.same({ "| a   | Header | b   |", "| :-- | ------ | --- |", "| x   |        | y   |" }, get_buf())
		assert.same({ 3, 8 }, cursor())
	end)

	it("stays in the cursor's cell with keep_cursor", function()
		Config.setup()
		set_buf({ "| a | b |", "|:-|-|", "| x | y |" }, 3, 6) -- on y
		MT.paste_column({ paste_mode = "before", keep_cursor = true })
		assert.same("| x   |        | y   |", get_buf()[3])
		assert.same({ 3, 17 }, cursor())
		MT.paste_column({ keep_cursor = true })
		assert.same("| x   |        | y   |        |", get_buf()[3])
		assert.same({ 3, 17 }, cursor())
	end)

	it("keeps the cursor's cell when left of the leading pipe", function()
		Config.setup()
		set_buf({ "  | a | b |", "  |:-|-|", "  | x | y |" }, 3, 0)
		MT.paste_column({ paste_mode = "before", keep_cursor = true })
		local line = get_buf()[3]
		assert.same("x", line:sub(cursor()[2] + 1, cursor()[2] + 1))
	end)

	it("keeps the cursor's cell with keep_cursor and on_edit = false", function()
		Config.setup({ align = { on_edit = false } })
		set_buf({ "| a | b |", "|:-|-|", "| x | y |" }, 3, 6) -- on y
		MT.paste_column({ paste_mode = "before", keep_cursor = true })
		local line = get_buf()[3]
		assert.same("y", line:sub(cursor()[2] + 1, cursor()[2] + 1))
	end)

	it("pastes after on a table ending in a blank row", function()
		Config.setup()
		-- the grammar ends this pipe_table at the separator, the body goes into an ERROR node
		set_buf({ "| a   | b   |", "| --- | --- |", "| 1   | 2   |", "|     |     |" }, 3, 8)
		MT.paste_column()
		assert.same("| 1   | 2   |        |", get_buf()[3])
	end)

	it("realigns after a delete, as one undo step", function()
		Config.setup()
		set_buf({ "| aaaa | b |", "| --- | --- |", "| x | y |" }, 3, 2)
		local before = get_buf()
		vim.o.undolevels = vim.o.undolevels -- undo break, as a keypress would make
		MT.delete_column()
		assert.same({ "| b   |", "| --- |", "| y   |" }, get_buf())
		vim.cmd("undo")
		assert.same(before, get_buf())
	end)

	it("leaves the rest of the table alone with on_edit = false", function()
		Config.setup({ align = { on_edit = false } })
		set_buf({ "| aaaa | b |", "| --- | --- |", "| x | y |" }, 3, 2)
		MT.delete_column()
		assert.same({ "| b |", "| --- |", "| y |" }, get_buf())
	end)

	it("keeps a pasted column's alignment with on_edit = false", function()
		Config.setup({ align = { on_edit = false } })
		vim.fn.setreg("z", { " n ", " --: ", " 1 " }, "V")
		set_buf({ "| a | b |", "| --- | --- |", "| x | y |" }, 3, 2)
		MT.paste_column({ from_reg = "z" })
		assert.same({ "| a |   n | b |", "| --- | --: | --- |", "| x |   1 | y |" }, get_buf())
	end)
end)

describe("auto align on InsertLeave", function()
	after_each(function()
		vim.g.markdown_table_auto_align = nil
		vim.b.markdown_table_auto_align = nil
		Config.setup()
	end)

	it("follows the option, then vim.g, then vim.b", function()
		MT.setup({ align = { on_insert_leave = true } })
		assert.is_true(MT.auto_align_enabled())
		vim.g.markdown_table_auto_align = false
		assert.is_false(MT.auto_align_enabled())
		vim.b.markdown_table_auto_align = true
		assert.is_true(MT.auto_align_enabled())
	end)

	it("aligns on InsertLeave only when enabled", function()
		MT.setup()
		set_buf({ "|a|b|", "|-|-|" }, 1, 1)
		vim.api.nvim_exec_autocmds("InsertLeave", { buffer = 0 })
		assert.same({ "|a|b|", "|-|-|" }, get_buf())
		vim.b.markdown_table_auto_align = true
		vim.api.nvim_exec_autocmds("InsertLeave", { buffer = 0 })
		assert.same({ "| a   | b   |", "| --- | --- |" }, get_buf())
	end)
end)

describe("navigation with align = false", function()
	local ragged = { "| a | bb |", "|-|-|", "| x |   |", "| long cell | y |" }
	local no_align = { align = false }

	it("next_cell moves without touching the text", function()
		set_buf(ragged, 3, 2)
		assert.is_true(MT.next_cell(no_align))
		assert.same(ragged, get_buf())
		assert.same({ 3, 6 }, cursor()) -- one space into the blank cell
		assert.is_true(MT.next_cell(no_align))
		assert.same({ 4, 2 }, cursor())
	end)

	it("next_cell returns false past the last cell instead of adding a row", function()
		set_buf(ragged, 4, 14)
		assert.is_false(MT.next_cell(no_align))
		assert.same(ragged, get_buf())
	end)

	it("next_row moves down mid-row, returns false on the last row", function()
		set_buf(ragged, 1, 6) -- header, in bb
		assert.is_true(MT.next_row(no_align))
		assert.same({ 3, 6 }, cursor()) -- first body row, no row inserted
		assert.is_true(MT.next_row(no_align))
		assert.same({ 4, 14 }, cursor())
		assert.is_false(MT.next_row(no_align))
		assert.same(ragged, get_buf())
	end)

	it("prev_cell moves without touching the text", function()
		set_buf(ragged, 4, 14)
		assert.is_true(MT.prev_cell(no_align))
		assert.same({ 4, 2 }, cursor())
		assert.same(ragged, get_buf())
	end)

	it("doesn't complete a headerless table", function()
		set_buf({ "| a | b" }, 1, 2)
		assert.is_false(MT.next_cell(no_align))
		assert.same({ "| a | b" }, get_buf())
	end)
end)
