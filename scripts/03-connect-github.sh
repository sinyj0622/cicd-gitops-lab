#!/usr/bin/env bash
# 클러스터의 Argo CD 를 내 GitHub 레포에 연결
#   필요: GITHUB_USER, GITHUB_TOKEN (classic PAT, 권한 repo + read:packages)
set -euo pipefail
cd "$(dirname "$0")/.."

: "${GITHUB_USER:?GITHUB_USER 를 설정하세요}"
: "${GITHUB_TOKEN:?GITHUB_TOKEN 을 설정하세요 (classic PAT: repo, read:packages)}"
OWNER="$(echo "$GITHUB_USER" | tr '[:upper:]' '[:lower:]')"
REPO_URL="https://github.com/${GITHUB_USER}/cicd-gitops-lab.git"

echo "▶ 1) Argo CD 가 비공개 레포를 읽을 수 있게 자격증명 등록"
kubectl -n argocd apply -f - <<YAML
apiVersion: v1
kind: Secret
metadata:
  name: repo-cicd-gitops-lab
  labels:
    argocd.argoproj.io/secret-type: repository
stringData:
  type: git
  url: ${REPO_URL}
  username: ${GITHUB_USER}
  password: ${GITHUB_TOKEN}
YAML

echo "▶ 2) 노드가 비공개 GHCR 이미지를 받을 수 있게 pull secret 생성 (dev, prod)"
for ns in dev prod; do
  kubectl create namespace "$ns" --dry-run=client -o yaml | kubectl apply -f -
  kubectl -n "$ns" create secret docker-registry ghcr-pull \
    --docker-server=ghcr.io --docker-username="$GITHUB_USER" --docker-password="$GITHUB_TOKEN" \
    --dry-run=client -o yaml | kubectl apply -f -
done

echo "▶ 3) Application 등록 (OWNER → ${GITHUB_USER})"
for f in manifests/argocd/*.yaml; do
  sed "s#OWNER#${GITHUB_USER}#g" "$f" | kubectl apply -f -
done

echo
echo "✅ 연결 완료. 레포의 values-*.yaml 에 OWNER 가 남아 있으면 ${OWNER} 로 바꿔 커밋하세요:"
echo "   sed -i '' 's#ghcr.io/OWNER/#ghcr.io/${OWNER}/#' manifests/chart/values-*.yaml"
