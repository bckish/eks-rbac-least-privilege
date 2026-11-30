"""Read only synthetic Vault fixtures using the pod's projected service-account token."""
import json
import os
from pathlib import Path
import sys
from urllib import error, request


def call(path, body=None, token=None, expected=200):
    headers = {"Content-Type": "application/json"}
    if token:
        headers["X-Vault-Token"] = token
    req = request.Request(os.environ["VAULT_URL"] + "/v1/" + path,
                          data=json.dumps(body).encode() if body is not None else None, headers=headers)
    try:
        with request.urlopen(req, timeout=10) as response:
            assert response.status == expected
            return json.load(response)
    except error.HTTPError as exc:
        assert exc.code == expected, f"expected status {expected}, got {exc.code}"
        exc.close()
        return None


identity = Path("/var/run/lab-identity/token").read_text()
if sys.argv[1] == "denied":
    call("auth/kubernetes/login", {"role": "checkout", "jwt": identity}, expected=403)
    print("PASS: unrelated identity or audience denied")
else:
    value = call("auth/kubernetes/login", {"role": "checkout", "jwt": identity})["auth"]
    assert value["policies"] == ["checkout-reader"]
    assert 0 < value["lease_duration"] <= 300
    token = value["client_token"]
    assert call("secret/data/checkout", token=token)["data"]["data"]["value"] == "synthetic-workload"
    call("secret/data/inventory", token=token, expected=403)
    call("secret/data/checkout", {"data": {"value": "not-allowed"}}, token=token, expected=403)
    print("PASS: projected identity authenticated, scoped read allowed, unrelated read and write denied")
