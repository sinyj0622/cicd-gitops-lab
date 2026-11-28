#!/usr/bin/env bash
# 실습 클러스터 삭제 (도커 컨테이너만 지워진다. Git 과 GHCR 은 그대로)
set -euo pipefail
kind delete cluster --name lab
