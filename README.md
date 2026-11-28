# CI/CD GitOps Lab

[![ci](https://github.com/sinyj0622/cicd-gitops-lab/actions/workflows/ci.yml/badge.svg?event=pull_request)](https://github.com/sinyj0622/cicd-gitops-lab/actions/workflows/ci.yml)
[![cd](https://github.com/sinyj0622/cicd-gitops-lab/actions/workflows/cd.yml/badge.svg?branch=develop)](https://github.com/sinyj0622/cicd-gitops-lab/actions/workflows/cd.yml)

GitHub Actions → GHCR → Argo CD → Argo Rollouts 로 구성한 **GitOps 카나리 배포 파이프라인**을 로컬 쿠버네티스(kind)에 직접 구축하고, PR 부터 운영 배포와 롤백까지 끝까지 돌려 본 레포입니다.

## 만든 이유

Docker 이미지와 Kubernetes 위에서 배포되고 운영되는 서비스를 개발하면서, "머지하면 배포된다" 뒤에서 실제로 무슨 일이 일어나는지 직접 만들어 보며 이해하고 싶었습니다.

그래서 파이프라인을 처음부터 구성하고, 각 단계를 손으로 끊어서 확인하는 것을 목표로 잡았습니다.

- 이미지는 어떻게 만들어지고 어디에 저장되는가
- CI 는 클러스터 권한 없이 어떻게 배포를 일으키는가
- dev 자동 배포와 prod 수동 승인은 어떤 설정 차이로 갈리는가
- 카나리 도중 문제가 생기면 어떻게 멈추고 되돌리는가

## 핵심 요약

- PR → CI → 이미지 빌드와 GHCR push → 태그 커밋 → Argo CD Sync → 카나리까지 파이프라인 전 구간을 직접 구축하고, 운영 배포와 롤백까지 실행했습니다.
- 배포와 롤백이 모두 Git 커밋 한 줄로 끝나고 이력이 Git 에 남는 GitOps 구조를 체감했습니다. ([회고](#회고))
- 실습 중 만난 문제 7건을 원인과 해결로 기록했습니다. 설치 용량 제한, YAML 태그의 숫자 변환 등입니다. ([트러블슈팅 기록](#트러블슈팅-기록))

## 한눈에 보기

```mermaid
flowchart LR
  dev[개발자] -->|"1. PR"| gh[(GitHub 레포)]
  gh -->|"2. PR 이벤트"| ci["CI 워크플로<br/>test, build"]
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

CI 는 클러스터에 접근하지 않습니다. Git 의 이미지 태그 한 줄만 바꾸고, 클러스터 안의 Argo CD 가 그 변경을 읽어 클러스터를 Git 상태에 맞춥니다(pull 방식 GitOps).

## 기술 스택

| 영역 | 사용 기술 |
|---|---|
| 앱 | Next.js 16 (standalone 출력), React 19, Node.js 22, pnpm |
| 컨테이너 | Docker 멀티 스테이지 빌드, BuildKit(buildx), QEMU 멀티 아키텍처(amd64, arm64) |
| CI/CD | GitHub Actions, GHCR(GitHub Container Registry), yq |
| 배포 | Helm, Argo CD v3.6, Argo Rollouts v1.10 (카나리) |
| 클러스터 | kind (Kubernetes v1.37, control-plane 1 + worker 1) |

## 구현 포인트

| 구분 | 구현 | 파일 |
|---|---|---|
| 머지 게이트 | PR 마다 test와 build 를 병렬 실행, 같은 PR 의 이전 실행은 `concurrency` 로 취소 | `.github/workflows/ci.yml` |
| 이미지 | 멀티 스테이지 빌드, 비 root 실행, 커밋마다 바뀌는 `ARG` 를 마지막 레이어에 둬서 캐시 보존 | `app/Dockerfile` |
| 빌드 | amd64, arm64 동시 빌드, 레지스트리 캐시(`:buildcache`, `mode=max`), 태그 3종(SHA, 브랜치, latest) | `cd.yml` build |
| GitOps 반영 | 봇이 `values-{env}.yaml` 의 `image.tag` 만 수정해 커밋. 동시 배포는 `concurrency` 로 직렬화, push 충돌 시 3회 재시도 | `cd.yml` deploy |
| 환경 분리 | 같은 Helm 차트에 values 만 교체. dev = 자동 Sync와 빠른 카나리, prod = 수동 Sync와 20% 무기한 일시정지 | `manifests/` |
| 롤백 | 배포 커밋을 `git revert` → Sync. 이전 ReplicaSet 을 재사용해 새 빌드 없이 복구 | `values-prod.yaml` |

## 직접 돌려 본 결과

2026-11-28, Apple Silicon 맥(OrbStack) + GitHub 호스팅 러너에서 측정했습니다.

| 단계 | 결과 |
|---|---|
| 로컬 `docker build` | 40초, 최종 이미지 425MB |
| CI (PR) | test 14~22초, build 23~30초 |
| CD (develop 머지) | test 19초 → 이미지 빌드와 push 3분 38초(amd64+arm64, 첫 빌드) → 태그 커밋 6초 |
| dev 자동 배포 | CD 종료 후 Refresh → 약 90초 만에 카나리(34% → 5초 → 100%) 완료, 파드 3개 교체 |
| 파드 장애 | 파드를 직접 삭제 → Rollout 이 즉시 새 파드를 생성해 5개 유지 |
| 잘못된 태그 배포 | `ImagePullBackOff` 발생, Ready 가 아닌 파드는 Service 에서 빠져 응답 중단 없음 |
| prod 배포 | 수동 Sync → 5개 중 1개만 교체 후 일시정지(20%) → Promote-Full 로 나머지 4개 교체 |
| prod 롤백 | 배포 커밋 `git revert` → Sync → 20% 일시정지 → Promote 로 완료. 새 이미지 빌드 없음 |

prod 롤백 때 Rollout 이벤트입니다.

```
Rollout updated to revision 3                    ← revert 후 Sync
Scaled up ReplicaSet web-6b9544c9f6 from 0 to 1   ← 이전 버전 ReplicaSet 재사용
Scaled down ReplicaSet web-cd8c9c5f6 from 5 to 4
Rollout step 1/4 completed (setWeight: 20)
Rollout is paused (CanaryPauseStep)              ← 사람 확인 대기
Rollout is resumed                               ← Promote
Scaled up ReplicaSet web-6b9544c9f6 from 1 to 4
```

## 트러블슈팅 기록

| 증상 | 원인 | 해결 |
|---|---|---|
| Argo Rollouts 설치 중 `metadata.annotations: Too long: may not be more than 262144 bytes` | 일반 `kubectl apply` 는 적용 내용 전체를 annotation 에 저장하는데, Rollout CRD 가 256KB 를 넘음 | `kubectl apply --server-side` 로 변경 |
| 이미지 태그 `71960e1` 이 숫자로 해석될 위험 | YAML 에서 `71960e1` 은 지수 표기 숫자(719600)로 읽힘 | `yq` 의 `strenv()` 가 값을 문자열로 기록(`tag: "71960e1"`)해 숫자 변환을 막음 |
| `.github/workflows/` 가 포함된 push 거절 | `gh` 로그인 토큰에 `workflow` 스코프가 없음 | `gh auth refresh -s workflow` |
| 레포를 새로 만든 뒤 CD 의 이미지 push 가 `permission_denied: read_package` → `write_package` 로 실패 | GHCR 패키지는 레포와 별개로 남고, 처음 만든(삭제된) 레포에 연결돼 있었음 | 패키지 설정 → Manage Actions access 에 새 레포 추가, 권한을 Write 로 변경 |
| 브랜치 보호 API 403 | GitHub Free 의 비공개 레포는 브랜치 보호 미지원 | 공개 레포로 전환 후 적용 예정 |
| 롤백인데 이전 버전에 `canary` 라벨 | Rollouts 에서 canary 는 "새 버전"이 아니라 "이번에 바꿔 끼우는 목표 버전" | 롤백도 카나리 단계를 거침을 확인. 즉시 롤백이 필요하면 Promote-Full 또는 `rollbackWindow` 설정 |
| Git 변경 후 Argo CD 반영까지 2~3분 지연 | 기본 비교 주기 `timeout.reconciliation` 2분 + jitter 최대 1분 | 수동 Refresh. 실서비스라면 Git webhook 으로 즉시 반영 |

## 회고

직접 만들어 보니 Docker 와 Kubernetes, GitOps 를 왜 쓰는지 체감할 수 있었습니다.

- **배포 단위가 바뀌지 않는 이미지라서 재현이 됩니다.** 로컬 Node 는 v24 였지만 컨테이너 안 앱은 이미지에 든 v22 로 똑같이 돌았습니다. 환경 차이로 인한 "여기선 되는데" 문제가 구조적으로 사라집니다.
- **배포와 롤백이 Git 커밋 한 줄입니다.** 배포는 `image.tag` 를 바꾸는 커밋이고, 롤백은 그 커밋의 `revert` 였습니다. 서버에 접속할 일이 없고, 누가 언제 무엇을 배포하고 롤백했는지 Git 히스토리에 그대로 남습니다.
- **원하는 상태를 선언하면 클러스터가 맞춥니다.** 파드를 지우면 Rollout 이 곧바로 새 파드를 띄워 개수를 맞췄습니다. 사람이 장애를 감지해 재기동하던 일을 시스템이 대신합니다.
- **카나리가 장애 범위를 제한합니다.** 잘못된 태그를 배포해도 준비되지 않은 파드에는 트래픽이 가지 않았고, prod 는 20% 에서 멈춰 사람이 확인한 뒤에만 진행됐습니다.

다음에는 공개 레포 전환 후 브랜치 보호와 CODEOWNERS 로 `manifests/` 변경에 승인 절차를 넣어 볼 계획입니다.

## 빠른 시작

준비물: macOS + Homebrew, Docker 실행 환경(OrbStack 또는 Docker Desktop, 메모리 6GB 이상 권장)

```bash
./scripts/00-install-tools.sh     # kind, kubectl, helm, yq, argocd, kubectl-argo-rollouts 설치
./scripts/01-create-cluster.sh    # kind 클러스터 + Argo CD + Argo Rollouts
./scripts/02-local-deploy.sh v1   # 로컬에서 빌드 → 배포
kubectl argo rollouts get rollout web -n local --watch
```

다 끝나면 `./scripts/99-destroy.sh` 로 클러스터를 지웁니다.

## 레포 구조

```
app/                    Next.js 앱 + Dockerfile
  Dockerfile            멀티 스테이지 빌드 (base → deps → builder → static → runner)
.github/workflows/
  ci.yml                PR 마다 테스트와 빌드 (머지 게이트)
  cd.yml                이미지 빌드와 push → values 태그 갱신
manifests/
  chart/                Helm 차트 (Rollout + Service)
    values.yaml         공통 기본값
    values-dev.yaml     개발 환경 (CD 가 image.tag 를 고침)
    values-prod.yaml    운영 환경 (CD 가 image.tag 를 고침)
  argocd/               Argo CD Application (어느 브랜치와 values 를 어느 네임스페이스에)
cluster/kind.yaml       로컬 클러스터 정의
scripts/                설치, 생성, 배포 스크립트
docs/                   단계별 학습 문서
```

## 학습 문서

| 장 | 내용 | GitHub 필요 |
|---|---|---|
| [1. 큰 그림](docs/01-big-picture.md) | 용어와 전체 구조 | - |
| [2. Docker](docs/02-docker.md) | Dockerfile 한 줄씩, 레이어 캐시, 멀티 스테이지 | - |
| [3. 로컬 쿠버네티스](docs/03-kubernetes-local.md) | kind, kubectl, Helm, 카나리 배포를 손으로 | - |
| [4. GitHub Actions](docs/04-github-actions.md) | CI(PR 게이트)와 CD(빌드와 태그 갱신) | ✅ |
| [5. GitOps 와 Argo CD](docs/05-gitops-argocd.md) | dev 자동 배포, prod 수동 Sync와 Promote, 롤백 | ✅ |
| [6. 문제 해결](docs/06-troubleshooting.md) | 자주 만나는 오류와 확인 순서 | - |
