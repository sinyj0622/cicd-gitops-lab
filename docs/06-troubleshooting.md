# 6. 문제 해결

자주 만나는 오류를 **증상 → 확인 → 원인별 해결** 순서로 정리했습니다.

## 6-0. 기본 확인 순서

쿠버네티스에서 뭔가 안 되면 거의 항상 이 순서입니다.

```bash
kubectl get pods -n <ns>                                   # 1. 상태 (STATUS, READY, RESTARTS)
kubectl describe pod <파드> -n <ns> | tail -n 30            # 2. 맨 아래 Events
kubectl logs <파드> -n <ns> --previous                      # 3. 죽기 전 로그 (재시작됐다면)
kubectl get events -n <ns> --sort-by=.lastTimestamp | tail  # 4. 네임스페이스 전체 사건
kubectl argo rollouts get rollout web -n <ns>              # 5. 카나리가 어디서 멈췄나
```

그리고 **지금 어느 클러스터를 보고 있는지** 부터 확인합니다: `kubectl config current-context`

---

## 파드

### ImagePullBackOff / ErrImagePull

노드가 이미지를 받지 못했습니다. `describe pod` 의 Events 메시지로 원인을 가립니다.

| Events 메시지 | 원인 | 해결 |
|---|---|---|
| `not found` / `manifest unknown` | 그런 **태그가 없음** | values 의 tag 가 `local` 그대로인지(CD 가 아직 안 돎), CD 의 build 잡이 실패했는지 확인 |
| `401 Unauthorized` / `denied` / `authentication required` | **pull secret** 문제 | 아래 참고 |
| `no match for platform in manifest` | 노드 아키텍처용 이미지가 없음 | 아래 "exec format error" 참고 |
| `invalid reference format` / `repository name must be lowercase` | 이미지 이름에 대문자 또는 `OWNER` 가 그대로 | values 의 `image.repository` 를 소문자 사용자명으로 |

pull secret 확인

```bash
kubectl -n dev get secret ghcr-pull                       # 있나? (없으면 03-connect-github.sh)
kubectl -n dev get rollout web -o jsonpath='{.spec.template.spec.imagePullSecrets}'; echo
#   → [{"name":"ghcr-pull"}] 여야 한다
```

- PAT 가 **만료**됐거나 `read:packages` 권한이 없으면 secret 이 있어도 401 입니다 → 새 PAT 로 `03-connect-github.sh` 다시 실행
- 3장의 `local` 네임스페이스는 GHCR 을 쓰지 않으니 pull secret 이 필요 없습니다. 거기서 ImagePullBackOff 면 `kind load` 를 했는지, 태그가 맞는지 봅니다

```bash
docker exec lab-worker crictl images | grep web           # kind 노드 안의 이미지 목록
```

GHCR 의 태그를 직접 확인하려면 (docker 로그인 필요)

```bash
echo "$GITHUB_TOKEN" | docker login ghcr.io -u "$GITHUB_USER" --password-stdin
docker buildx imagetools inspect ghcr.io/<owner>/cicd-gitops-lab/web:<tag>
```

### exec format error

```
exec /usr/local/bin/docker-entrypoint.sh: exec format error
```

이미지 아키텍처와 노드 아키텍처가 다릅니다. 예: amd64 만 빌드한 이미지를 Apple Silicon 맥의 kind(arm64)에 올림, 또는 맥에서 만든 arm64 이미지를 amd64 서버에 올림.

```bash
kubectl get nodes -o jsonpath='{.items[*].status.nodeInfo.architecture}'; echo
docker buildx imagetools inspect <이미지> | grep Platform
```

해결: cd.yml 의 `platforms: linux/amd64,linux/arm64` 를 확인합니다. 로컬에서 다른 플랫폼용으로 빌드하려면 `docker buildx build --platform linux/amd64 ...`.

### CrashLoopBackOff

컨테이너가 시작했다가 죽기를 반복합니다. 재시작 간격이 점점 늘어납니다.

```bash
kubectl logs <파드> -n <ns> --previous
kubectl describe pod <파드> -n <ns> | grep -A5 'Last State'
```

| 단서 | 원인 |
|---|---|
| 로그에 에러 스택 | 앱이 시작하다 죽음 (환경변수 누락, 코드 에러) |
| `Reason: OOMKilled` | 메모리 limit(256Mi) 초과 → `resources.limits.memory` 를 늘리거나 원인 파악 |
| Events 에 `Liveness probe failed` | 앱은 살아 있는데 liveness 경로·포트가 틀려서 쿠버네티스가 죽임 (3-7 ②) |
| 로그가 아예 없음 | `CMD` 가 잘못됐거나 실행 파일이 없음 → `docker run` 으로 로컬에서 먼저 확인 |

### Running 인데 READY 0/1

readiness probe 가 실패하고 있습니다. 트래픽을 받지 못하고 카나리도 진행되지 않습니다.

```bash
kubectl describe pod <파드> -n <ns> | grep -A3 Readiness
kubectl exec <파드> -n <ns> -- node -e "fetch('http://localhost:3000/api/healthz').then(r=>process.exit(r.ok?0:1))" && echo ok
```

### Pending

파드를 놓을 노드를 못 찾았습니다. Events 에 `Insufficient memory` 가 보이면 OrbStack/Docker Desktop 의 메모리 할당을 늘리거나 `replicaCount` 를 줄입니다.

---

## Argo Rollouts

| 상태 | 뜻 | 할 일 |
|---|---|---|
| `॥ Paused` (`CanaryPauseStep`) | `pause: {}` 단계에서 사람을 기다림 (정상) | `kubectl argo rollouts promote web -n <ns>` |
| `◌ Progressing` 이 오래감 | 새 파드가 Ready 가 안 됨 | 위 "파드" 절로 |
| `✖ Degraded` (`RolloutAborted`) | 누가 abort 함 | `retry rollout` 하거나 Git 을 고쳐 새로 배포 |
| `✖ Degraded` (`ProgressDeadlineExceeded`) | 10분 넘게 진행 못 함 | 파드 원인 해결 후 새로 배포 |

---

## Argo CD

### OutOfSync 에서 멈춰 있음

| 상황 | 원인 | 해결 |
|---|---|---|
| prod 가 OutOfSync | **정상**. prod 는 자동 Sync 가 꺼져 있음 | 확인 후 SYNC (5-5) |
| dev 인데 몇 분째 그대로 | Git 확인 주기(약 3분)를 기다리는 중 | Refresh |
| Sync 했는데 계속 OutOfSync | 클러스터에서 무언가가 필드를 계속 바꿈 | `argocd app diff web-dev` 로 어떤 필드인지 확인 |
| `ComparisonError` | 차트 렌더링 실패 · 경로 오류 · 레포 접근 실패 | 아래 |

```bash
argocd app get web-dev                                         # CONDITION 줄
kubectl -n argocd get application web-dev -o jsonpath='{.status.conditions}'; echo
```

`ComparisonError` 에서 자주 보는 것

- `repoURL` 에 `OWNER` 가 그대로 → 4-1 의 sed 를 했는지, `03-connect-github.sh` 로 적용했는지
- `targetRevision` 브랜치가 없음 → `develop` 을 push 했는지
- `values-dev.yaml` 를 못 찾음 → `path: manifests/chart` 아래에 있는지
- Helm 렌더링 에러 → 로컬에서 `helm template web manifests/chart -f manifests/chart/values-dev.yaml` 로 재현

### Synced 인데 Health 가 Suspended / Progressing

Git 은 반영됐지만 Rollout 이 아직 끝나지 않았습니다. prod 의 20% pause 라면 Promote 를 기다리는 중입니다 (정상).

### 레포 인증 실패

```
rpc error: ... authentication required
rpc error: ... Repository not found
```

비공개 레포는 인증이 없으면 "없다" 고 답합니다. 대부분 PAT 문제입니다.

```bash
argocd repo list                                                      # STATUS 가 Failed 인지
kubectl -n argocd get secret repo-cicd-gitops-lab -o jsonpath='{.data.url}' | base64 -d; echo
```

- PAT 만료 · `repo` 권한 없음 → 새 PAT 로 `03-connect-github.sh` 다시 실행 (repo secret 과 pull secret 이 함께 갱신됨)
- URL 오타 (사용자명, `.git`) → Application 의 `repoURL` 과 같아야 함

---

## GitHub Actions

### deploy 잡: `Permission to ... denied to github-actions[bot]` (403)

`GITHUB_TOKEN` 에 쓰기 권한이 없습니다.

1. cd.yml 에 `permissions: contents: write` 가 있는지 확인
2. 레포 Settings → Actions → General → **Workflow permissions** 가 "Read repository contents" 로 막혀 있다면 "Read and write permissions" 로 바꿔 봅니다 (조직 정책으로 막혀 있으면 워크플로의 `permissions:` 로도 올릴 수 없음)
3. 브랜치 보호/Ruleset 이 develop·main 직접 push 를 막고 있지 않은지 (4-7)

### GHCR push: `denied` / `403 Forbidden`

- cd.yml 에 `permissions: packages: write` 가 있는지
- 같은 이름의 패키지가 **다른 레포**에서 먼저 만들어졌다면 이 레포에 쓰기 권한이 없습니다 → 패키지 페이지 → Package settings → **Manage Actions access** 에 이 레포를 Write 로 추가
- 이미지 이름에 대문자 → cd.yml 은 `${GITHUB_REPOSITORY,,}` 로 소문자화하고 있음. 직접 고쳤다면 확인

### deploy 잡: push 충돌

```
! [rejected]  HEAD -> develop (fetch first)
```

그 사이에 누군가(다른 배포 또는 사람)가 같은 브랜치에 push 했습니다. 스크립트가 받아서 다시 시도하므로 보통 2번째에 성공합니다. "push 3번 실패" 로 끝났다면

- 잡을 다시 실행 (Re-run jobs)
- 사람이 같은 values 파일을 동시에 고치고 있지 않은지 확인

### PR 체크가 "Expected — Waiting for status to be reported"

필수 체크로 지정한 워크플로가 `paths:` 필터 때문에 이 PR 에서는 돌지 않았습니다 (4-7 의 3번). 필수 체크를 해제하거나, 워크플로의 paths 필터를 빼거나, 바뀐 경로가 필터에 걸리게 합니다.

### arm64 빌드가 너무 느림

QEMU 에뮬레이션이라 정상입니다. 캐시가 쌓이면 빨라집니다. 실습을 Intel 맥이나 amd64 클러스터에서만 한다면 `platforms: linux/amd64` 로 줄여도 됩니다.

---

## 로컬 도구

| 증상 | 해결 |
|---|---|
| `Cannot connect to the Docker daemon` | OrbStack/Docker Desktop 실행 |
| `kind load` 후에도 이미지를 못 찾음 | `--name lab` 을 줬는지, 태그가 정확한지. `imagePullPolicy: Always` 이면 노드에 있어도 레지스트리에서 받으려 함 |
| `port-forward` 가 갑자기 끊김 | 연결된 파드가 교체됨 (배포 중이면 정상). 다시 실행 |
| `kubectl argo rollouts: unknown command` | 플러그인 미설치 → `brew install argoproj/tap/kubectl-argo-rollouts` |
| 다른 클러스터에 명령을 날릴 뻔함 | `kubectl config use-context kind-lab` |

## 그래도 모르겠으면

1. 마지막으로 **된** 상태가 언제였는지, 그 뒤에 무엇을 바꿨는지 적어 보기
2. 한 단계씩 좁히기: 이미지가 로컬 `docker run` 에서 뜨나? → kind 에 `02-local-deploy.sh` 로 뜨나? → GHCR 이미지로 뜨나? → Argo CD 로 뜨나?
3. 클러스터를 지우고 처음부터 (`99-destroy.sh` → `01` → `03`). 클러스터 상태는 Git 에서 언제든 다시 만들 수 있다는 게 GitOps 의 장점입니다

처음으로: [README](../README.md)
