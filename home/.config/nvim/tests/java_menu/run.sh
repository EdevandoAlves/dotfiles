#!/usr/bin/env bash
# Runner único dos testes do Java Menu.
#
# Uso (de qualquer diretório):
#   tests/java_menu/run.sh fast         # só os testes rápidos (sem JDTLS real)
#   tests/java_menu/run.sh integration  # só os testes com JDTLS/DAP/Maven reais
#   tests/java_menu/run.sh all          # fast + integration
#
# Variáveis de ambiente opcionais:
#   NVIM                                binário nvim (padrão: nvim no PATH)
#   JAVA_MENU_TEST_TIMEOUT_FAST         timeout por spec FAST em segundos (180)
#   JAVA_MENU_TEST_TIMEOUT_INTEGRATION  timeout por spec INTEGRATION em segundos (900)
#   JAVA_MENU_TEST_LOG_DIR              diretório de logs (/tmp/opencode/java-menu-tests/...)
#
# Cada spec roda em uma sessão própria de nvim --headless -u NONE -n
# (sem shada/viminfo), logo não há dependência de estado de sessões
# anteriores. Falhas imprimem a saída completa do nvim (stack trace
# incluído) e o runner termina com exit code != 0.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
GROUP="${1:-fast}"

case "$GROUP" in
  fast | integration | all) ;;
  *)
    echo "uso: $0 [fast|integration|all]" >&2
    exit 2
    ;;
esac

NVIM="${NVIM:-nvim}"
command -v "$NVIM" >/dev/null 2>&1 || {
  echo "nvim não encontrado no PATH (ajuste NVIM=...)" >&2
  exit 2
}

LAZY_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/nvim/lazy"
LOG_DIR="${JAVA_MENU_TEST_LOG_DIR:-/tmp/opencode/java-menu-tests/run-$(date +%Y%m%d-%H%M%S)-$$}"
mkdir -p "$LOG_DIR"

TMO_FAST="${JAVA_MENU_TEST_TIMEOUT_FAST:-180}"
TMO_INTEGRATION="${JAVA_MENU_TEST_TIMEOUT_INTEGRATION:-900}"

TIMEOUT_BIN="timeout"
command -v timeout >/dev/null 2>&1 || TIMEOUT_BIN=""

# --- ambiente (registrado no início de cada execução) ----------------------

nvim_version="$("$NVIM" --headless -u NONE -n -c 'lua io.write(string.format("%d.%d.%d", vim.version().major, vim.version().minor, vim.version().patch), "\n")' -c qa! 2>/dev/null)"
jc_rev="ausente"
if [ -d "$LAZY_DIR/jc.nvim" ]; then
  jc_rev="$(git -C "$LAZY_DIR/jc.nvim" describe --tags --always 2>/dev/null \
    || git -C "$LAZY_DIR/jc.nvim" rev-parse --short HEAD 2>/dev/null \
    || echo "revisão desconhecida")"
fi
jdtls_path="$("$NVIM" --headless -u NONE -n -c 'lua io.write(vim.fn.exepath("jdtls") ~= "" and vim.fn.exepath("jdtls") or (vim.fn.stdpath("data").."/mason/bin/jdtls"), "\n")' -c qa! 2>/dev/null)"
[ -f "$jdtls_path" ] || jdtls_path="$jdtls_path (AUSENTE)"
mvn_state="$(command -v mvn >/dev/null 2>&1 && echo "$(command -v mvn)" || echo "AUSENTE")"

echo "== java_menu tests =="
echo "repo:      $REPO_DIR"
echo "nvim:      $nvim_version"
echo "jc.nvim:   $jc_rev"
echo "jdtls:     $jdtls_path"
echo "mvn:       $mvn_state"
echo "logs:      $LOG_DIR"
echo

# --- specs ------------------------------------------------------------------

# FAST: nada de servidor JDTLS real. jc.nvim real entra via rtp quando
# instalado (adaptador e jc.templates); mocks só simulam APIs ausentes.
FAST_SPECS=(
  capabilities_spec
  modules_spec
  jc_compat_spec
  debug_project_spec
  move_destination_label_spec
  new_template_indent_spec
  preview_paths_spec
  preview_workspaceedit_spec
  project_gradle_spec
  project_nested_spec
  project_workspace_spec
)

# INTEGRATION: JDTLS real (lsp_clients, refactor_lsp, jdtls_projects inclui
# DAP attach) e processos Maven reais (build_isolation).
INTEGRATION_SPECS=(
  lsp_clients_spec
  refactor_lsp_spec
  jdtls_projects_spec
  build_isolation_spec
)

# --- execução ----------------------------------------------------------------

# rtp: config do Java Menu + plugins reais quando instalados. Diretórios
# ausentes são simplesmente omitidos (specs que dependem deles falham com
# mensagem clara ou pulam, conforme o próprio spec).
RTP=(-c "set rtp+=$REPO_DIR")
for p in nvim-jdtls nvim-lspconfig nvim-dap jc.nvim; do
  [ -d "$LAZY_DIR/$p" ] && RTP+=(-c "set rtp+=$LAZY_DIR/$p")
done

PASS=0
FAIL=0
FAILED_NAMES=()

run_spec() {
  local name="$1" timeout_s="$2"
  local log="$LOG_DIR/$name.log"
  printf '%-34s' "$name"
  local t0 t1 rc
  t0=$(date +%s)
  if [ -n "$TIMEOUT_BIN" ]; then
    (cd "$REPO_DIR" && timeout --foreground "$timeout_s" "$NVIM" --headless -u NONE -n \
      "${RTP[@]}" -c "luafile $SCRIPT_DIR/$name.lua" -c "qa!") >"$log" 2>&1
  else
    (cd "$REPO_DIR" && "$NVIM" --headless -u NONE -n \
      "${RTP[@]}" -c "luafile $SCRIPT_DIR/$name.lua" -c "qa!") >"$log" 2>&1
  fi
  rc=$?
  t1=$(date +%s)
  if [ "$rc" -eq 0 ]; then
    PASS=$((PASS + 1))
    echo "PASS ($((t1 - t0))s)"
  else
    FAIL=$((FAIL + 1))
    FAILED_NAMES+=("$name")
    echo "FAIL (exit=$rc, $((t1 - t0))s)"
    echo "---- saída completa: $name ----"
    cat "$log"
    echo "----------------------------------------------"
  fi
}

run_group() {
  local label="$1" timeout_s="$2"
  shift 2
  echo "== $label =="
  local name
  for name in "$@"; do
    run_spec "$name" "$timeout_s"
  done
  echo
}

# Limpa somente recursos criados pelos testes: processos jdtls cujo comando
# referencia diretórios de fixture do Java Menu ou os workspaces de teste.
sweep_test_processes() {
  local killed=0
  if command -v pkill >/dev/null 2>&1; then
    pkill -f 'jdtls.*java-menu-' 2>/dev/null && killed=1
    pkill -f 'jdtls-ws-' 2>/dev/null && killed=1
  fi
  [ "$killed" -eq 1 ] && echo "aviso: processos jdtls órfãos de teste foram encerrados" >&2
}

if [ "$GROUP" = fast ] || [ "$GROUP" = all ]; then
  run_group "FAST (${#FAST_SPECS[@]} specs)" "$TMO_FAST" "${FAST_SPECS[@]}"
fi
if [ "$GROUP" = integration ] || [ "$GROUP" = all ]; then
  run_group "INTEGRATION (${#INTEGRATION_SPECS[@]} specs)" "$TMO_INTEGRATION" "${INTEGRATION_SPECS[@]}"
  sweep_test_processes
fi

echo "== resumo =="
echo "PASS: $PASS  FAIL: $FAIL"
if [ "$FAIL" -gt 0 ]; then
  echo "falhas: ${FAILED_NAMES[*]}"
  echo "logs completos em $LOG_DIR"
  exit 1
fi
exit 0
