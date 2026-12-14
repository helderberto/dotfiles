return {
  'RRethy/vim-illuminate',
  event = { 'BufReadPost', 'BufNewFile' },
  config = function()
    require('illuminate').configure({
      delay = 100,
      providers = { 'lsp', 'regex' },
    })
  end,
}
