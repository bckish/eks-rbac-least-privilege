#!/usr/bin/env bash
set -euo pipefail
[[ $# == 1 ]] || { echo 'Usage: verify-kubernetes.sh LOCAL_KIND_KUBECONFIG' >&2; exit 2; }
cfg=$1
root=$(cd "$(dirname "$0")" && pwd)
k(){ kubectl --kubeconfig "$cfg" "$@"; }
context=$(k config current-context)
server=$(k config view --minify -o jsonpath='{.clusters[0].cluster.server}')
[[ $context == kind-* && $server == https://127.0.0.1:* ]] || { echo 'Disposable local Kind only' >&2; exit 2; }
ns="vault-id-$(date +%s)-$$"
other="$ns-other"
binding="$ns-reviewer"
for target in "$ns" "$other"; do if k get namespace "$target" >/dev/null 2>&1; then exit 2; fi; done
if k get clusterrolebinding "$binding" >/dev/null 2>&1; then exit 2; fi
cleanup(){ k delete clusterrolebinding "$binding" --ignore-not-found >/dev/null 2>&1 || true; k delete namespace "$ns" "$other" --ignore-not-found --wait=false >/dev/null 2>&1 || true; }
trap cleanup EXIT
k create namespace "$ns"
k create namespace "$other"
k -n "$ns" create serviceaccount vault-reviewer
k create clusterrolebinding "$binding" --clusterrole=system:auth-delegator --serviceaccount="$ns:vault-reviewer"
openssl rand -hex 24 | tr -d '\n' | k -n "$ns" create secret generic vault-root --from-file=token=/dev/stdin
k -n "$ns" apply -f - <<'YAML'
apiVersion: v1
kind: Pod
metadata: {name: vault, labels: {app: vault}}
spec:
  serviceAccountName: vault-reviewer
  containers:
    - name: vault
      image: hashicorp/vault:2.2.2
      args: [server, -dev, -dev-listen-address=0.0.0.0:8200]
      env:
        - {name: VAULT_ADDR, value: 'http://127.0.0.1:8200'}
        - name: VAULT_DEV_ROOT_TOKEN_ID
          valueFrom: {secretKeyRef: {name: vault-root, key: token}}
      ports: [{name: http, containerPort: 8200}]
      readinessProbe: {httpGet: {path: /v1/sys/health, port: http}}
      securityContext: {capabilities: {add: [IPC_LOCK]}}
---
apiVersion: v1
kind: Service
metadata: {name: vault}
spec:
  type: ClusterIP
  selector: {app: vault}
  ports: [{port: 8200, targetPort: http}]
YAML
k -n "$ns" wait --for=condition=Ready pod/vault --timeout=180s
admin(){ k -n "$ns" exec -i vault -- sh -c 'VAULT_TOKEN="$VAULT_DEV_ROOT_TOKEN_ID" vault "$@"' sh "$@"; }
admin auth enable kubernetes >/dev/null
admin write auth/kubernetes/config kubernetes_host=https://kubernetes.default.svc:443 >/dev/null
admin policy write checkout-reader - < "$root/checkout-reader.hcl" >/dev/null
admin kv put -mount=secret checkout value=synthetic-workload >/dev/null
admin kv put -mount=secret inventory value=synthetic-other >/dev/null
admin write auth/kubernetes/role/checkout bound_service_account_names=checkout bound_service_account_namespaces="$ns" audience=vault-lab token_policies=checkout-reader token_no_default_policy=true token_ttl=5m token_max_ttl=10m >/dev/null
create_probe(){
  local target=$1 account=$2 name=$3 audience=${4:-vault-lab}
  if ! k -n "$target" get serviceaccount "$account" >/dev/null 2>&1; then k -n "$target" create serviceaccount "$account"; fi
  k -n "$target" apply -f - <<YAML
apiVersion: v1
kind: Pod
metadata: {name: $name}
spec:
  serviceAccountName: $account
  automountServiceAccountToken: false
  securityContext: {runAsNonRoot: true, runAsUser: 10001, seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: probe
      image: python:3.13-alpine
      command: [sleep, '600']
      env: [{name: VAULT_URL, value: 'http://vault.$ns.svc.cluster.local:8200'}]
      securityContext: {allowPrivilegeEscalation: false, readOnlyRootFilesystem: true, capabilities: {drop: [ALL]}}
      volumeMounts: [{name: token, mountPath: /var/run/lab-identity, readOnly: true}]
  volumes:
    - name: token
      projected:
        sources:
          - serviceAccountToken: {path: token, expirationSeconds: 600, audience: $audience}
YAML
  k -n "$target" wait --for=condition=Ready "pod/$name" --timeout=120s
}
create_probe "$ns" checkout allowed
create_probe "$ns" inventory unrelated
create_probe "$other" checkout wrong-namespace
create_probe "$ns" checkout wrong-audience other-lab
probe(){ k -n "$1" exec -i "$2" -- python - "$3" < "$root/kubernetes-probe.py"; }
probe "$ns" allowed allowed
probe "$ns" unrelated denied
probe "$other" wrong-namespace denied
probe "$ns" wrong-audience denied
test "$(admin kv get -mount=secret -field=value checkout)" = synthetic-workload
echo 'PASS: Vault Kubernetes TokenReview, audience-scoped projected identity and namespace-bound policy verified'
