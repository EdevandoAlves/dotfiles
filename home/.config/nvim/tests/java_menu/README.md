# Java Menu — suíte de testes

Runner único, sem framework próprio: cada spec é um script Lua executado em
uma sessão própria de `nvim --headless -u NONE -n` (sem shada/viminfo), logo
não há dependência de estado entre specs ou execuções.

## Pré-requisitos

| Dependência | Obrigatória para | Caminho típico |
| --- | --- | --- |
| Neovim >= 0.11 | tudo | `nvim` no PATH |
| jc.nvim | `jc_compat_spec`, `new_template_indent_spec`, specs INTEGRATION | `~/.local/share/nvim/lazy/jc.nvim` |
| nvim-jdtls + nvim-lspconfig | specs INTEGRATION | `~/.local/share/nvim/lazy/` |
| nvim-dap + java-debug | attach final do `jdtls_projects_spec` | `~/.local/share/nvim/lazy/` + `stdpath("data")/mason/share/java-debug-adapter` |
| jdtls (binário) | specs INTEGRATION | `stdpath("data")/mason/bin/jdtls` ou PATH |
| Maven | `build_isolation_spec` | `mvn` no PATH |
| Gradle | não usado em execução | — (specs Gradle são estáticos; execução real só quando houver binário/wrapper) |

Diretórios ausentes em `~/.local/share/nvim/lazy/` são simplesmente omitidos
do rtp pelo runner; specs que dependem deles falham com mensagem clara ou
pulam (ex.: `new_template_indent_spec` sem `jc.templates`).

## Comandos

De qualquer diretório:

```sh
tests/java_menu/run.sh fast         # 11 specs rápidos (sem JDTLS real)
tests/java_menu/run.sh integration  # 4 specs com JDTLS/DAP/Maven reais
tests/java_menu/run.sh all          # ambos
```

Ajustes opcionais por variável de ambiente: `NVIM`,
`JAVA_MENU_TEST_TIMEOUT_FAST` (180 s), `JAVA_MENU_TEST_TIMEOUT_INTEGRATION`
(900 s), `JAVA_MENU_TEST_LOG_DIR` (padrão `/tmp/opencode/java-menu-tests/...`).

## Como interpretar falhas

- Cada spec imprime `PASS (Ns)` ou `FAIL (exit=N, Ns)`.
- No `FAIL`, o runner imprime **toda** a saída do nvim (stack trace do
  `assert` incluído) e guarda o log completo em `logs:` indicado no banner.
- O runner termina com exit code `1` se qualquer spec falhar (`0` no
  sucesso, `2` em uso incorreto). A asserção que falha aparece como a última
  linha do log, com o motivo entre aspas.

## O que cada grupo exige

**FAST** — sem servidor JDTLS. Fixtures temporárias em `/tmp`
(`fixtures.lua`), mock apenas para simular APIs ausentes (blink, dap,
internas do jc). `jc.nvim` real entra via rtp quando instalado
(`jc_compat_spec`, `modules_spec`).

**INTEGRATION** — JDTLS real em um ou dois projetos simultâneos
(`lsp_clients_spec`, `refactor_lsp_spec`, `jdtls_projects_spec` com Replace
Import, Generate Constructor e attach DAP real) e processos Maven reais
(`build_isolation_spec`: `mvnw` dorminhoco + `mvn -pl <módulo> -am compile`
real).

## Isolamento

- Fixtures são criadas em diretórios temporários exclusivos; nada é escrito
  em projetos reais nem nos caches do usuário.
- Cada spec encerra seus clientes JDTLS antes de `qa!`; o runner ainda faz
  uma varredura final por processos jdtls órfãos que referenciem diretórios
  de teste (`java-menu-`, `jdtls-ws-`) e os encerra.
- Execuções repetidas não dependem de `package.loaded` residual: cada spec
  é um processo nvim novo.

## Compatibilidade jc.nvim

A suíte é validada contra a versão instalada — registre a revisão no
relatório da fase (o banner do runner imprime `jc.nvim: <tag/rev>`).
`jc_compat_spec` verifica os contratos do adaptador `lua/java_menu/jc.lua`:
API presente (jc real), função interna ausente, retorno inesperado e erro em
API — em todos os casos sem aplicação parcial (nil + motivo, operação
desabilitada).

## Cobertura por prioridade (6B.4B §4)

| Item | Spec | Grupo |
| --- | --- | --- |
| A. seleção do cliente JDTLS | `lsp_clients_spec`, `refactor_lsp_spec`, `jdtls_projects_spec` | INTEGRATION |
| B. proteção outro projeto | `lsp_clients_spec`, `jdtls_projects_spec`, `debug_project_spec` | AMBOS |
| C. WorkspaceEdit preview/apply/cancel | `preview_workspaceedit_spec`, `refactor_lsp_spec` (real) | AMBOS |
| D. buffers modificados/concorrência | `preview_workspaceedit_spec` (J, K), `preview_paths_spec`, `refactor_lsp_spec` | AMBOS |
| E. módulos Maven/Gradle aninhados | `project_nested_spec`, `project_gradle_spec` | FAST |
| F. isolamento de processos Build | `build_isolation_spec` | INTEGRATION |
| G. compatibilidade do adaptador jc | `jc_compat_spec`, `modules_spec` | FAST |
| H. API interna jc ausente/quebrada | `jc_compat_spec` (seções 2–4) | FAST |
| I. New e Generate básicos | `new_template_indent_spec` (New), `jdtls_projects_spec` (Generate real) | AMBOS |
| J. disponibilidade dos menus | `modules_spec` | FAST |
