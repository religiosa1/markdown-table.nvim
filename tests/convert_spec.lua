local Convert = require("markdown-table.convert")
local MdTable = require("markdown-table")

local markdown = {
	"| Name  | Pipe     |",
	"| :---- | -------: |",
	"| Foo   | a \\| b   |",
	"| Bar   |          |",
}
local tsv = {
	"Name\tPipe",
	"Foo\ta | b",
	"Bar\t",
}

describe("convert", function()
	it("markdown -> tsv: drops separator, trims, unescapes pipes", function()
		assert.same(tsv, Convert.convert(markdown))
	end)

	it("tsv -> markdown: aligns, escapes pipes, pads short rows", function()
		assert.same({
			"| Name | Pipe   | Extra |",
			"| ---- | ------ | ----- |",
			"| Foo  | a \\| b |       |",
			"| Bar  |        |       |",
		}, Convert.convert({ "Name\tPipe\tExtra", "Foo\ta | b", "", "Bar" }))
	end)

	it("markdown -> tsv: keeps body rows that look like a separator", function()
		assert.same({ "a\tb", "-\t", "1\t2" }, Convert.convert({ "| a | b |", "| - | - |", "| - |   |", "| 1 | 2 |" }))
	end)

	it("markdown -> tsv: optionally skips the header", function()
		assert.same({ tsv[2], tsv[3] }, Convert.convert(markdown, { skip_header = true }))
	end)

	it("tsv -> markdown: optionally emits body rows only", function()
		assert.same({ "| a   | bb  |", "| 1   |     |" }, Convert.convert({ "a\tbb", "1" }, { skip_header = true }))
		assert.same({}, Convert.convert({ "" }, { direction = "to_markdown", skip_header = true }))
	end)

	it("round-trips tsv", function()
		assert.same(tsv, Convert.convert(Convert.convert(tsv)))
	end)

	it("honors a forced direction", function()
		-- looks like markdown, but forced to be read as TSV
		assert.same({ "| \\| x \\| |", "| ------- |" }, Convert.convert({ "| x |" }, { direction = "to_markdown" }))
	end)
end)

describe("convert box tables", function()
	local box = {
		"┌──────┬──────────┐",
		"│ Char │   Keys   │",
		"├──────┼──────────┤",
		"│ → ←  │ - >  < - │",
		"├──────┼──────────┤",
		"│ ↑ ↓  │ | ^  | v │",
		"├──────┼──────────┤",
		"│ ⇒    │ = >      │",
		"└──────┴──────────┘",
	}
	local markdown = {
		"| Char | Keys       |",
		"| ---- | ---------- |",
		"| → ←  | - >  < -   |",
		"| ↑ ↓  | \\| ^  \\| v |",
		"| ⇒    | = >        |",
	}

	it("box -> markdown: escapes pipes", function()
		assert.same(markdown, Convert.convert(box))
	end)

	it("markdown -> box: unescapes pipes, keeps alignment", function()
		assert.same({
			"  ┌───┬─────┐",
			"  │ a │   b │",
			"  ├───┼─────┤",
			"  │ x │ y|z │",
			"  └───┴─────┘",
		}, Convert.convert({ "  | a | b |", "  | - | --: |", "  | x | y\\|z |" }, { direction = "to_box" }))
	end)

	it("box -> tsv", function()
		assert.same({ "Char\tKeys", "→ ←\t- >  < -", "↑ ↓\t| ^  | v", "⇒\t= >" }, Convert.convert(box, { direction = "to_tsv" }))
	end)

	it("joins a row wrapped over several lines, when rules separate the body rows", function()
		assert.same({ "a\tb", "one two\tx", "three\ty" }, Convert.convert({
			"┌─────┬───┐",
			"│ a   │ b │",
			"├─────┼───┤",
			"│ one │ x │",
			"│ two │   │",
			"├─────┼───┤",
			"│ three │ y │",
			"└─────┴───┘",
		}, { direction = "to_tsv" }))
	end)

	it("drops a footer, keeps a row of blank cells", function()
		assert.same({ "a\tb", "int32\tint32", "1\t2", "\t", "3\t4" }, Convert.convert({
			"┌───────┬───────┐",
			"│   a   │   b   │",
			"│ int32 │ int32 │",
			"├───────┼───────┤",
			"│     1 │     2 │",
			"│       │       │",
			"│     3 │     4 │",
			"├───────┴───────┤",
			"│ 3 rows        │",
			"└───────────────┘",
		}, { direction = "to_tsv" }))
	end)

	it("takes every line as a row when only the header is ruled off", function()
		assert.same({ "a\tb", "1\t2", "3\t4" }, Convert.convert({
			"┌───┬───┐",
			"│ a │ b │",
			"├───┼───┤",
			"│ 1 │ 2 │",
			"│ 3 │ 4 │",
			"└───┴───┘",
			"2 rows",
		}, { direction = "to_tsv" }))
	end)
end)

describe("convert_table / yank_converted", function()
	before_each(function()
		vim.api.nvim_buf_set_lines(0, 0, -1, false, { "intro", "a\tb", "1\t2", "", "outro" })
		vim.fn.cursor(3, 1)
	end)

	it("converts the TSV block under the cursor in place", function()
		MdTable.convert_table()
		assert.same({
			"intro",
			"| a   | b   |",
			"| --- | --- |",
			"| 1   | 2   |",
			"",
			"outro",
		}, vim.api.nvim_buf_get_lines(0, 0, -1, false))
	end)

	it("converts TSV inside or right below a table to body rows", function()
		vim.api.nvim_buf_set_lines(0, 0, -1, false, { "| h   |", "| --- |", "a\tb", "| x   |", "c\td" })
		vim.fn.cursor(3, 1)
		MdTable.convert_table()
		vim.fn.cursor(5, 1)
		MdTable.convert_table()
		assert.same({ "| h   |", "| --- |", "| a   | b   |", "| x   |", "| c   | d   |" }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
	end)

	it("yanks the conversion without touching the buffer", function()
		MdTable.yank_converted({ to_reg = "z", no_notify = true })
		assert.same({ "| a   | b   |", "| --- | --- |", "| 1   | 2   |" }, vim.fn.getreg("z", 1, true))
		assert.same("a\tb", vim.api.nvim_buf_get_lines(0, 1, 2, false)[1])
	end)

	it("converts the box table under the cursor", function()
		vim.api.nvim_buf_set_lines(0, 0, -1, false, { "intro", "┌───┐", "│ a │", "└───┘", "outro" })
		vim.fn.cursor(3, 1)
		MdTable.convert_table()
		assert.same({ "intro", "| a   |", "| --- |", "outro" }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
	end)

	it("notifies with the configured message", function()
		local notify, messages = vim.notify, {}
		vim.notify = function(msg, _)
			table.insert(messages, msg)
		end
		MdTable.yank_converted({ to_reg = "z" })
		require("markdown-table").setup({
			yank = {
				message = function(info)
					return info.direction .. " " .. info.count
				end,
			},
		})
		MdTable.yank_converted({ to_reg = "z" })
		require("markdown-table").setup()
		vim.notify = notify
		assert.same({ "Yanked 3 markdown table lines", "to_markdown 3" }, messages)
	end)
end)
