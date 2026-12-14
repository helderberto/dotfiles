return {
  'neovim/nvim-lspconfig',
  event = { 'BufReadPre', 'BufNewFile' },
  keys = {
    { '<leader>lI', '<cmd>Mason<cr>', desc = 'Mason' },
  },
  dependencies = {
    { 'williamboman/mason.nvim' },
    { 'williamboman/mason-lspconfig.nvim' },
    { 'WhoIsSethDaniel/mason-tool-installer.nvim' },
    { 'hrsh7th/cmp-nvim-lsp' },
  },

  config = function()
    vim.lsp.config('*', {
      capabilities = require('cmp_nvim_lsp').default_capabilities(),
    })

    vim.lsp.config('lua_ls', {
      settings = {
        Lua = {
          runtime = { version = 'LuaJIT' },
          diagnostics = { globals = { 'vim' } },
        },
      },
    })

    require('mason').setup({})
    require('mason-lspconfig').setup({
      ensure_installed = {
        'ts_ls',
        'eslint',
        'cssls',
        'html',
        'jsonls',
        'gopls',
        'yamlls',
        'cssmodules_ls',
      },
    })
    require('mason-tool-installer').setup({
      ensure_installed = { 'lua-language-server', 'prettierd', 'js-debug-adapter', 'goimports' },
    })

    vim.diagnostic.config({
      virtual_text = true,
      underline = true,
    })

    vim.api.nvim_create_autocmd('LspAttach', {
      callback = function(args)
        local maps = {
          { 'gd', vim.lsp.buf.definition, 'Goto Definition' },
          { 'gD', vim.lsp.buf.declaration, 'Goto declaration' },
          { 'gI', vim.lsp.buf.implementation, 'Goto implementation' },
          { 'gr', vim.lsp.buf.references, 'Goto references' },
          { '<leader>cr', vim.lsp.buf.rename, 'Rename' },
          {
            '<leader>lk',
            function()
              vim.diagnostic.jump({ count = -1, float = true })
            end,
            'Goto previous diagnostic',
          },
          {
            '<leader>lj',
            function()
              vim.diagnostic.jump({ count = 1, float = true })
            end,
            'Goto next diagnostic',
          },
          { '<leader>ca', vim.lsp.buf.code_action, 'Code Action', mode = { 'n', 'v' } },
          { '<leader>gK', vim.lsp.buf.signature_help, 'Signature Help' },
          { '<C-k>', vim.lsp.buf.signature_help, 'Signature Help' },
          { '<leader>li', '<cmd>checkhealth vim.lsp<cr>', 'LSP Info' },
        }
        for _, m in ipairs(maps) do
          vim.keymap.set(m.mode or 'n', m[1], m[2], { buffer = args.buf, desc = m[3] })
        end
      end,
    })

  end,
}
