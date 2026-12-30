# Markdown Table

> [!IMPORTANT]
> This plugin is now a part of [mdorg.nvim](https://github.com/religiosa1/mdorg.nvim),
> which provides an org-mode like editing experience for markdown: tables, headings,
> lists and links. This repository is archived, all further development happens there.
>
> You can still use only this part of it: install `religiosa1/mdorg.nvim` and replace
> `require("markdown-table")` with `require("mdorg.table")`, see
> [its docs](https://github.com/religiosa1/mdorg.nvim/blob/master/docs/table.md).
> It requires Neovim 0.13+.

Neovim plugin for some actions for editing markdown tables.

It provides actions to:

- Align and normalize a table, keeping `:---:` alignment markers (output loosely
  matches prettier's)
- Org-table style editing, modelled on Emacs' org-mode: next/previous cell with
  `<Tab>`/`<S-Tab>` and next row with `<CR>` (adding rows, completing a header into
  a table), insert rows,
  move rows, columns and cells around, blank cells, sort by a column
- Select a cell or the whole table as a textobject, natively or through mini.ai
- Delete columns, optionally cutting them into a register
- Paste columns from a register (auto-expanded to the target table's size)
- Add blank columns
- Generate a table stub of provided width/height
- Convert a table to TSV and back, in place or into a register, for ease of
  pasting tables from a webpage or a DB export, or pasting them into a spreadsheet
- Create a table or convert the selected text (TSV, CSV, whitespace-separated or a
  box table) with one key, like Emacs' `org-table-create-or-convert-from-region`
- Convert a box-drawing table (`┌─┬─┐`, as drawn by LLM chats or duckdb) to
  markdown and back

It only provides actions for the tables editing and TSV/box import/export, nothing
else. All actions can be undone.

For the full smorgasbord of various markdown editing actions (including table
edits) look at [markdown-plus](https://github.com/YousefHadder/markdown-plus.nvim).

I prefer my plugins to be smaller in scope, and I don't need most of the
features of that plugin, and want to avoid potential interactions with other
rendering and editing plugins, hence this.

#### Why no delete row?

Because it's just `dd`. Inserting a row has `insert_row`, as it also aligns the
table and puts the cursor into the new row's first cell.

## How it works?

This plugin uses treesitter to get the position of a nearest table in a
markdown document. The rest of logic is basically splitting/joining by the `|`
character.

### Pipes in cells

A `|` in a cell is written as `\|`, inside code spans too: that's how GFM keeps it
in the cell (and renders it as a plain `|`), and what prettier and treesitter
expect. Conversions into markdown escape every `|` in a cell, conversions out of
it unescape them.

One leniency: a bare `|` inside a code span (`` `a|b` ``) doesn't split the cell,
although GFM would split it there, when splitting would give the row more cells than
the header has. Any realign escapes it into `` `a\|b` ``, so the table stays the
same for prettier and renderers. Within the header's cell count it splits as GFM
does: backticks in two cells (`` | ` | one ` here | ``) would pair up into a span
too, and merge valid cells. A few renderers (markdown-it,
older Obsidian) show that backslash inside code.

### Registers

Cut columns are stored in a register as a borderless sub-table, one row per line.

This allows you to move the columns around, e.g. if you want to swap to columns
around, you can do "delete" and "paste after", mirroring `x` and `p` for
characters in vim itself.

Cutting the middle column of

```
| Header 1 | Header 2 | Header 3 |
| -------- | -------- | -------- |
| Foo      | Bar      | Biz      |
```

puts this into the register:

```
 Header 2
 --------
 Bar
```

Cutting last two columns puts this:

```
 Header 2 | Header 3
 -------- | --------
 Bar      | Biz
```

Pasting splits it back on `|` and inserts it as column(s), expanding cells to the
target table's height and width. So you can cut a column from one table and paste
it into another of a different size.

Both `delete_column`'s `to_reg` and `paste_column`'s `from_reg` accept:

- a register name (`"+"`, `'"'`, `"z"`, ...)
- a list of register names (`{ '"', "+" }`) — `delete_column` writes to all of them
- `true` — route by `'clipboard'`: `+` when `unnamedplus` is set, `*` when
  `unnamed` is set, and always the unnamed `"`. Pasting reads the first non-empty
  one in that order. This is the recommended value: a cut then reads back from
  wherever your `p` pastes from, so it works whether or not you have
  `clipboard=unnamedplus`.

Omitting `to_reg` deletes without cutting; omitting `from_reg` adds a blank column.

Pasted content without a header separator on its second line (e.g. a column copied
from a doc or a spreadsheet) gets one added, so no cell is lost under the table's
separator row. `paste.missing_separator` picks what the first line is: `"header"`
(default) makes it the column's header, `"body"` adds a blank header and pastes
every line into the body.

### TSV and box tables

Copying a table from a webpage, a spreadsheet or a DB client usually gives you
tab-separated values. `convert_table` turns them into a markdown table in place
(and a markdown table back into TSV); `yank_converted` puts the conversion into a
register without touching the buffer.

They take box-drawing tables too, as LLM chats and duckdb draw them:

```
┌──────┬──────────┐
│ Char │   Keys   │
├──────┼──────────┤
│ ↑ ↓  │ | ^  | v │
└──────┴──────────┘
```

becomes

```
| Char | Keys       |
| ---- | ---------- |
| ↑ ↓  | \| ^  \| v |
```

The first row is the header; borders, rules and lines outside the box (like
duckdb's row count) are dropped. When rules separate the body rows too, the lines
between two rules are one row wrapped over several lines, and get joined.
`direction = "to_box"` draws a markdown table (or TSV) as a box table, keeping the
column alignment.

The first TSV row becomes the table header, unless the TSV sits inside a table's
body or right below it: then `convert_table` (with auto direction) turns it into
body rows only, as rows pasted into that table. Markdown to TSV keeps the header and
drops the separator row (and its alignment). `|` in cells is escaped/unescaped.
No TSV quoting is supported: cells are split on tabs as is.

Both act on the visual selection, or, without one, on the box table or the block
of lines containing tabs around the cursor, or the markdown table under it.

`yank_converted` reports how many lines it yanked; `no_notify = true` silences
it. The message is configurable with `yank.message` (see Configuration).

`skip_header = true` drops the header row when converting to TSV or a box table,
e.g. to append rows to an existing spreadsheet.

Direction is detected from the content (a markdown table into TSV if the first
line starts with `|`, a box table or TSV into markdown otherwise), or forced with
`direction = "to_tsv"` / `"to_markdown"` / `"to_box"`. `yank_converted`'s `to_reg` takes a register name, a list of
names, or `true` (the default, routed by `'clipboard'`) like `delete_column`'s.

For scripting, `convert_lines(lines, { direction = ..., skip_header = ... })`
returns the converted lines.

### Create or convert

`create_or_convert()` follows org's `C-c |` (`\bc` in Doom Emacs): with a visual
selection it converts the selected lines to a markdown table, without one it prompts
for a size and creates a table. `convert_under_cursor()` converts the block around the
cursor, so you can paste something and convert it without selecting; with a selection
it's the same as `create_or_convert()`.

```lua
local mt = require("markdown-table")
vim.keymap.set({ "n", "x" }, "<localleader>bc", mt.create_or_convert, { desc = "Create or convert table" })
vim.keymap.set({ "n", "x" }, "<localleader>bj", mt.convert_under_cursor, { desc = "Convert table under cursor" })
```

The format is detected in this order:

1. a markdown table: left as it is, with a warning
2. a box table, unless `convert.box = false`
3. TSV, if any line has a tab
4. CSV, if every line has a comma. Quoted fields (`"x, y"`, `"say ""hi"""`) are
   supported, line breaks inside them aren't
5. otherwise, columns separated by whitespace. That includes prose, which becomes a
   column per word

`separator = "tsv"`, `"csv"`, `"whitespace"` or a number forces one. A number N splits
on N or more spaces, and so does a count: `2\bc` on a selection suits `kubectl` or
`docker` output, with single spaces inside its cells.

The block around the cursor is the neighbouring box lines, else everything up to a
blank line or a markdown table. Rows right below a markdown table
become its body rows.

The first line becomes the header. For text without one, `blank_header = true` puts
every line into the body, under a blank header.

### Org-table style editing

These actions follow Emacs' org-table, with org's hlines being markdown's header
separator. Each one returns `true` if it acted, and `false` when it didn't (cursor
not in a table, or nothing to do, like moving the last column right), so a key
can fall back to its usual action. None of them touch registers. Every edit is a
single undo step and realigns the table, keeping the cursor in its cell.

| Function                           | Org equivalent          | Does                                                             |
| ---------------------------------- | ----------------------- | ---------------------------------------------------------------- |
| `align()`                          | `org-table-align`       | Normalize (pad short rows, fix missing pipes) and align          |
| `next_cell()`                      | `<Tab>`                 | Next cell; past the last one appends a row                       |
| `prev_cell()`                      | `<S-Tab>`               | Previous cell, skipping the separator                            |
| `next_row()`                       | `<CR>`                  | Same column, next row; adds a row past the end or below header   |
| `insert_row({ position, insert })` | `org-table-insert-row`  | Blank row `"before"`/`"after"` (default); `insert` enters insert |
| `move_row("up" \| "down")`         | `M-up` / `M-down`       | Swap the row with its neighbour                                  |
| `move_column("left" \| "right")`   | `M-left` / `M-right`    | Swap the column with its neighbour, alignment marker included    |
| `move_cell("up" \| "down" \| ...)` | `S-arrows`              | Swap the cell with its neighbour, across the separator too       |
| `blank_cell({ insert })`           | `org-table-blank-field` | Empty the cell or the selected cells; `insert` enters insert     |
| `sort({ method, reverse })`        | `org-table-sort-lines`  | Sort body rows by the cursor column; the selected rows in visual |
| `in_table({ headerless })`         |                         | Whether the cursor is in a table; changes nothing                |

`insert_row` and `paste_column` take `keep_cursor = true` to leave the cursor in
its cell instead of moving it into the new row or column, e.g. for a mode that
keeps inserting around the same cell.

`next_cell`, `prev_cell` and `next_row` take `align = false` to only move the
cursor, leaving the text as it is: no realign, no added rows, no header
completion. Where moving would need one of those (past the last cell or row) they
return false, so the key falls back to its usual action. Pass the auto-align
toggle to keep a table untouched while it's off:

```lua
mt.next_cell { align = mt.auto_align_enabled() }
```

`move_cell` can take a carry table to move one cell instead: pass the same
(initially empty) table to every move, e.g. `local carry = {}` then
`mt.move_cell("right", carry)`. Each move swaps only the carried cell and the
target and puts the previous swap back, so `right, down, right` swaps two cells
diagonally apart rather than shifting every cell on the path. If the cursor has
left the carried cell in between, the carry restarts from the cursor's cell.
`cursor_cell()` returns the cell under the cursor in table coordinates, which
stay valid across realignment.

With the cursor before a row's first pipe or past its last one, `next_row`
returns false, so `<CR>` there falls back to a plain newline, like org's RET: it
leaves the table on the last row and splits it on any other. `next_cell` and
`insert_row` still act there. `in_table({ next_row = true })` returns false there
too, for mappings that check it first. Past a separator with no rows below it,
`next_row` still adds the first one.

`blank_cell` returns false on the separator row, and so does
`in_table({ cell = true })`, for checking before it.

`next_cell` and `next_row` also complete a table: on a header with no separator yet
(`| Col A | Col B`) or on a partial separator (`|-`) it adds the separator and a
blank row, and moves into it.

Every other action ignores `|` lines with no separator row, and `in_table()`
returns false on them. `in_table({ headerless = true })` returns true there too,
for checking before `next_cell` and `next_row`.

`move_row` lets the header and the first body row trade places, promoting a row
to the header. Set `move_row.header = "fixed"` to keep the header where it is.

Without a `method`, `sort` prompts for one key like org does: `a`lpha
(case-insensitive), `n`umeric (non-numbers count as 0), `t`ime (ISO dates with an
optional time, or `H:MM[:SS]` durations), uppercase to sort in reverse. Sorting is
stable. Add your own methods in `sort.methods`:

```lua
require("markdown-table").setup {
  sort = {
    methods = {
      -- key: the prompt key (false hides it); get: the sort key of a trimmed cell
      length = { key = "l", get = function(text) return vim.fn.strdisplaywidth(text) end },
      time = false, -- removes a built-in
    },
  },
}
-- or directly: require("markdown-table").sort { method = "length", reverse = true }
```

The table is realigned on each of these actions, and after `paste_column` and
`delete_column` (`align.on_edit = false` brings back realigning only the edited
column). Typing in a cell doesn't realign; `align.on_insert_leave = true` does that
on leaving insert mode, in markdown buffers.

Like conform's autoformat toggle in LazyVim, it's overridden at runtime by
`vim.g.markdown_table_auto_align`, and that by the buffer-local
`vim.b.markdown_table_auto_align`; `nil` falls through to the next one.
`auto_align_enabled(buf)` tells which applies, e.g. for
[snacks](https://github.com/folke/snacks.nvim) toggles:

```lua
local mt = require("markdown-table")
Snacks.toggle({
  name = "Table auto-align",
  get = function() return mt.auto_align_enabled() end,
  set = function(state) vim.g.markdown_table_auto_align = state end,
}):map("<leader>ut")
Snacks.toggle({
  name = "Table auto-align (buffer)",
  get = function() return mt.auto_align_enabled() end,
  set = function(state) vim.b.markdown_table_auto_align = state end,
}):map("<leader>uT")
```

#### Keymaps

No keys are mapped by default. With plain `vim.keymap.set`, falling back to the
key's own action outside a table (the `"in"` flags run the fallback before any
typeahead, without remapping):

```lua
local mt = require("markdown-table")
local function with_fallback(action, key)
  return function()
    if not action() then
      vim.api.nvim_feedkeys(vim.keycode(key), "in", false)
    end
  end
end

vim.keymap.set({ "n", "i" }, "<Tab>", with_fallback(mt.next_cell, "<Tab>"))
vim.keymap.set({ "n", "i" }, "<S-Tab>", with_fallback(mt.prev_cell, "<S-Tab>"))
vim.keymap.set("i", "<CR>", with_fallback(mt.next_row, "<CR>"))
-- blank the cell and type a new value, like Doom's RET
vim.keymap.set("n", "<CR>", with_fallback(function() return mt.blank_cell { insert = true } end, "<CR>"))
vim.keymap.set("n", "o", with_fallback(function() return mt.insert_row { insert = true } end, "o"))
vim.keymap.set("n", "O", with_fallback(function()
  return mt.insert_row { position = "before", insert = true }
end, "O"))

vim.keymap.set("n", "<localleader>ba", mt.align, { desc = "Align table" })
vim.keymap.set({ "n", "x" }, "<localleader>bb", mt.blank_cell, { desc = "Blank table cell" })
vim.keymap.set({ "n", "x" }, "<localleader>bs", mt.sort, { desc = "Sort table" })
for key, dir in pairs { j = "down", k = "up" } do
  vim.keymap.set("n", "<M-" .. key .. ">", function() mt.move_row(dir) end)
end
for key, dir in pairs { h = "left", l = "right" } do
  vim.keymap.set("n", "<M-" .. key .. ">", function() mt.move_column(dir) end)
end
for key, dir in pairs { Left = "left", Down = "down", Up = "up", Right = "right" } do
  vim.keymap.set("n", "<S-" .. key .. ">", function() mt.move_cell(dir) end)
end
```

To share `<Tab>` with completion, snippets and the like, use
[mini.keymap](https://github.com/nvim-mini/mini.keymap)'s multi-step mappings.
Its conditions run in an expression mapping, where text can't be changed, so use
`in_table` as the condition and return the action to run it afterwards:

```lua
local mt = require("markdown-table")
local function table_step(action, opts)
  return {
    condition = function() return mt.in_table(opts) end,
    action = function() return action end,
  }
end

local map_multistep = require("mini.keymap").map_multistep
-- headerless: <Tab> on `| Col A | Col B` completes it into a table
map_multistep({ "n", "i" }, "<Tab>", { "pmenu_next", table_step(mt.next_cell, { headerless = true }) })
map_multistep({ "n", "i" }, "<S-Tab>", { "pmenu_prev", table_step(mt.prev_cell) })
map_multistep("i", "<CR>", { "pmenu_accept", table_step(mt.next_row, { headerless = true, next_row = true }) })
map_multistep("n", "<CR>", { table_step(function() mt.blank_cell { insert = true } end, { cell = true }) })
```

#### Textobjects

`select_textobject(kind, ai_type)` selects the `"cell"` or the `"table"` under the
cursor, following [evil-org](https://github.com/Somelauw/evil-org-mode)'s `ae`/`ie`
and `ar`/`ir`:

| Kind      | `"a"`                                   | `"i"`           |
| --------- | --------------------------------------- | --------------- |
| `"cell"`  | Cell with its padding and right pipe    | Trimmed content |
| `"table"` | Whole table and the blank lines below   | Whole table     |

It returns false outside a table, and for a cell on the separator row.

```lua
for lhs, kind in pairs { e = "cell", r = "table" } do
  for _, ai_type in ipairs { "a", "i" } do
    vim.keymap.set({ "x", "o" }, ai_type .. lhs, function()
      require("markdown-table").select_textobject(kind, ai_type)
    end)
  end
end
```

Or with [mini.ai](https://github.com/nvim-mini/mini.ai), which also gives you the next
and the last cell (`cine`, `cile`):

```lua
local mt = require("markdown-table")
require("mini.ai").setup {
  custom_textobjects = { e = mt.mini_ai_spec("cell"), r = mt.mini_ai_spec("table") },
}
```

## Installation

No emacs-style keybindings supplied in theses examples. It's up to you if you
want to use them, or if you want to map the those actions to something else.

An example of full and quite lengthy list of all main actions mapped can be
found in [my personal config](https://github.com/religiosa1/nvim-config/blob/d4140317eaede7294c1f52608c6f1950893adabe/lua/plugins/lang_markdown.lua#L208-L208)

### Lazy:

(require is inside of handler, to ensure proper lazy loading)

```lua
{
  "religiosa1/markdown-table.nvim",
  lazy = true,
  ft = { "markdown", "text", "plaintext" },
  keys = {
    {
      "<leader>jtt",
      function()
        require("markdown-table").create_table()
      end,
      mode = { "n" },
      desc = "Create a markdown table",
    },
    {
      "<leader>jtd",
      function()
        require("markdown-table").delete_column { to_reg = true }
      end,
      mode = { "n", "x" },
      desc = "Cut a markdown table column",
    },
    {
      "<leader>jtD",
      function()
        require("markdown-table").delete_column()
      end,
      mode = { "n", "x" },
      desc = "Delete a markdown table column without cutting",
    },
    {
      "<leader>jtA",
      function()
        require("markdown-table").paste_column { paste_mode = "before" }
      end,
      mode = { "n" },
      desc = "Add a markdown table column before",
    },
    {
      "<leader>jta",
      function()
        require("markdown-table").paste_column { paste_mode = "after" }
      end,
      mode = { "n" },
      desc = "Add a markdown table column after",
    },
    {
      "<leader>jtP",
      function()
        require("markdown-table").paste_column { paste_mode = "before", from_reg = true }
      end,
      mode = { "n" },
      desc = "Paste a markdown table column before",
    },
    {
      "<leader>jtp",
      function()
        require("markdown-table").paste_column { paste_mode = "after", from_reg = true }
      end,
      mode = { "n" },
      desc = "Paste a markdown table column after",
    },
    {
      "<leader>jty",
      function()
        require("markdown-table").yank_converted { direction = "to_tsv" }
      end,
      mode = { "n", "x" },
      desc = "Yank TSV representation",
    },
    {
      "<leader>jtY",
      function()
        require("markdown-table").yank_converted {
          direction = "to_tsv",
          skip_header = true,
        }
      end,
      mode = { "n", "x" },
      desc = "Yank TSV without header",
    },
    {
      "<leader>jtc",
      function()
        require("markdown-table").convert_table()
      end,
      mode = { "n", "x" },
      desc = "Toggle between TSV and a markdown table",
    },
  },
}
```

### nvim.pack:

```lua

vim.pack.add { "religiosa1/markdown-table.nvim" }
local MdTable = require("markdown-table")
MdTable.setup {
  -- your config opts here
}
vim.api.nvim_create_autocmd("FileType", {
  desc = "markdown-table bindings",
  pattern = { "markdown", "text", "plaintext" },
  callback = function(args)
    local buf_id = args.buf

    vim.keymap.set({ "n" }, "<leader>jtt", function()
      MdTable.create_table()
    end, {
      buf = buf_id,
      desc = "Create a markdown table",
    })

    vim.keymap.set({ "n", "x" }, "<leader>jtD", function()
      MdTable.delete_column()
    end, {
      buf = buf_id,
      desc = "Delete a markdown table column without cutting",
    })
    vim.keymap.set({ "n" }, "<leader>jtA", function()
      MdTable.paste_column { paste_mode = "before" }
    end, {
      buf = buf_id,
      desc = "Add a markdown table column before",
    })
    vim.keymap.set({ "n" }, "<leader>jta", function()
      MdTable.paste_column { paste_mode = "after" }
    end, {
      buf = buf_id,
      desc = "Add a markdown table column after",
    })
    vim.keymap.set({ "n" }, "<leader>jtP", function()
      MdTable.paste_column { paste_mode = "before", from_reg = true }
    end, {
      buf = buf_id,
      desc = "Paste a markdown table column before",
    })
    vim.keymap.set({ "n" }, "<leader>jtp", function()
      MdTable.paste_column { paste_mode = "after", from_reg = true }
    end, {
      buf = buf_id,
      desc = "Paste a markdown table column after",
    })
    vim.keymap.set({ "n", "x" }, "<leader>jty", function()
      MdTable.yank_converted { direction = "to_tsv" }
    end, {
      buf = buf_id,
      desc = "Yank TSV representation",
    })
    vim.keymap.set({ "n", "x" }, "<leader>jtY", function()
      MdTable.yank_converted { direction = "to_tsv", skip_header = true }
    end, {
      buf = buf_id,
      desc = "Yank TSV without header",
    })
    vim.keymap.set({ "n", "x" }, "<leader>jtc", function()
      MdTable.convert_table()
    end, {
      buf = buf_id,
      desc = "Toggle between TSV and a markdown table",
    })
  end
})

```

## Configuration

All configuration values are optional and provided here only for the reference

```lua
{
	new_table = {
		prompt = "Enter table size",
		default_n_lines = 0,
		max_width = 30,
		max_height = 50,
		-- header text of generated columns: a format string (%d is the column
		-- index, omit it for no index) or a function `fun(idx): string`
		header = "Header%d",
	},
	-- column added by paste_column without from_reg
	new_column = {
		header = "Header", -- same format as new_table.header
	},
	paste = {
		-- pasted content without a header separator (e.g. from google docs):
    -- "header" (first line is the header) or
    -- "body" (blank header, all lines go into the body)
		missing_separator = "header",
	},
	convert = {
		-- create_or_convert and convert_under_cursor recognize box-drawing tables;
		-- false splits them like any other text
		box = true,
	},
	align = {
		-- realign the whole table after paste_column/delete_column;
		-- false only touches the edited column
		on_edit = true,
		-- realign the table under the cursor on InsertLeave, markdown buffers only;
		-- vim.g/vim.b.markdown_table_auto_align override it
		on_insert_leave = false,
	},
	move_row = {
		-- "swap": the header and the first body row trade places;
		-- "fixed": the header doesn't move
		header = "swap",
	},
	sort = {
		-- by name, as sort({ method = name }) takes it; key is the prompt key
		-- (uppercase reverses), get returns a cell's sort key. false removes one
		methods = {
			alpha = { key = "a", get = require("markdown-table.sort").alpha },
			numeric = { key = "n", get = require("markdown-table.sort").numeric },
			time = { key = "t", get = require("markdown-table.sort").time },
		},
	},
	yank = {
		-- notification after yank_converted; return nil to skip it.
		-- info: { count, direction = "to_tsv" | "to_markdown" | "to_box", skip_header }
		message = function(info)
			if info.direction == "to_markdown" then
				return string.format("Yanked %d markdown table lines", info.count)
			elseif info.direction == "to_box" then
				return string.format("Yanked %d box table lines", info.count)
			end
			local header = info.skip_header and "without" or "with"
			return string.format("Yanked %d TSV lines %s header", info.count, header)
		end,
	},
}
```

## License

markdown-table.nvim is MIT licensed.
