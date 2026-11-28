# 3. 로컬 쿠버네티스

목표: 내 맥 위의 kind 클러스터에 앱을 직접 배포하고, 카나리 배포가 진행되는 모습을 눈으로 본다. 일부러 망가뜨려 보고 되살린다.

이 장은 GitHub 없이 진행합니다. CI 가 할 일(빌드 → 배포)을 `02-local-deploy.sh` 가 대신합니다.

## 3-0. 준비

Docker(OrbStack 또는 Docker Desktop)가 실행 중이어야 합니다.

```bash
docker info >/dev/null && echo "docker OK"
./scripts/00-install-tools.sh     # 처음 한 번
./scripts/01-create-cluster.sh    # kind 클러스터 + Argo Rollouts + Argo CD (5분 안팎)
```

`01-create-cluster.sh` 가 하는 일

1. `cluster/kind.yaml` 대로 노드 2개(control-plane, worker)짜리 클러스터 `lab` 을 만든다
2. Argo Rollouts 를 설치한다 (Rollout 리소스를 이해하는 컨트롤러)
3. Argo CD 를 설치한다 (5장에서 사용)
4. 마지막에 Argo CD admin 비밀번호를 출력한다 (5장에서 다시 꺼낼 수 있으니 지금 적어 두지 않아도 됨)

## 3-1. 클러스터 둘러보기

```bash
kubectl get nodes
# NAME                STATUS   ROLES           AGE   VERSION
# lab-control-plane   Ready    control-plane   3m    v1.xx.x
# lab-worker          Ready    <none>          3m    v1.xx.x

docker ps --format '{{.Names}}'
# lab-control-plane
# lab-worker          ← kind 의 "노드" 는 사실 도커 컨테이너다

kubectl get namespaces
kubectl get pods -A               # -A: 모든 네임스페이스
```

`kubectl` 은 `~/.kube/config` 에 적힌 클러스터에 붙습니다. 지금 어느 클러스터를 보고 있는지 항상 확인하는 습관을 들이세요. 다른 클러스터 설정이 같이 있다면 특히 중요합니다.

```bash
kubectl config current-context    # kind-lab 이어야 한다
```

## 3-2. kubectl 기본 동사

| 명령 | 언제 | 예 |
|---|---|---|
| `get` | 목록·상태 한눈에 | `kubectl get pods -n local -o wide` |
| `describe` | 한 리소스 자세히. **맨 아래 Events 가 핵심** | `kubectl describe pod <이름> -n local` |
| `logs` | 컨테이너 표준 출력 | `kubectl logs <파드> -n local` / `-f` 따라가기 / `--previous` 죽기 전 로그 |
| `get events` | 네임스페이스에서 일어난 일 시간순 | `kubectl get events -n local --sort-by=.lastTimestamp` |
| `exec` | 컨테이너 안에서 명령 | `kubectl exec -it <파드> -n local -- sh` |
| `delete` | 지우기 | `kubectl delete pod <파드> -n local` |

문제가 생기면 거의 항상 **get → describe(Events) → logs** 순서로 봅니다 (6장).

## 3-3. 첫 배포

```bash
./scripts/02-local-deploy.sh v1
```

스크립트가 하는 일

| 단계 | 이 스크립트 | CI/CD 에서는 |
|---|---|---|
| 1 | `docker build -t web:v1` | CI 의 build 잡 |
| 2 | `kind load docker-image` 로 노드에 이미지를 직접 넣음 | 레지스트리에 push → 노드가 pull |
| 3 | `helm upgrade --install --set image.tag=v1` | values 파일의 tag 를 커밋 → Argo CD 가 반영 |

결과 확인

```bash
kubectl get rollout,replicaset,pod,service -n local
kubectl argo rollouts get rollout web -n local
```

```
Name:            web
Namespace:       local
Status:          ✔ Healthy
Strategy:        Canary
  Step:          4/4
  SetWeight:     100
  ActualWeight:  100
Images:          web:v1 (stable)
Replicas:
  Desired:       5
  Current:       5
...
```

첫 배포는 비교할 옛 버전이 없어서 카나리 단계 없이 바로 100% 가 됩니다.

리소스 관계를 그려 보면 이렇습니다.

```
Rollout web  ──만듦──▶  ReplicaSet web-xxxx (v1)  ──만듦──▶  Pod × 5
Service web  ──라벨 app=web 으로 묶음──▶  Ready 인 Pod 들
```

### 원하는 상태 체험: 파드를 지워 보기

```bash
kubectl get pods -n local
kubectl delete pod <아무 파드 이름> -n local
kubectl get pods -n local         # 곧바로 새 파드가 생긴다 (AGE 가 몇 초)
```

"파드 5개" 라는 원하는 상태가 적혀 있으니, 하나가 사라지면 컨트롤러가 바로 다시 만듭니다.

## 3-4. 브라우저로 열어 보기 (port-forward)

```bash
kubectl -n local port-forward svc/web 3000:80
```

http://localhost:3000 을 열면 version · env · pod 가 보입니다. `Ctrl+C` 로 종료.

> ⚠️ `port-forward svc/...` 는 Service 뒤의 **파드 하나**에만 연결됩니다. 새로고침해도 pod 이름이 바뀌지 않는 건 그래서입니다.
> 여러 파드로 나뉘는 모습은 다음처럼 **클러스터 안에서** 확인합니다.

## 3-5. 카나리 배포 관찰

터미널 3개를 띄우세요.

**터미널 1** — Rollout 진행 상황

```bash
kubectl argo rollouts get rollout web -n local --watch
```

**터미널 2** — 클러스터 안에서 0.5초마다 Service 호출

```bash
kubectl run curl -n local --rm -it --image=curlimages/curl -- \
  sh -c 'while true; do curl -s web/api/version; echo; sleep 0.5; done'
```

`web` 은 Service 이름입니다. 클러스터 안에서는 Service 이름이 곧 주소입니다 (DNS).

**터미널 3** — 새 버전 배포

```bash
./scripts/02-local-deploy.sh v2
```

`values.yaml` 의 기본 카나리 단계는 이렇습니다.

```yaml
canarySteps:
  - setWeight: 20          # 5개 중 1개를 v2 로
  - pause: { duration: 10s }
  - setWeight: 60          # 5개 중 3개를 v2 로
  - pause: { duration: 10s }
                           # 끝나면 전부 v2
```

터미널 2 에 `"version":"v1"` 과 `"version":"v2"` 가 섞여 나오다가, 시간이 갈수록 v2 비율이 늘어나는 게 보입니다. 터미널 1 에서는 `Step` 이 1/4 → 2/4 → … 로 올라가고, 끝나면 `Images` 에 `web:v2 (stable)` 만 남습니다.

> 비율이 정확히 20% 가 아닌 건 Service 가 파드 수 기준으로 대충 나눠 주기 때문입니다. 정확한 비율 제어가 필요하면 Ingress·서비스 메시 같은 트래픽 라우터를 Rollout 에 붙입니다.

## 3-6. 수동 pause · promote · abort · undo

운영에서는 20% 에서 **무기한 멈추고** 사람이 확인한 뒤 넘깁니다 (`values-prod.yaml`). 같은 상황을 만들어 봅니다.

```bash
./scripts/02-local-deploy.sh v3 \
  --set-json 'canarySteps=[{"setWeight":20},{"pause":{}},{"setWeight":60},{"pause":{"duration":"10s"}}]'
```

`02-local-deploy.sh` 는 태그 뒤의 인자를 helm 에 그대로 넘깁니다. `--set-json` 으로 카나리 단계를 이번 배포에서만 바꿨습니다.

터미널 1 에서 `Status: ॥ Paused` 로 멈춘 것을 확인하고, 터미널 2 에서 v2 와 v3 이 섞이는 걸 봅니다.

### promote — 다음 단계로

```bash
kubectl argo rollouts promote web -n local          # 멈춘 단계 하나만 넘긴다 → 60% → 10초 → 100%
kubectl argo rollouts promote web -n local --full   # 남은 단계를 모두 건너뛰고 바로 100%
```

### abort — 카나리 취소

다시 v4 를 같은 방식으로 띄우고, 20% 에서 멈췄을 때 취소합니다.

```bash
./scripts/02-local-deploy.sh v4 \
  --set-json 'canarySteps=[{"setWeight":20},{"pause":{}}]'
kubectl argo rollouts abort web -n local
```

- 새 버전 파드가 0개로 줄고 트래픽이 전부 stable(v3)로 돌아갑니다
- Status 는 `✖ Degraded` 가 됩니다. "원하는 상태(v4)와 실제(v3)가 다르다" 는 뜻입니다
- 다시 시도하려면 `kubectl argo rollouts retry rollout web -n local`, 포기하려면 다른 태그로 새로 배포합니다

### undo — 이전 리비전으로 되돌리기

```bash
kubectl argo rollouts undo web -n local
```

직전 리비전의 파드 템플릿(이미지 포함)으로 Rollout 을 되돌립니다.
단, 이건 **클러스터만** 바꾼 것이라 Helm 이 기억하는 값과 어긋납니다. 다음에 `02-local-deploy.sh` 를 돌리면 다시 덮어씁니다. GitOps 에서는 같은 이유로 롤백을 클러스터가 아니라 **Git 에서** 합니다 (5장).

## 3-7. 일부러 망가뜨리기

### ① 없는 이미지 태그 → ImagePullBackOff

```bash
helm upgrade web manifests/chart -n local --reuse-values --set image.tag=nope
kubectl get pods -n local
# web-xxxx-yyyy   0/1   ErrImagePull       ...
# web-xxxx-yyyy   0/1   ImagePullBackOff   ...
kubectl describe pod <그 파드> -n local | tail -n 15
# Failed to pull image "web:nope": ... not found
```

확인할 것

- 터미널 2 의 응답은 **끊기지 않는다**. 새 파드가 Ready 가 안 되니 Service 가 옛 파드로만 보낸다
- 터미널 1 의 Rollout 은 첫 단계에서 더 나아가지 못한다 (10분이 지나면 `ProgressDeadlineExceeded` 로 Degraded)

되살리기

```bash
kubectl argo rollouts abort web -n local
./scripts/02-local-deploy.sh v5
```

### ② readiness probe 경로 틀리기 → Running 인데 Ready 가 아님

```bash
kubectl patch rollout web -n local --type json -p \
  '[{"op":"replace","path":"/spec/template/spec/containers/0/readinessProbe/httpGet/path","value":"/nope"}]'
kubectl get pods -n local
# web-zzzz-....   0/1   Running   ...      ← 컨테이너는 떠 있지만 READY 0/1
kubectl describe pod <그 파드> -n local | grep -A2 Readiness
# Readiness probe failed: HTTP probe failed with statuscode: 404
```

앱은 멀쩡히 떠 있지만 쿠버네티스가 "준비 안 됨" 으로 보고 트래픽을 보내지 않습니다. 그래서 카나리도 진행되지 않습니다.

되살리기 (경로를 원래대로)

```bash
kubectl patch rollout web -n local --type json -p \
  '[{"op":"replace","path":"/spec/template/spec/containers/0/readinessProbe/httpGet/path","value":"/api/healthz"}]'
```

> 응용: 같은 방식으로 `livenessProbe` 경로를 틀리게 바꿔 보세요. 이번엔 쿠버네티스가 컨테이너를 계속 재시작해 `RESTARTS` 가 올라가고, 결국 `CrashLoopBackOff` 가 됩니다. readiness 는 "트래픽을 줄까", liveness 는 "죽일까" 를 정한다는 차이가 보입니다. 다 보고 나면 같은 patch 로 `/api/healthz` 로 되돌립니다.

## 3-8. 정리

```bash
helm uninstall web -n local
kubectl delete namespace local
```

클러스터는 5장에서 다시 쓰니 지우지 않습니다. 완전히 지우려면 `./scripts/99-destroy.sh`.

## 확인 질문

1. `port-forward svc/web` 으로는 카나리 중 버전이 섞이는 걸 보기 어려운 이유는?
2. 이미지 태그가 틀렸는데도 사용자 응답이 끊기지 않은 이유는?
3. readiness probe 와 liveness probe 가 실패했을 때 쿠버네티스의 반응은 각각 어떻게 다른가?
4. `kubectl argo rollouts promote` 와 `promote --full` 의 차이는?
5. `kubectl argo rollouts undo` 로 되돌린 뒤 `02-local-deploy.sh` 를 다시 돌리면 어떻게 되나? GitOps 에서 롤백을 Git 에서 하는 이유와 연결해 보자.

<details><summary>답</summary>

1. port-forward 는 Service 뒤의 파드 하나에만 붙기 때문. 여러 파드로 나뉘는 건 클러스터 안에서 Service 를 불러야 보인다
2. 새 파드가 Ready 가 되지 못하면 Service 가 그 파드로 트래픽을 보내지 않고, 카나리도 다음 단계로 가지 않아 옛 파드가 그대로 남기 때문
3. readiness 실패 → 트래픽에서 빼기만 한다(재시작 없음). liveness 실패 → 컨테이너를 재시작한다
4. promote 는 멈춘 단계 하나만 넘기고, `--full` 은 남은 단계를 모두 건너뛰고 100% 로 간다
5. Helm 에 기억된 값(=원하는 상태)으로 다시 덮어써진다. 클러스터를 손으로 고친 건 "원하는 상태" 를 바꾼 게 아니어서 오래가지 않는다. 그래서 원하는 상태가 적힌 곳(Git)을 고쳐야 한다
</details>

다음: [4. GitHub Actions](04-github-actions.md)
