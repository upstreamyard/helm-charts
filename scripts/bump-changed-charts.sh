#!/usr/bin/env bash
# Bumps the chart version of every chart that changed compared to origin/main, as CI (ct lint,
# check-version-increment) requires for any change in charts/<chart>/, including README-only changes.
#
#   scripts/bump-changed-charts.sh "<what changed>"   bump the patch version, set the Artifact Hub
#                                                     "changes" annotation, regenerate READMEs
#   scripts/bump-changed-charts.sh --check [<rev>]    only list charts that still need a bump
#                                                     (default rev: HEAD); exits 1 if there are any
#
# New charts (not on origin/main) and charts already bumped on this branch are skipped.
# The pre-push hook in scripts/git-hooks runs the check; enable it once per clone with
#   git config core.hooksPath scripts/git-hooks
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

version_at() { # <rev> <chart>: prints the chart version at <rev>, or nothing if the chart isn't there
  git show "$1:charts/$2/Chart.yaml" 2>/dev/null | sed -n 's/^version: *"\{0,1\}\([^"]*\)"\{0,1\} *$/\1/p'
}

# Prints the charts that changed between origin/main and <rev> but kept main's version.
# With <rev> = "worktree", uncommitted changes and the Chart.yaml on disk count too.
unbumped() {
  local rev=$1 base chart main_version
  base=$(git merge-base origin/main "${rev/worktree/HEAD}")
  if [ "$rev" = worktree ]; then git diff --name-only "$base" -- charts/; else git diff --name-only "$base" "$rev" -- charts/; fi |
    cut -d/ -f2 | sort -u | while read -r chart; do
      main_version=$(version_at origin/main "$chart")
      [ -n "$main_version" ] || continue # new chart
      if [ "$rev" = worktree ]; then
        [ -f "charts/$chart/Chart.yaml" ] || continue # chart removed
        current=$(sed -n 's/^version: *"\{0,1\}\([^"]*\)"\{0,1\} *$/\1/p' "charts/$chart/Chart.yaml")
      else
        current=$(version_at "$rev" "$chart")
        [ -n "$current" ] || continue
      fi
      [ "$current" = "$main_version" ] && echo "$chart"
    done
  return 0
}

if [ "${1:-}" = --check ]; then
  missing=$(unbumped "${2:-HEAD}")
  [ -z "$missing" ] && exit 0
  echo "These charts changed but still have the version from main (CI will fail):" >&2
  sed 's/^/  - /' <<< "$missing" >&2
  echo "Fix: scripts/bump-changed-charts.sh \"<what changed>\", then commit." >&2
  exit 1
fi

description=${1:?usage: scripts/bump-changed-charts.sh \"<what changed>\" | --check [<rev>]}

yq() {
  if type -P yq >/dev/null; then command yq "$@"
  else docker run --rm -i -u "$(id -u)" -e NEW -e DESCRIPTION -v "$PWD:/workdir" mikefarah/yq:4 "$@"; fi
}

charts=$(unbumped worktree)
[ -n "$charts" ] || { echo "Nothing to bump."; exit 0; }
for chart in $charts; do
  file=charts/$chart/Chart.yaml
  old=$(sed -n 's/^version: *"\{0,1\}\([^"]*\)"\{0,1\} *$/\1/p' "$file")
  IFS=. read -r major minor patch <<< "$old"
  new="$major.$minor.$((patch + 1))"
  NEW=$new DESCRIPTION=$description yq -i '
    .version = strenv(NEW) |
    .annotations."artifacthub.io/changes" = "- kind: changed\n  description: " + strenv(DESCRIPTION) + "\n"
  ' "$file"
  echo "$chart: $old -> $new"
done

docker run --rm -v "$PWD:/helm-docs" -u "$(id -u)" jnorwood/helm-docs:latest --chart-search-root charts >/dev/null
echo "READMEs regenerated. Review with git diff, then commit."
