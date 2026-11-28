# CI/CD GitOps Lab

작은 Next.js 앱 하나를 **코드 커밋 → 테스트 → 이미지 빌드 → 레지스트리 → 쿠버네티스 배포**까지 직접 흘려 보면서 CI/CD · Docker · Kubernetes · GitOps 흐름을 익히는 실습 레포입니다.

널리 쓰이는 오픈소스 도구로 구성했습니다.

| 역할 | 이 실습 |
|---|---|
| CI 도구 | **GitHub Actions** |
| 이미지 빌드 | **BuildKit** (docker buildx) |
| 이미지 저장소 | **GHCR** (GitHub Container Registry) |
| 배포 설정 저장소 | 이 레포의 `manifests/` (Helm values) |
| 배포 도구 | Argo CD + Argo Rollouts | **Argo CD + Argo Rollouts** |
| 클러스터 | **kind** (내 맥의 도커 위 쿠버네티스) |

## 전체 흐름

```mermaid
flowchart LR
  dev[개발자] -->|"1. PR"| gh[(GitHub 레포)]
  gh -->|"2. PR 이벤트"| ci["CI 워크플로<br/>test · build"]
  gh -->|"3. develop 에 머지"| b
  subgraph cd [CD 워크플로]
    direction TB
    b["이미지 빌드<br/>(BuildKit)"] --> p["GHCR 에 push<br/>web:커밋SHA"] --> t["values-dev.yaml 의<br/>image.tag 를 SHA 로 커밋"]
  end
  t -->|"4. Git 변경"| gh
  subgraph k8s [쿠버네티스 클러스터 - kind]
    argo[Argo CD] -->|"6. Sync"| ro["Rollout<br/>(카나리)"] --> pods[파드들]
  end
  argo -->|"5. Git 을 주기적으로 확인"| gh
  pods -->|"7. 이미지 pull"| p
```

핵심은 **CI 는 클러스터를 직접 만지지 않는다**는 점입니다. CI 는 Git 의 값(이미지 태그) 한 줄만 바꾸고, 클러스터 안의 Argo CD 가 그 변경을 보고 클러스터를 Git 상태에 맞춥니다. 이 방식을 **GitOps** 라고 합니다.

## 레포 구조

```
app/                    Next.js 앱 + Dockerfile
  Dockerfile            멀티 스테이지 빌드 (base → deps → builder → static → runner)
.github/workflows/
  ci.yml                PR 마다 테스트·빌드 (머지 게이트)
  cd.yml                이미지 빌드·push → values 태그 갱신
manifests/
  chart/                Helm 차트 (Rollout + Service)
    values.yaml         공통 기본값
    values-dev.yaml     개발 환경 (CI 가 image.tag 를 고침)
    values-prod.yaml    운영 환경 (CI 가 image.tag 를 고침)
  argocd/               Argo CD Application (어느 브랜치·values 를 어느 네임스페이스에)
cluster/kind.yaml       로컬 클러스터 정의
scripts/                설치·생성·배포 스크립트
docs/                   단계별 학습 문서
```

## 학습 순서

| 장 | 내용 | GitHub 필요 |
|---|---|---|
| [1. 큰 그림](docs/01-big-picture.md) | 용어와 전체 구조 | - |
| [2. Docker](docs/02-docker.md) | Dockerfile 한 줄씩, 레이어 캐시, 멀티 스테이지 | - |
| [3. 로컬 쿠버네티스](docs/03-kubernetes-local.md) | kind · kubectl · Helm · 카나리 배포를 손으로 | - |
| [4. GitHub Actions](docs/04-github-actions.md) | CI(PR 게이트)와 CD(빌드·태그 갱신) | ✅ |
| [5. GitOps 와 Argo CD](docs/05-gitops-argocd.md) | dev 자동 배포, prod 수동 Sync · Promote | ✅ |
| [6. 문제 해결](docs/06-troubleshooting.md) | 자주 만나는 오류와 확인 순서 | - |

1~3장은 GitHub 없이 내 맥에서만 해 볼 수 있습니다.

## 준비물

- macOS + Homebrew
- Docker 실행 환경 (OrbStack 또는 Docker Desktop) — 메모리 6GB 이상 할당 권장
- `./scripts/00-install-tools.sh` 로 kind · kubectl · helm · yq · argocd · kubectl-argo-rollouts 설치

## 빠른 시작

```bash
./scripts/00-install-tools.sh     # 도구 설치
./scripts/01-create-cluster.sh    # kind 클러스터 + Argo CD + Argo Rollouts
./scripts/02-local-deploy.sh      # 로컬에서 빌드 → 배포
kubectl argo rollouts get rollout web -n local --watch
```

다 끝나면 `./scripts/99-destroy.sh` 로 클러스터를 지웁니다.
