#!/usr/bin/env bash
set -euo pipefail
[[ $# == 1 ]] || { echo 'Usage: bash scripts/verify-network.sh LOCAL_KIND_KUBECONFIG' >&2; exit 2; }
cfg=$1
context=$(kubectl --kubeconfig "$cfg" config current-context)
server=$(kubectl --kubeconfig "$cfg" config view --minify -o jsonpath='{.clusters[0].cluster.server}')
[[ $context == kind-* && $server == https://127.0.0.1:* ]] || { echo 'Use disposable local Kind only' >&2; exit 2; }
k(){ kubectl --kubeconfig "$cfg" "$@"; }
root=$(cd "$(dirname "$0")/.." && pwd)
k -n kube-system rollout status daemonset/calico-node --timeout=180s
k apply -k "$root/k8s"
k apply -f "$root/fixtures/network-pods.yaml"
k -n policy-lab wait --for=condition=Ready pod/demo-api pod/demo-frontend pod/demo-unrelated --timeout=180s
address=$(k -n policy-lab get pod demo-api -o jsonpath='{.status.podIP}')
test "$(k -n policy-lab exec demo-frontend -- wget -qO- -T 5 "http://$address:8080/")" = synthetic-ready
if k -n policy-lab exec demo-unrelated -- wget -qO- -T 3 "http://$address:8080/"; then echo 'Unexpected unrelated traffic allowed' >&2; exit 1; fi
echo 'PASS: allowed frontend traffic and denied unrelated traffic on local Calico'
