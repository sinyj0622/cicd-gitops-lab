#!/usr/bin/env bash
# GitHub 없이 내 맥에서 CI/CD 를 손으로 한 번 해 보기
#   빌드(docker build) → "레지스트리" 대신 kind 노드에 직접 넣기 → helm 으로 배포
#
#   사용법: ./scripts/02-local-deploy.sh [태그] [helm 추가 옵션...]
#     예) ./scripts/02-local-deploy.sh v2 --set-json 'canarySteps=[{"setWeight":20},{"pause":{}}]'
set -euo pipefail
cd "$(dirname "$0")/.."

TAG="${1:-local-$(date +%H%M%S)}"
if [ $# -gt 0 ]; then shift; fi   # 나머지 인자는 helm 에 그대로 넘긴다

echo "▶ 1) 이미지 빌드: web:${TAG}"
docker build -t "web:${TAG}" --build-arg APP_VERSION="${TAG}" app

echo "▶ 2) kind 노드에 이미지 넣기 (원래는 레지스트리 push → 노드가 pull)"
kind load docker-image "web:${TAG}" --name lab

echo "▶ 3) helm 으로 배포 (원래는 values 의 tag 를 커밋 → Argo CD 가 반영)"
helm upgrade --install web manifests/chart \
  --namespace local --create-namespace \
  --set image.tag="${TAG}" \
  "$@"

echo
echo "✅ 배포 요청 완료. 진행 상황:"
echo "   kubectl argo rollouts get rollout web -n local --watch"
