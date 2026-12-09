vim.filetype.add({
	extension = {
		lp = "clingo",
	},
})

vim.api.nvim_create_autocmd("FileType", {
	pattern = "clingo",
	callback = function()
		vim.bo.commentstring = "% %s"
		vim.bo.comments = ":%"
		vim.bo.indentexpr = "v:lua.require'clingo-syntax.indent'.indentexpr()"
		-- reindent when a line starts with a closing bracket
		vim.bo.indentkeys = "0),0],0},!^F,o,O"
	end,
})

vim.api.nvim_create_autocmd("User", {
	pattern = "TSUpdate",
	callback = function()
		require("nvim-treesitter.parsers").clingo = {
			install_info = {
				url = "https://github.com/potassco/tree-sitter-clingo",
				queries = "queries",
			},
		}
	end,
})

require("nvim-treesitter").install({ "clingo" })
