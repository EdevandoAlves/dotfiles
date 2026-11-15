-- B4 (real): dois projetos com o mesmo basename em paths distintos, cada um
-- com workspace JDTLS exclusivo; D (reabrir preserva identidade) e E (dois
-- projetos simultâneos). Ao final, Attach JVM real via nvim-dap + java-debug (H).
--
-- Run:
--   nvim --headless -u NONE \
--     -c "set rtp+=/home/vz/dotfiles/home/.config/nvim" \
--     -c "set rtp+=/home/vz/.local/share/nvim/lazy/nvim-jdtls" \
--     -c "set rtp+=/home/vz/.local/share/nvim/lazy/nvim-lspconfig" \
--     -c "set rtp+=/home/vz/.local/share/nvim/lazy/nvim-dap" \
--     -c "luafile tests/java_menu/jdtls_projects_spec.lua" -c qa

local lsp = require("java_menu.lsp")
local project = require("java_menu.project")
local fixtures = require("tests.java_menu.fixtures")

local ok_jdtls, jdtls = pcall(require, "jdtls")
assert(ok_jdtls and type(jdtls.start_or_attach) == "function", "nvim-jdtls indisponível")
local jdtls_bin = vim.fn.exepath("jdtls")
if jdtls_bin == "" then
  jdtls_bin = vim.fn.stdpath("data") .. "/mason/bin/jdtls"
end
assert(vim.fn.filereadable(jdtls_bin) == 1, "jdtls não está disponível")

local debug_jar = vim.fn.stdpath("data") .. "/mason/share/java-debug-adapter/com.microsoft.java.debug.plugin.jar"
assert(vim.fn.filereadable(debug_jar) == 1, "java-debug não está instalado no mason")

local ws = "/tmp/opencode/jdtls-ws-" .. tostring(vim.fn.getpid())
vim.fn.system({ "rm", "-rf", ws })
local a = ws .. "/wsa/alpha"
local b = ws .. "/wsb/alpha"
vim.fn.mkdir(a .. "/src/main/java/com/wsa", "p")
vim.fn.mkdir(b .. "/src/main/java/com/wsb", "p")

local function pom(path, name)
  vim.fn.writefile({
    '<project xmlns="http://maven.apache.org/POM/4.0.0">',
    "  <modelVersion>4.0.0</modelVersion>",
    "  <groupId>com.ws</groupId>",
    "  <artifactId>" .. name .. "</artifactId>",
    "  <version>1.0</version>",
    "  <properties><maven.compiler.release>21</maven.compiler.release></properties>",
    "</project>",
  }, path)
end

pom(a .. "/pom.xml", "alpha-wsa")
pom(b .. "/pom.xml", "alpha-wsb")
local main_a = a .. "/src/main/java/com/wsa/Main.java"
local main_b = b .. "/src/main/java/com/wsb/Main.java"
vim.fn.writefile({ "package com.wsa;", "", "public class Main {}" }, main_a)
vim.fn.writefile({ "package com.wsb;", "", "public class Main {}" }, main_b)

-- mesmo caminho de cmd usado pelo handler em plugins/java.lua
local wdir_a = project.workspace_dir(a)
local wdir_b = project.workspace_dir(b)
assert(wdir_a ~= wdir_b, "C: workspaces de projetos com mesmo basename colidiram")
assert(vim.fn.fnamemodify(wdir_a, ":t") ~= "alpha", "workspace voltou ao esquema de basename")
assert(vim.fn.fnamemodify(wdir_b, ":t") ~= "alpha", "workspace voltou ao esquema de basename")

local function jdtls_clients()
  return vim.lsp.get_clients({ name = "jdtls" })
end

local function client_for(bufnr)
  local client = lsp.client(bufnr)
  assert(client, "jdtls não anexou ao buffer " .. bufnr)
  return client
end

-- E/C. primeiro projeto (alpha em wsa), com java-debug no cliente (para o DAP)
vim.cmd("edit " .. vim.fn.fnameescape(main_a))
jdtls.start_or_attach({
  cmd = { jdtls_bin, "-data", wdir_a },
  root_dir = a,
  capabilities = lsp.capabilities(),
  init_options = { bundles = { debug_jar } },
})
assert(
  fixtures.wait_for(60000, function()
    return lsp.client(0) ~= nil
  end),
  "jdtls do projeto A não anexou"
)
local client_a = client_for(0)
assert(client_a.config.root_dir == a, "root do cliente A diverge")
assert(project.client_workspace_dir(client_a) == wdir_a, "cliente A usa outro workspace")
assert(#jdtls_clients() == 1, "cliente extra inesperado")

-- D. reabrir o mesmo projeto (outro arquivo) preserva cliente e identidade
local util_a = a .. "/src/main/java/com/wsa/Util.java"
vim.fn.writefile({ "package com.wsa;", "", "public class Util {}" }, util_a)
vim.cmd("edit " .. vim.fn.fnameescape(util_a))
jdtls.start_or_attach({
  cmd = { jdtls_bin, "-data", wdir_a },
  root_dir = a,
  capabilities = lsp.capabilities(),
  init_options = { bundles = { debug_jar } },
})
fixtures.wait_for(3000, function()
  return false
end)
assert(#jdtls_clients() == 1, "D: reabrir o mesmo projeto criou um segundo cliente")
local client_a2 = lsp.client(vim.fn.bufnr(util_a))
assert(client_a2.id == client_a.id, "D: cliente do projeto mudou na reabertura")
assert(project.client_workspace_dir(client_a2) == wdir_a, "D: identidade do workspace mudou")

-- E. segundo projeto com o MESMO basename, simultâneo
vim.cmd("edit " .. vim.fn.fnameescape(main_b))
jdtls.start_or_attach({
  cmd = { jdtls_bin, "-data", wdir_b },
  root_dir = b,
  capabilities = lsp.capabilities(),
})
assert(
  fixtures.wait_for(60000, function()
    local client = nil
    for _, c in ipairs(jdtls_clients()) do
      if c.config.root_dir == b then
        client = c
      end
    end
    return client ~= nil
  end),
  "jdtls do projeto B não anexou"
)
assert(#jdtls_clients() == 2, "E: esperava 2 clientes simultâneos, recebi " .. #jdtls_clients())
local client_b = client_for(vim.fn.bufnr(main_b))
assert(client_b.config.root_dir == b, "root do cliente B diverge")
assert(project.client_workspace_dir(client_b) == wdir_b, "cliente B usa outro workspace")
assert(client_b.id ~= client_a.id, "clientes A/B deveriam ser distintos")
assert(lsp.client(vim.fn.bufnr(main_a)).id == client_a.id, "buffer do projeto A perdeu o cliente certo")

-- H (real). Attach JVM via nvim-dap + java-debug, sem regressão
local dap_ok, dap = pcall(require, "dap")
assert(dap_ok, "nvim-dap indisponível para o teste de Attach")
jdtls.setup_dap({})

local debug_root = ws .. "/attach"
vim.fn.mkdir(debug_root .. "/src", "p")
vim.fn.writefile({
  "public class Sleeper {",
  "  public static void main(String[] a) throws Exception {",
  "    Thread.sleep(60000);",
  "  }",
  "}",
}, debug_root .. "/src/Sleeper.java")
local job = vim.fn.jobstart({
  "java",
  "-agentlib:jdwp=transport=dt_socket,server=y,suspend=n,address=127.0.0.1:5005",
  "-cp",
  debug_root .. "/src",
  "Sleeper",
})
assert(job > 0, "não consegui lançar a JVM alvo")

-- espera a porta JDWP abrir (via /dev/tcp do bash; portátil e sem ss)
local function port_open(port)
  vim.fn.system({ "bash", "-c", "exec 3<>/dev/tcp/127.0.0.1/" .. port .. " && exec 3>&-" })
  return vim.v.shell_error == 0
end
assert(
  vim.wait(20000, function()
    return port_open(5005)
  end, 300),
  "porta JDWP 5005 não abriu"
)

local notices = {}
local ui = require("java_menu.ui")
ui.notify = function(msg, _)
  notices[#notices + 1] = tostring(msg)
end
ui.jdtls_attached = function(_)
  return true
end
local ask_values = { "127.0.0.1", "5005" }
ui.ask = function(_, _, cb)
  cb(table.remove(ask_values, 1))
end
local menu_cb
ui.menu = function(_, _, on_choice)
  menu_cb = on_choice
end

-- o cliente usado pelo java-debug é o do buffer atual (precisa ser do projeto A,
-- que carrega o bundle java-debug)
vim.cmd("edit " .. vim.fn.fnameescape(main_a))
local debug_menu = require("java_menu.debug")
debug_menu.debug()
menu_cb({ key = "attach" })
assert(
  fixtures.wait_for(30000, function()
    return dap.session() ~= nil
  end),
  "sessão DAP não iniciou: " .. table.concat(notices, "; ")
)
assert(dap.session().config.request == "attach", "sessão não é attach")
assert(dap.session().config.hostName == "127.0.0.1" and dap.session().config.port == 5005, "alvo do attach diverge")

pcall(dap.disconnect, { terminateDebuggee = true })
assert(
  fixtures.wait_for(15000, function()
    return dap.session() == nil
  end),
  "sessão DAP não encerrou"
)
vim.fn.jobstop(job)

print("jdtls_projects_spec: OK")
vim.cmd("qa!")
