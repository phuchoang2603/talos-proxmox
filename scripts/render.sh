#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/charts.sh"

out=$(realpath -m "${1:?usage: render.sh <output-dir> [repo-root]}")
cd "${2:-$(dirname "${BASH_SOURCE[0]}")/..}"
mkdir -p "$out"

render() {
  local kind=$1 chart=$2 name=$3 release=$4 namespace=$5
  shift 5
  case $kind in
    helm) helm template "$release" "$chart" --skip-tests --namespace "$namespace" --kube-version "$kube_version" "$@" >"$out/$name.yaml" ;;
    kustomize) kubectl kustomize "$chart" >"$out/$name.yaml" ;;
  esac
}

each_chart render
