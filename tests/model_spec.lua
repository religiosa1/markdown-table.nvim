local Model = require("markdown-table.model")

local function align(lines)
	return (Model.render(assert(Model.parse(lines))))
end

describe("model.render", function()
	it("aligns like prettier, keeping alignment markers", function()
		assert.same({
			"| a         | bbbbbb |   c | d    |",
			"| :-------- | :----: | --: | ---- |",
			"| long left |   x    |   1 | 日本 |",
			"| q         |        |     |      |",
		}, align({
			"| a | bbbbbb | c | d |",
			"|:-|:-:|-:|-|",
			"| long left | x | 1 | 日本 |",
			"| q |",
		}))
	end)

	it("keeps indentation and escaped pipes", function()
		assert.same({
			"  | a    | b   |",
			"  | ---- | --- |",
			"  | x\\|y | z   |",
		}, align({ "  |a|b|", "  |-|-|", "  |x\\|y|z|" }))
	end)

	it("treats text past a missing trailing pipe as a cell", function()
		assert.same({ "| a   | b   |", "| --- | --- |", "| x   | y   |" }, align({ "| a | b", "|-", "| x | y" }))
	end)

	it("adds a separator to a header-only table", function()
		assert.same({ "| Col A | Col B |", "| ----- | ----- |" }, align({ "| Col A | Col B " }))
	end)

	it("is idempotent", function()
		local once = align({ "|a|bb|", "|:-:|--:|", "|ccc|d|" })
		assert.same(once, align(once))
	end)

	it("returns content starts per line and column", function()
		local _, starts = Model.render(assert(Model.parse({ "| a | b |", "|---|--:|", "| x | y |" })))
		assert.same({ 2, 8 }, starts[2])
		assert.same({ 2, 10 }, starts[3]) -- right-aligned 1-char cell in a 3-wide column
	end)
end)

describe("model.locate", function()
	local lines = { "| ab | cd |", "| -- | -- |", "| x  | y  |" }
	local model = assert(Model.parse(lines))

	it("finds the cell and offset into its trimmed content", function()
		assert.same({ row = 1, col = 1, offset = 1 }, Model.locate(model, lines, 1, 3))
		assert.same({ row = 1, col = 2, offset = 0 }, Model.locate(model, lines, 1, 7))
	end)

	it("gives a pipe to the cell on its right, the trailing one to the last cell", function()
		assert.same({ row = 1, col = 2, offset = 0 }, Model.locate(model, lines, 1, 5))
		assert.same({ row = 1, col = 2, offset = 2 }, Model.locate(model, lines, 1, 10))
		assert.same({ row = 1, col = 1, offset = 0 }, Model.locate(model, lines, 1, 0))
	end)

	it("maps the separator to row 0 and body lines past it", function()
		assert.equals(0, Model.locate(model, lines, 2, 3).row)
		assert.equals(2, Model.locate(model, lines, 3, 3).row)
	end)

	it("counts rows without a separator line", function()
		local header_only = { "| a | b" }
		local m = assert(Model.parse(header_only))
		assert.same({ row = 1, col = 2, offset = 1 }, Model.locate(m, header_only, 1, 7))
	end)
end)

-- set PRETTIER to a binary path when it's not on PATH
local prettier = vim.env.PRETTIER or vim.fn.exepath("prettier")
if vim.fn.executable(prettier) == 1 then
	describe("model.render vs prettier", function()
		it("is left unchanged by prettier", function()
			local rendered = align({
				"|a|bbbbbb|c|d|",
				"|:-|:-:|-:|-|",
				"| long left | x | 1 | 日本 |",
				"| x\\|y | | ü |",
				"| q |",
			})
			local out = vim.system({ prettier, "--parser", "markdown" }, { stdin = table.concat(rendered, "\n") .. "\n" })
				:wait()
			assert.equals(0, out.code)
			assert.same(rendered, vim.split(vim.trim(out.stdout), "\n"))
		end)
	end)
end
