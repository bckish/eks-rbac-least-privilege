# Kubernetes Least-Privilege and Zero-Trust Foundation

Independent local policy lab for a namespace-scoped service account. The account can read workload metadata and scale only the named `demo-api` deployment. It cannot create pods, patch deployment templates, read Secrets, scale unrelated deployments or read pods in another namespace. No cloud IAM or EKS access is provisioned.

The namespace enforces Kubernetes Restricted Pod Security, and NetworkPolicy manifests declare deny-by-default ingress and egress with an explicit frontend-to-API TCP path. DNS and other dependencies intentionally require their own documented allowances.

## Run on a disposable local cluster

```bash
kind create cluster --name policy-lab --image kindest/node:v1.34.3 --kubeconfig ./policy-lab.kubeconfig
kubectl --kubeconfig ./policy-lab.kubeconfig apply -k k8s
bash scripts/check.sh ./policy-lab.kubeconfig
kind delete cluster --name policy-lab --kubeconfig ./policy-lab.kubeconfig
```

Verified 26 November 2026: real `kubectl auth can-i` checks granted only expected namespace and named scaling permissions; all five denial checks passed. Server dry-run accepted a compliant pod and refused a noncompliant pod under Restricted admission. All three NetworkPolicy resources were admitted.

## Test actual network enforcement

Create a separate local cluster with the default CNI disabled, install the pinned Calico manifest, then run the traffic test:

```bash
kind create cluster --name policy-calico --image kindest/node:v1.36.1 --config fixtures/kind-calico.yaml --kubeconfig ./policy-calico.kubeconfig
kubectl --kubeconfig ./policy-calico.kubeconfig apply -f https://raw.githubusercontent.com/projectcalico/calico/v3.33.1/manifests/calico.yaml
bash scripts/verify-network.sh ./policy-calico.kubeconfig
bash scripts/check.sh ./policy-calico.kubeconfig
kind delete cluster --name policy-calico --kubeconfig ./policy-calico.kubeconfig
```

Verified 29 November 2026: Calico v3.33.1 on local Kind v1.36.1 allowed a real frontend-to-API HTTP request and denied the same request from an unrelated pod. RBAC and Restricted admission also passed again. Production IAM, policy exceptions and production networking remain follow-up tasks.
