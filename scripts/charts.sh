kube_version=1.37.3
clusters=(dev prod)

each_chart() {
  local callback=$1 cluster chart overlay overlays work app src
  local -A referenced=()
  work=$(mktemp -d)

  for cluster in "${clusters[@]}"; do
    for chart in apps/argocd/*/; do
      "$callback" helm "$chart" "argocd-$(basename "$chart")-$cluster" "argocd-$(basename "$chart")-$cluster" render --set cluster="$cluster"
    done

    helm template platform apps/argocd/platform --namespace argo-cd --kube-version "$kube_version" --set cluster="$cluster" |
      yq -o=json -I=0 'select(.kind == "Application") | {"name": .metadata.name, "namespace": .spec.destination.namespace, "sources": (.spec.sources // [.spec.source])}' >"$work/apps"

    while IFS= read -r app; do
      local name namespace count index suffix
      name=$(jq -r .name <<<"$app")
      namespace=$(jq -r .namespace <<<"$app")
      count=$(jq '.sources | length' <<<"$app")
      for ((index = 0; index < count; index++)); do
        src=$(jq -c ".sources[$index]" <<<"$app")
        chart="$(jq -r .path <<<"$src")/"
        referenced[$chart]=1
        suffix=""
        ((index == 0)) || suffix="-$index"
        source_args "$src" "$chart" "$work" "$name$suffix" "$callback" "components-$name-$cluster$suffix" "$name" "$namespace"
      done
    done <"$work/apps"
  done

  for chart in apps/components/*/; do
    [ -f "${chart}Chart.yaml" ] && [ -z "${referenced[$chart]:-}" ] || continue
    overlays=("${chart}"environments/*/values.yaml)
    if [ ! -f "${overlays[0]}" ]; then
      "$callback" helm "$chart" "components-$(basename "$chart")" "components-$(basename "$chart")" render
      continue
    fi
    for overlay in "${overlays[@]}"; do
      "$callback" helm "$chart" "components-$(basename "$chart")-$(basename "$(dirname "$overlay")")" "components-$(basename "$chart")-$(basename "$(dirname "$overlay")")" render --values "$overlay"
    done
  done

  rm -rf "$work"
}

source_args() {
  local src=$1 chart=$2 work=$3 values_name=$4 callback=$5 name=$6 app=$7 namespace=$8
  local args=() file ignore_missing release object parameter

  if [ ! -f "${chart}Chart.yaml" ]; then
    "$callback" kustomize "$chart" "$name" "$app" "$namespace"
    return
  fi

  ignore_missing=$(jq -r '.helm.ignoreMissingValueFiles // false' <<<"$src")
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    if [ -f "$chart$file" ]; then
      args+=(--values "$chart$file")
    elif [ "$ignore_missing" != true ]; then
      echo "$app: values file $chart$file is missing" >&2
      return 1
    fi
  done < <(jq -r '.helm.valueFiles[]?' <<<"$src")

  object=$(jq -c '.helm.valuesObject // empty' <<<"$src")
  if [ -n "$object" ]; then
    printf '%s\n' "$object" >"$work/$values_name.yaml"
    args+=(--values "$work/$values_name.yaml")
  fi

  while IFS= read -r parameter; do
    [ -n "$parameter" ] || continue
    args+=(--set "$parameter")
  done < <(jq -r '.helm.parameters[]? | "\(.name)=\(.value)"' <<<"$src")

  [ "$(jq -r '.helm.skipCrds // false' <<<"$src")" != true ] || args+=(--skip-crds)

  release=$(jq -r ".helm.releaseName // \"$app\"" <<<"$src")
  "$callback" helm "$chart" "$name" "$release" "$namespace" "${args[@]}"
}
