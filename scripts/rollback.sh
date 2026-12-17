#!/bin/bash
# Goes back to the previous version of the app (run on the k3s server node).
set -euo pipefail
export PATH=$PATH:/snap/bin:/usr/local/bin
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
kubectl -n campus rollout history deploy/campus-app
kubectl -n campus rollout undo deploy/campus-app
kubectl -n campus rollout status deploy/campus-app --timeout=240s
kubectl -n campus get deploy campus-app -o jsonpath='{.spec.template.spec.containers[0].image}{"\n"}'
