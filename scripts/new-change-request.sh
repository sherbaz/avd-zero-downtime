#!/usr/bin/env bash
# Commits the changed hosts files to a branch and opens a pull request for them.
# Usage: new-change-request.sh <branch> <title> <body-file>
set -euo pipefail

branch="$1" title="$2" body_file="$3"
files="config/*.hosts.tfvars.json"

if git diff --quiet -- "$files"; then
  echo "Nothing changed in ${files}."
  exit 0
fi

git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
git switch -C "$branch"
git add -- "$files"
git commit -m "$title"
git push --force origin "$branch"

if [ -z "$(gh pr list --head "$branch" --base main --state open --json number --jq '.[].number')" ]; then
  gh pr create --base main --head "$branch" --title "$title" --body-file "$body_file"
fi
