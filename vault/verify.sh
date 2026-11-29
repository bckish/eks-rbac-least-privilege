#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
export LAB_ROOT_TOKEN=$(openssl rand -hex 24)
project="vault-lab-$(date +%s)-$$"
d(){ docker compose --project-name "$project" "$@"; }
trap 'd down -v >/dev/null 2>&1 || true; unset LAB_ROOT_TOKEN' EXIT
d up -d
admin(){ d exec -T -e VAULT_TOKEN="$LAB_ROOT_TOKEN" vault vault "$@"; }
for _ in $(seq 1 60); do if admin status >/dev/null 2>&1; then break; fi; sleep 1; done
admin status >/dev/null
admin policy write checkout-reader - < checkout-reader.hcl >/dev/null
admin kv put -mount=secret checkout value=synthetic-v1 >/dev/null
admin kv put -mount=secret inventory value=synthetic-inventory >/dev/null
reader=$(admin token create -policy=checkout-reader -no-default-policy -ttl=10m -field=token)
read_as(){ d exec -T -e VAULT_TOKEN="$reader" vault vault "$@"; }
denied(){ local result; if result=$(read_as "$@" 2>&1); then echo 'Unexpected policy grant' >&2; return 1; fi; [[ $result == *403* ]] || { echo 'Expected HTTP 403 authorization denial' >&2; return 1; }; }
test "$(read_as kv get -mount=secret -field=value checkout)" = synthetic-v1
denied kv get -mount=secret inventory
denied kv put -mount=secret checkout value=unauthorized
admin kv put -mount=secret checkout value=synthetic-v2 >/dev/null
test "$(read_as kv get -mount=secret -field=value checkout)" = synthetic-v2
admin token revoke "$reader" >/dev/null
denied kv get -mount=secret checkout
echo 'PASS: scoped read, denied unrelated read/write, rotating value and revoked token checked'
