#!/bin/bash
# Waits for the newest test run and prints its lines. Asks again if GitHub had no free Mac.
R=$(gh run list -w Tests -L 1 --json databaseId -q '.[0].databaseId')
for t in 1 2 3 4; do
  gh run watch $R --exit-status --interval 15 >/dev/null 2>&1 && break
  gh run view $R 2>/dev/null | grep -q 'not acquired by Runner' && [ $t -lt 4 ] || break
  echo "no free Mac, asking again ($t)"; sleep 20; gh run rerun $R --failed; sleep 20
done
J=$(gh run view $R --json jobs --jq '.jobs[0].databaseId'); gh run view $R --json conclusion --jq .conclusion
gh api --allow-escape-sequences "repos/{owner}/{repo}/actions/jobs/$J/logs" | sed 's/\x1b\[[0-9;]*m//g; s/^[0-9T:.-]*Z //' | grep -E 'error:|FAIL|pass  |passed,|Fatal' | cut -c1-220 | sort -u
