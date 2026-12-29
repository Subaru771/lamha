#!/bin/bash
# Waits for the newest build, then puts its app and pictures in the folder given.
R=$(gh run list -L 1 --json databaseId -q '.[0].databaseId'); mkdir -p "$1"
gh run watch $R --exit-status --interval 10 >/dev/null 2>&1; gh run view $R | sed -n 1,28p
gh run view $R --log-failed 2>/dev/null | grep -E 'error:|##\[error|FAILED|passed,' | cut -c1-260 | sort -u | head -40
gh release download test-$R-app -D "$1" --clobber; gh release download test-$R-pictures -D "$1" --clobber && (cd "$1" && unzip -qo pictures.zip); ls -R "$1"
