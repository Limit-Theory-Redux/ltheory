#!/usr/bin/env bash
# Writes script/Config/CreditsContributors.lua, the credits' contributors: the repository's GitHub
# contributors, most commits first, without bots and AI agents. Needs the GitHub CLI (`gh`), signed in.
# Who is credited elsewhere in the credits is left out by Config/Credits.lua, not here.
#
#   tools/credits/update-contributors.sh [owner/repo]
set -euo pipefail
repo="${1:-Limit-Theory-Redux/ltheory}"
root="$(git rev-parse --show-toplevel)"
out="$root/script/Config/CreditsContributors.lua"
# Accounts that are automation, not people: GitHub's bots and AI coding agents.
agents='[[]bot[]]$|claude|anthropic|copilot|codex|devin|openhands|-agent$'

logins="$(gh api --paginate "repos/$repo/contributors?per_page=100" \
    -q ".[] | select(.type == \"User\") | select(.login | test(\"$agents\"; \"i\") | not) | .login")"

{
    echo "-- Generated from $repo's GitHub contributors by tools/credits/update-contributors.sh; do not edit."
    echo "-- GitHub logins, most commits first, without bots and AI agents."
    echo "return {"
    while IFS= read -r login; do
        [ -n "$login" ] && echo "    \"$login\","
    done <<< "$logins"
    echo "}"
} > "$out"
echo "wrote $(grep -c '^    "' "$out") contributors to ${out#"$root"/}"
