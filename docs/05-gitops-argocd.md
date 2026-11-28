# 5. GitOps 와 Argo CD

목표: 클러스터 안의 Argo CD 를 내 GitHub 레포에 연결해서, **develop 머지 → dev 자동 배포**, **main 수동 실행 → prod 수동 Sync → 20% 에서 멈춤 → Promote** 를 끝까지 해 본다.

## 5-0. 준비 확인

- 3장의 클러스터가 떠 있다 (`kubectl config current-context` → `kind-lab`)
- 4장에서 레포를 올렸고, develop 에서 cd.yml 이 **한 번 이상 성공**했다
  - `yq '.image.tag' manifests/chart/values-dev.yaml` 가 `local` 이 아니라 커밋 SHA 여야 한다
  - `local` 이면 GHCR 에 그런 태그가 없어서 dev 파드가 ImagePullBackOff 가 된다
- values 파일과 Application 의 `OWNER` 를 바꿔 push 했다 (4-1)

## 5-1. 개인 액세스 토큰(PAT) 만들기

클러스터는 GitHub 밖에 있으므로 두 가지 권한이 필요합니다.

| 누가 | 무엇을 | 필요한 권한 |
|---|---|---|
| Argo CD | 비공개 레포의 manifests 읽기 | `repo` |
| 노드(kubelet) | 비공개 GHCR 이미지 받기 | `read:packages` |

GitHub → Settings → Developer settings → Personal access tokens → **Tokens (classic)** → Generate new token (classic)

- Expiration: 30일 정도로 짧게 (만료되면 6장 참고해 다시 등록)
- Scopes: `repo`, `read:packages`

> classic 토큰을 쓰는 이유: GHCR(컨테이너 레지스트리)은 fine-grained 토큰을 지원하지 않습니다.

토큰은 화면에 한 번만 보입니다. 파일에 저장하지 말고 셸 변수로만 씁니다.

```bash
export GITHUB_USER="$(gh api user -q .login)"
read -rs GITHUB_TOKEN && export GITHUB_TOKEN    # 붙여넣고 Enter (화면에 안 보임)
```

## 5-2. Argo CD 를 GitHub 에 연결

```bash
./scripts/03-connect-github.sh
```

스크립트가 하는 일

1. **레포 자격증명**: `argocd` 네임스페이스에 `argocd.argoproj.io/secret-type: repository` 라벨이 붙은 Secret 을 만든다. Argo CD 는 이 라벨을 보고 레포 접속 정보로 쓴다
2. **이미지 pull secret**: `dev`, `prod` 네임스페이스에 `ghcr-pull` 이라는 `docker-registry` Secret 을 만든다. values 의 `imagePullSecrets: [ghcr-pull]` 가 이 이름을 가리킨다
3. **Application 등록**: `manifests/argocd/web-dev.yaml`, `web-prod.yaml` 을 클러스터에 적용한다

```bash
kubectl -n argocd get applications     # 잠시 뒤
# NAME       SYNC STATUS   HEALTH STATUS
# web-dev    Synced        Progressing   ← 자동 Sync 가 바로 시작됨
# web-prod   OutOfSync     Missing       ← 수동 Sync 라 아직 아무것도 없음
```

> 비밀값은 Git 에 넣지 않고 클러스터에만 만들었습니다. 운영 환경에서는 보통 Sealed Secrets, External Secrets 같은 도구로 이 부분도 선언적으로 관리합니다.

## 5-3. Argo CD 화면 열기

```bash
kubectl -n argocd port-forward svc/argocd-server 8080:443
```

https://localhost:8080 (자체 서명 인증서라 경고가 뜨면 "계속" 을 누릅니다)

- 사용자: `admin`
- 비밀번호:

```bash
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo
```

`web-dev` 카드를 누르면 Application → Service, Rollout → ReplicaSet → Pod 로 이어지는 트리가 보입니다.

CLI 로도 볼 수 있습니다 (port-forward 를 켜 둔 상태에서).

```bash
argocd login localhost:8080 --username admin --insecure
argocd app list
argocd app get web-dev
```

## 5-4. dev 자동 배포 관찰

터미널을 나눠 3장과 같은 관찰 창을 dev 에 띄웁니다.

```bash
kubectl argo rollouts get rollout web -n dev --watch
```

```bash
kubectl run curl -n dev --rm -it --image=curlimages/curl -- \
  sh -c 'while true; do curl -s web/api/version; echo; sleep 0.5; done'
```

이제 코드를 바꿔 develop 에 머지합니다 (4-5 와 같은 방법).

```bash
git switch develop && git pull
git switch -c feature/v3
# page.jsx 의 v2 → v3
git commit -am "feat: v3" && git push -u origin feature/v3
gh pr create --base develop --fill && gh pr checks --watch
gh pr merge --merge
gh run watch
```

흐름

1. cd.yml 이 이미지를 GHCR 에 올리고 `values-dev.yaml` 의 tag 를 새 SHA 로 커밋
2. Argo CD 가 Git 을 다시 읽음 (기본 약 3분 주기. 기다리기 싫으면 화면의 **Refresh** 또는 `argocd app get web-dev --refresh`)
3. 차이를 발견 → `automated` 라서 바로 Sync
4. Rollout 이 34% → 5초 → 100% 로 카나리 진행. curl 창에서 버전이 섞였다가 바뀜

### selfHeal 체험

누군가 클러스터를 손으로 바꾸면 어떻게 될까요?

```bash
kubectl -n dev scale rollout web --replicas=1
kubectl -n dev get rollout web -w     # 잠시 1 이 됐다가 Argo CD 가 다시 3 으로 되돌린다
```

`selfHeal: true` 는 "클러스터가 Git 과 달라지면 Git 쪽으로 되돌린다" 입니다. 원하는 상태는 Git 에 있으니, 바꾸고 싶으면 Git 을 고쳐야 합니다.

## 5-5. prod 배포: 수동 Sync → 20% 에서 멈춤 → Promote

### ① main 으로 올리기

```bash
gh pr create --base main --head develop --title "release: v3" --body ""
gh pr checks --watch
gh pr merge --merge
```

### ② 이미지 빌드와 values-prod 갱신 (수동)

```bash
gh workflow run cd.yml --ref main     # 또는 Actions → cd → Run workflow → Branch: main
gh run watch
```

끝나면 main 에 `deploy(prod): web xxxxxxx` 커밋이 생기고, Argo CD 의 `web-prod` 는 **OutOfSync** 로 바뀝니다. 자동 Sync 가 꺼져 있으니 여기서 멈춥니다.

```bash
argocd app diff web-prod      # 무엇이 바뀌는지 미리 보기 (image 줄)
```

### ③ Sync (사람이 누름)

화면에서 `web-prod` → **SYNC** → SYNCHRONIZE, 또는

```bash
argocd app sync web-prod
```

> prod 에 처음 Sync 할 때는 옛 버전이 없어서 카나리 없이 바로 100% 가 됩니다. **카나리를 보려면 ①~③ 을 한 번 더** (v4 로 바꿔서) 진행하세요.

### ④ 20% 에서 멈춘 것 확인

```bash
kubectl argo rollouts get rollout web -n prod --watch
# Status:  ॥ Paused
# Message: CanaryPauseStep
# Step:    1/4   SetWeight: 20
```

Argo CD 화면에서는 Rollout 의 Health 가 **Suspended** 로 보입니다. 5개 중 1개만 새 버전입니다. 이 상태에서 새 버전 파드의 로그와 에러를 확인하는 게 운영 배포의 "확인" 단계입니다.

```bash
kubectl -n prod logs -l app=web --tail=20 --prefix
```

### ⑤ Promote

```bash
kubectl argo rollouts promote web -n prod
```

→ 60% → 15초 → 100%. `--full` 을 붙이면 남은 단계(60%, 15초 대기)를 건너뛰고 바로 100% 가 됩니다. Rollouts 대시보드의 **Promote-Full** 버튼이 이것입니다.

### Rollouts 대시보드

버튼으로 해 보고 싶다면

```bash
kubectl argo rollouts dashboard     # http://localhost:3100
```

네임스페이스를 `prod` 로 고르면 단계 그림과 Promote, Abort 버튼이 있습니다.

## 5-6. 롤백 = git revert

배포한 버전에 문제가 있다면?

**카나리 도중(20% 에서 멈춤)** 이면 먼저 `kubectl argo rollouts abort web -n prod` 로 트래픽을 옛 버전으로 돌립니다. 그다음 Git 도 되돌려야 다음 Sync 때 다시 올라가지 않습니다.

**배포가 끝난 뒤** 라면 Git 에서 배포 커밋을 되돌립니다.

```bash
git switch main && git pull
git log --oneline -5 -- manifests/chart/values-prod.yaml   # deploy(prod) 커밋 찾기
git revert <그 커밋>
git push
```

- prod: OutOfSync → Sync → 이번엔 "옛 이미지로" 카나리가 진행
- dev 라면 revert 를 develop 에 push 하는 것만으로 자동 반영

> Argo CD 화면에도 **History and Rollback** 이 있지만, 클러스터만 되돌리고 Git 은 그대로라 다음 Sync 때 다시 덮어써집니다. 자동 Sync 가 켜진 dev 에서는 아예 쓸 수 없습니다. 원하는 상태를 Git 에 두는 이상, 롤백도 Git 에서 하는 게 원칙입니다.

## 5-7. 정리

```bash
argocd app delete web-dev web-prod --cascade -y   # 앱과 앱이 만든 리소스(Rollout, Service, 파드)까지 삭제
./scripts/99-destroy.sh                           # 또는 클러스터째 삭제
```

> `kubectl delete application` 으로 지우면 Application 만 사라지고 파드는 남습니다. 이 실습의 Application 에는 "지울 때 리소스도 같이 지워라" 는 finalizer 를 달지 않았기 때문입니다. `argocd app delete --cascade` 는 그 finalizer 를 붙인 뒤 지웁니다.

GitHub 쪽(레포, GHCR 이미지)은 그대로 남습니다. 다시 하고 싶으면 01 → 03 스크립트만 돌리면 됩니다.

## 확인 질문

1. dev 와 prod 의 Application 설정에서 결정적으로 다른 한 가지는?
2. cd.yml 이 끝났는데 dev 에 아직 반영이 안 됐다. 기다리지 않고 바로 반영하려면?
3. prod 에서 Sync 를 눌렀는데 20% 에서 멈춰 있다. 다음 단계로 넘기는 명령은? 남은 단계를 모두 건너뛰려면?
4. `kubectl scale` 로 dev 의 파드 수를 바꿨더니 금방 되돌아왔다. 왜?
5. 롤백을 Argo CD 화면이 아니라 `git revert` 로 하는 이유는?

<details><summary>답</summary>

1. `syncPolicy.automated` 유무. dev 는 Git 이 바뀌면 자동 Sync, prod 는 OutOfSync 표시만 하고 사람이 Sync 해야 한다
2. Argo CD 화면의 Refresh (또는 `argocd app get web-dev --refresh`). 기본은 약 3분마다 Git 을 확인한다
3. `kubectl argo rollouts promote web -n prod`. 모두 건너뛰려면 `--full`
4. `selfHeal: true` 라서 Argo CD 가 클러스터를 Git 상태(replicaCount: 3)로 되돌렸기 때문
5. Git 이 원하는 상태의 원본이라서. 클러스터만 되돌리면 Git 과 어긋나 다음 Sync(또는 selfHeal)에서 다시 문제 버전이 올라간다
</details>

다음: [6. 문제 해결](06-troubleshooting.md)
