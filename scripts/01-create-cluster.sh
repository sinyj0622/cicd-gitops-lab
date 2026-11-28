#!/usr/bin/env bash
# kind 클러스터 생성 + Argo CD · Argo Rollouts 설치
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/versions.env

kind get clusters | grep -qx lab || kind create cluster --config cluster/kind.yaml
kubectl config use-context kind-lab

echo "▶ Argo Rollouts ${ROLLOUTS_VERSION}"
kubectl create namespace argo-rollouts --dry-run=client -o yaml | kubectl apply -f -
# CRD 가 커서(256KB 초과) 일반 apply 는 거절된다 → server-side apply
kubectl apply -n argo-rollouts --server-side --force-conflicts \
  -f "https://github.com/argoproj/argo-rollouts/releases/download/${ROLLOUTS_VERSION}/install.yaml"

echo "▶ Argo CD ${ARGOCD_VERSION}"
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
# CRD 가 커서 server-side apply 가 필요하다
kubectl apply -n argocd --server-side --force-conflicts \
  -f "https://raw.githubusercontent.com/argoproj/argo-cd/${ARGOCD_VERSION}/manifests/install.yaml"

echo "▶ 준비될 때까지 대기"
kubectl -n argo-rollouts rollout status deploy/argo-rollouts --timeout=180s
kubectl -n argocd rollout status deploy/argocd-server --timeout=300s

echo
echo "✅ 클러스터 준비 완료"
echo "Argo CD 초기 비밀번호 (admin):"
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo
