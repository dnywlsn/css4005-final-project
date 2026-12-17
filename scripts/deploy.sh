#!/bin/bash
# Deploys the app to the k3s cluster.
# It runs ON the k3s server node. CI starts it with SSM Run Command (the k3s API is never open).
# usage: bash scripts/deploy.sh <image-tag>        (the tag is the git SHA)
set -euo pipefail
export PATH=$PATH:/snap/bin:/usr/local/bin
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml

# normal settings written at boot by Terraform (no secrets in this file)
. /etc/campus-deploy.env
TAG=${1:?usage: deploy.sh <image-tag>}
IMAGE=$ECR_REPO:$TAG
cd "$(dirname "$0")/.."

export APP_NAME APP_OWNER TAG IMAGE BUCKET REGION DB_HOST PASSWORD_MIN_LENGTH PASSWORD_REQUIRE_SYMBOL HPA_CPU_TARGET
# only these variables are replaced, everything else stays as it is
VARS='$APP_NAME $APP_OWNER $TAG $IMAGE $BUCKET $REGION $DB_HOST $PASSWORD_MIN_LENGTH $PASSWORD_REQUIRE_SYMBOL $HPA_CPU_TARGET'

echo "== deploy $IMAGE =="
kubectl apply -f k8s/namespace.yaml

# 1. login secret for ECR (renewed every 6 hours by cron)
/usr/local/bin/refresh-ecr-secret.sh

# 2. app secrets: read from SSM Parameter Store with the instance role, never from git
DB_PW=$(aws ssm get-parameter --region "$REGION" --name "/$PREFIX/db/app_rw_password" --with-decryption --query Parameter.Value --output text)
SECRET_KEY=$(aws ssm get-parameter --region "$REGION" --name "/$PREFIX/app/secret_key" --with-decryption --query Parameter.Value --output text)
kubectl -n campus create secret generic app-secrets \
  --from-literal=db_password="$DB_PW" --from-literal=secret_key="$SECRET_KEY" \
  --dry-run=client -o yaml | kubectl apply -f -
unset DB_PW SECRET_KEY

# 3. the app
envsubst "$VARS" < k8s/configmap.yaml | kubectl apply -f -
envsubst "$VARS" < k8s/deployment.yaml | kubectl apply -f -
kubectl apply -f k8s/service.yaml -f k8s/ingress.yaml -f k8s/pdb.yaml
envsubst "$VARS" < k8s/hpa.yaml | kubectl apply -f -

# 4. scheduled actions only for the variant traffic_pattern = scheduled-peaks
if [ "$TRAFFIC_PATTERN" = "scheduled-peaks" ]; then
  kubectl apply -f k8s/scheduled-peaks.yaml
fi

# 5. Prometheus and Grafana (admin password is generated once and kept only in the cluster)
if ! kubectl -n campus get secret grafana-admin >/dev/null 2>&1; then
  kubectl -n campus create secret generic grafana-admin --from-literal=password="$(openssl rand -base64 18 | tr -d '/+=')"
fi
kubectl -n campus create configmap grafana-datasources --from-file=prometheus.yml=deploy/local/grafana/provisioning/datasources/prometheus.yml --dry-run=client -o yaml | kubectl apply -f -
kubectl -n campus create configmap grafana-dashboard-provider --from-file=campus.yml=deploy/local/grafana/provisioning/dashboards/campus.yml --dry-run=client -o yaml | kubectl apply -f -
kubectl -n campus create configmap grafana-dashboards --from-file=campus-app.json=deploy/local/grafana/dashboards/campus-app.json --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -f k8s/monitoring/

# 6. wait for the rollout. If the new pods do not become ready (readiness probe /readyz),
#    the deploy fails and rolls back to the previous version.
if ! kubectl -n campus rollout status deploy/campus-app --timeout=240s; then
  echo "ROLLOUT FAILED -> rollback"
  kubectl -n campus rollout undo deploy/campus-app
  kubectl -n campus rollout status deploy/campus-app --timeout=240s || true
  exit 1
fi

kubectl -n campus get pods -o wide
kubectl -n campus get hpa
echo "== deploy ok =="
