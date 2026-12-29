#!/bin/bash
# Waits for the newest build, then puts its app and pictures in the folder given.
# When GitHub had no free Mac, it asks again, up to three times.
R=$(gh run list -w Lamha -L 1 --json databaseId -q '.[0].databaseId'); mkdir -p "$1"
for t in 1 2 3 4; do
  gh run watch $R --exit-status --interval 15 >/dev/null 2>&1 && break
  gh run view $R 2>/dev/null | grep -q 'not acquired by Runner' && [ $t -lt 4 ] || break
  echo "no free Mac, asking again ($t)"; sleep 20; gh run rerun $R --failed; sleep 20
done
gh run view $R | sed -n 1,28p
gh run view $R --log-failed 2>/dev/null | grep -E 'error:|##\[error|FAIL|passed,' | cut -c1-260 | sort -u | head -40
gh release download test-$R-app -D "$1" --clobber; gh release download test-$R-pictures -D "$1" --clobber && (cd "$1" && unzip -qo pictures.zip); ls -R "$1"
