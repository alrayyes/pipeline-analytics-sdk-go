#!/usr/bin/env bash
# Checks that every workflow which merges a pull request does it with
# RELEASE_TOKEN. A push made with GITHUB_TOKEN starts no workflows, so a merge
# armed with it runs neither CI nor Release on main (#119).
#
# Runs in the always-on `changes` job. It reads the workflow as text, one step
# at a time (a step starts `      - `, a job at two spaces): a step that merges
# has to set GH_TOKEN itself, in `env`, and not reassign it in its script.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dir="${1:-$here/../workflows}"
failures=0
merging=0

for file in "$dir"/*.yml "$dir"/*.yaml; do
  [ -e "$file" ] || continue
  # Prints "ok <line>" or "bad <line>" for each step that merges.
  steps="$(awk '
    function flush() {
      if (merge) print (token && !override ? "ok" : "bad"), start
      merge = token = override = 0
    }
    /^      - / || /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { flush(); start = NR }
    /^[[:space:]]*#/ { next }
    # Joins a command split with a trailing backslash.
    /\\$/ { held = held substr($0, 1, length($0) - 1) " "; next }
    { line = held $0; held = "" }
    line ~ /gh[[:space:]]+pr[[:space:]]+merge/ || line ~ /gh[[:space:]]+api[[:space:]].*\/merge/ { merge = 1 }
    line ~ /(GH_TOKEN|GITHUB_TOKEN)=/ { override = 1 }
    line ~ /^[[:space:]]*GH_TOKEN:[[:space:]]*\$\{\{[[:space:]]*secrets\.RELEASE_TOKEN[[:space:]]*\}\}[[:space:]]*$/ { token = 1 }
    END { flush() }
  ' "$file")"
  [ -n "$steps" ] || continue
  merging=$((merging + 1))

  bad="$(awk '$1 == "bad" { printf "%s%s", sep, $2; sep = ", " }' <<<"$steps")"
  if [ -z "$bad" ]; then
    echo "ok:   $(basename "$file") merges with RELEASE_TOKEN"
  else
    echo "FAIL: $(basename "$file"): the step at line $bad merges without GH_TOKEN: \${{ secrets.RELEASE_TOKEN }}"
    failures=$((failures + 1))
  fi
done

if [ "$merging" -eq 0 ]; then
  echo "FAIL: no workflow in $dir merges a pull request, so this check proves nothing"
  failures=$((failures + 1))
fi

[ "$failures" -eq 0 ]
