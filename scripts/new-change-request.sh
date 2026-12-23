#!/usr/bin/env bash
# Commits the changed session-hosts.json to a branch and opens a pull request for it.
# Usage: New-ChangeRequest.sh <environment> <branch> <title> <body-file>
set -euo pipefail

environment="$1" branch="$2" title="$3" body_file="$4"
file="environments/${environment}/session-hosts.json"

if git diff --quiet -- "$file"; then
  echo "Nothing changed in ${file}."
  exit 0
fi

git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
git switch -C "$branch"
git add "$file"
git commit -m "$title"
git push --force origin "$branch"

if [ -z "$(gh pr list --head "$branch" --base main --state open --json number --jq '.[].number')" ]; then
  gh pr create --base main --head "$branch" --title "$title" --body-file "$body_file"
fi
