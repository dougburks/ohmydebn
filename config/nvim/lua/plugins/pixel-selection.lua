-- Readable selections in OhMyDebn's default theme. Its colorscheme, pixel,
-- gives selected text a gray background but no text color, so Neovim's
-- built-in one stayed: black on dark gray, in selected text and on the
-- selected row of every picker. White, as pixel itself has on the cursor's
-- line. Runs each time pixel is applied, so also when the theme changes
-- while Neovim is open.
vim.api.nvim_create_autocmd("ColorScheme", {
	group = vim.api.nvim_create_augroup("ohmydebn_pixel_selection", { clear = true }),
	pattern = "pixel",
	command = "highlight Visual ctermfg=7",
})

return {}
