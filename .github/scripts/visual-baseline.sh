#!/usr/bin/env bash
# Fetches the baseline images for the Visual workflow.
#
#   visual-baseline.sh latest DIR    Downloads the newest `visual-baseline` artifact of an earlier
#                                    Visual run on main into DIR. If every one has expired, downloads
#                                    the images of the newest run that passed instead: they matched
#                                    the baseline of their day. Leaves DIR empty if there is neither.
#   visual-baseline.sh promote RUN DIR
#                                    Downloads the images Visual run RUN rendered into DIR, after
#                                    checking that RUN is a Visual run on main.
#
# Only scheduled and manually started runs on main count: those always run the workflow as it is
# on main, so their artifacts can't come from a pull request's changes.
#
# Needs GH_TOKEN with `actions: read`, GITHUB_REPOSITORY and GITHUB_RUN_ID.
set -euo pipefail

workflow=visual.yml

die() {
  echo "::error::$*" >&2
  exit 1
}

# Succeeds if run $1 is a scheduled or manually started run of this workflow on main.
is_trusted_run() {
  local details
  details=$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$1" \
    --jq '[.path, .head_branch, .event] | join(" ")')
  case "$details" in
    ".github/workflows/$workflow main schedule" | ".github/workflows/$workflow main workflow_dispatch") return 0 ;;
    *) return 1 ;;
  esac
}

# The live artifacts of run $1 whose names match the jq regex $2, one per line.
live_artifacts() {
  gh api "repos/$GITHUB_REPOSITORY/actions/runs/$1/artifacts" \
    --jq ".artifacts[] | select((.name | test(\"$2\")) and (.expired | not)) | .name"
}

latest() {
  local dir=$1 runs run conclusion
  mkdir -p "$dir"
  # Newest first, as "ID conclusion" lines. Runs still in progress, such as this one, have no
  # conclusion yet.
  runs=$(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/$workflow/runs?branch=main&per_page=50" \
    --jq '.workflow_runs[] | select(.event == "schedule" or .event == "workflow_dispatch") | "\(.id) \(.conclusion)"')

  while read -r run _; do
    [[ -z "$run" || "$run" == "$GITHUB_RUN_ID" ]] && continue
    if [[ -n "$(live_artifacts "$run" '^visual-baseline$')" ]]; then
      echo "Using the baseline from run $run."
      gh run download "$run" --repo "$GITHUB_REPOSITORY" --name visual-baseline --dir "$dir"
      return
    fi
  done <<< "$runs"

  while read -r run conclusion; do
    [[ -z "$run" || "$run" == "$GITHUB_RUN_ID" || "$conclusion" != success ]] && continue
    if [[ -n "$(live_artifacts "$run" '^visual-scenes-')" ]]; then
      echo "::notice::Every baseline has expired, so the images of run $run, which passed, become the baseline."
      gh run download "$run" --repo "$GITHUB_REPOSITORY" --pattern 'visual-scenes-*' --dir "$dir"
      return
    fi
  done <<< "$runs"

  echo "::notice::No earlier run has a baseline, so this run's images become the baseline."
}

promote() {
  local run=$1 dir=$2
  [[ "$run" =~ ^[0-9]+$ ]] || die "promote_run must be a run ID, not '$run'."
  is_trusted_run "$run" || die "Run $run is not a scheduled or manually started Visual run on main."
  mkdir -p "$dir"
  gh run download "$run" --repo "$GITHUB_REPOSITORY" --pattern 'visual-scenes-*' --dir "$dir"
  local count
  count=$(find "$dir" -name manifest.json | wc -l)
  [[ "$count" -gt 0 ]] || die "Run $run has no rendered images; they may have expired."
  echo "Promoting the images of run $run from $count platforms."
}

case "${1:-}" in
  latest) latest "${2:?DIR is required}" ;;
  promote) promote "${2:?RUN is required}" "${3:?DIR is required}" ;;
  *) die "usage: $0 latest DIR | promote RUN DIR" ;;
esac
