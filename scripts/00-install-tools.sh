#!/usr/bin/env bash
# 실습에 필요한 CLI 도구 설치 (macOS + Homebrew)
set -euo pipefail

brew install kind kubectl helm yq argocd argoproj/tap/kubectl-argo-rollouts

if ! command -v docker >/dev/null; then
  echo
  echo "⚠️  docker 가 없습니다. 둘 중 하나를 설치하고 실행해 두세요."
  echo "   - OrbStack (가벼움):  brew install --cask orbstack"
  echo "   - Docker Desktop:    brew install --cask docker"
fi
