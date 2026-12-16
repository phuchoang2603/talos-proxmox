#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
source scripts/charts.sh

tofu fmt -check -recursive terraform
for root in terraform/foundation terraform/cluster terraform/platform; do
  tofu -chdir="$root" init -backend=false -input=false -lockfile=readonly >/dev/null
  tofu -chdir="$root" validate
done

helm_lint() {
  local kind=$1 chart=$2 namespace=$5
  [ "$kind" = helm ] || return 0
  shift 5
  local args=() arg
  for arg in "$@"; do
    [ "$arg" = --skip-crds ] || args+=("$arg")
  done
  helm lint --quiet --kube-version "$kube_version" --namespace "$namespace" "$chart" "${args[@]}"
}
each_chart helm_lint

rendered=$(mktemp -d)
trap 'rm -rf "$rendered"' EXIT
scripts/render.sh "$rendered"
conftest test --policy policy "$rendered"/*.yaml
conftest test --combine --policy policy/postgres --namespace postgres "$rendered"/components-*-dev.yaml apps/postgres-backups.yaml
