#!/bin/bash
# Wrapper around omarchy-agent-usage-update that routes the `agy` collector
# through this plugin's patched agy-usage.py while keeping all other agents
# on the upstream omarchy-agent-usage-update command.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
USAGE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/agents/usage"
mkdir -p "$USAGE_DIR"

flags=()
only=()
declare -A excluded=()

while (( $# > 0 )); do
  case "$1" in
  --force | --limits-only)
    flags+=("$1")
    ;;
  --except)
    if (( $# >= 2 )); then
      excluded["$2"]=1
      shift
    fi
    ;;
  *)
    only+=("$1")
    ;;
  esac
  shift
done

want_agy=0
other_only=()
if [[ -z ${excluded[agy]:-} ]]; then
  if (( ${#only[@]} == 0 )); then
    want_agy=1
  else
    for candidate in "${only[@]}"; do
      if [[ $candidate == "agy" ]]; then
        want_agy=1
      else
        other_only+=("$candidate")
      fi
    done
  fi
else
  other_only=("${only[@]}")
fi

status=0

# Run upstream updater for all non-agy agents when needed.
if (( ${#only[@]} == 0 )) || (( ${#other_only[@]} > 0 )); then
  upstream_args=("${flags[@]}" --except agy)
  for ex in "${!excluded[@]}"; do
    [[ $ex == "agy" ]] && continue
    upstream_args+=(--except "$ex")
  done
  upstream_args+=("${other_only[@]}")
  omarchy-agent-usage-update "${upstream_args[@]}" || status=1
fi

if (( want_agy )); then
  if record=$(python3 "$SCRIPT_DIR/agy-usage.py" "${flags[@]}") && [[ -n $record ]] && jq -e . >/dev/null 2>&1 <<<"$record"; then
    tmp=$(mktemp "$USAGE_DIR/.agy.XXXXXX")
    printf '%s\n' "$record" >"$tmp"
    mv "$tmp" "$USAGE_DIR/agy.json"
  else
    echo "vz.agents: agy collector failed" >&2
    status=1
  fi
fi

exit $status
