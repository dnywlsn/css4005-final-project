#!/bin/bash
# Node failure drill: take one node out of the cluster and watch the pods move.
# usage: bash scripts/drill-node.sh <node-name>      (run on the k3s server node)
# Zone failure drill: run it for every node of one zone (kubectl get nodes -L topology.kubernetes.io/zone)
set -euo pipefail
export PATH=$PATH:/usr/local/bin
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
NODE=${1:?usage: drill-node.sh <node-name>}

echo "--- before"; kubectl -n campus get pods -o wide
kubectl cordon "$NODE"
kubectl drain "$NODE" --ignore-daemonsets --delete-emptydir-data --timeout=120s
echo "--- after drain (pods moved to the other nodes)"; kubectl -n campus get pods -o wide
echo "Check the site now. To bring the node back:  kubectl uncordon $NODE"
