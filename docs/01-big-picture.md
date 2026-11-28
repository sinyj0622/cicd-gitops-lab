# 1. 큰 그림

## 한 문장 요약

> 커밋하면 **CI** 가 검사하고, **Docker 이미지**로 포장해 **레지스트리**에 올리고, Git 의 **이미지 태그**를 바꿔 두면, **Argo CD** 가 그걸 보고 **쿠버네티스**에 새 버전을 띄운다.

## 용어 정리

### CI (Continuous Integration, 지속적 통합)
코드를 합칠 때마다 자동으로 테스트·빌드해서 "깨진 코드가 들어오는 것"을 막는 것.
이 실습에서는 PR 을 열면 `ci.yml` 이 `pnpm test` · `pnpm build` 를 돌리고, 실패하면 머지하지 못하게 합니다.

### CD (Continuous Delivery / Deployment, 지속적 배포)
검사를 통과한 코드를 실제 서버에 내보내는 과정을 자동화하는 것.
- **Delivery**: 배포 직전까지 자동, 마지막 버튼은 사람이 누름 → 이 실습의 **prod**
- **Deployment**: 끝까지 자동 → 이 실습의 **dev**

### 컨테이너 · 이미지 · Dockerfile
| 용어 | 비유 | 설명 |
|---|---|---|
| Dockerfile | 레시피 | 이미지를 만드는 순서 |
| 이미지 | 밀키트(완성 포장) | 앱 + Node + OS 파일을 한 덩어리로 굳힌 것. 바뀌지 않음 |
| 컨테이너 | 조리 중인 요리 | 이미지를 실행한 프로세스. 몇 개든 띄울 수 있음 |
| 레지스트리 | 창고 | 이미지를 보관하고 내려받는 서버 (GHCR, Docker Hub 등) |
| 태그 | 상품 라벨 | `web:3f2a1c9` 처럼 이미지 버전을 구분하는 이름 |

"내 PC 에선 되는데 서버에선 안 돼요" 문제를 없애는 게 컨테이너의 목적입니다. 앱이 도는 환경까지 이미지에 같이 넣기 때문입니다.

### 쿠버네티스 (k8s)
컨테이너를 여러 서버(노드)에 나눠 띄우고, 죽으면 다시 살리고, 트래픽을 나눠 주는 관리자.
"이 이미지로 파드 5개 유지해 줘" 라고 **원하는 상태**를 적어 두면, 쿠버네티스가 현재 상태를 계속 거기에 맞춥니다.

| 리소스 | 설명 |
|---|---|
| Pod (파드) | 컨테이너가 실제로 도는 최소 단위. 언제든 죽고 새로 생김 (IP 도 바뀜) |
| Deployment | "이 이미지로 파드 N개" 를 유지하는 관리자. 이미지가 바뀌면 파드를 차례로 교체 |
| Rollout | Argo Rollouts 가 만든 Deployment 의 확장판. 카나리 단계를 적을 수 있음 |
| Service | 파드 묶음에 고정 주소를 붙여 줌. 파드가 바뀌어도 주소는 그대로 |
| Namespace | 클러스터 안의 폴더. 이 실습은 `dev`, `prod`, `local` 로 나눔 |

### Helm
쿠버네티스 YAML 템플릿 도구. 같은 차트(`manifests/chart/`)에 values 파일만 바꿔 끼워 dev · prod 를 만듭니다.
CI 가 고치는 건 **values 파일의 `image.tag` 한 줄**뿐입니다.

### GitOps 와 Argo CD
- **Push 방식** (옛날): CI 가 `kubectl apply` 로 클러스터에 직접 배포 → CI 가 클러스터 권한을 가져야 함
- **Pull 방식 = GitOps** (지금): CI 는 Git 만 바꾸고, 클러스터 안의 Argo CD 가 Git 을 보고 스스로 맞춤

GitOps 의 장점
1. 클러스터에 뭐가 떠 있는지 = Git 에 적힌 것. 기록이 Git 히스토리에 남음
2. 롤백 = Git revert
3. 누가 클러스터를 손으로 고쳐도 Argo CD 가 Git 상태로 되돌림 (selfHeal)

### Argo Rollouts 와 카나리 배포
새 버전을 한 번에 다 바꾸지 않고 **일부 파드만 먼저** 바꿔 보는 방식.

```
파드 5개
[old][old][old][old][old]      시작
[NEW][old][old][old][old]      setWeight: 20  → pause (사람이 확인)
[NEW][NEW][NEW][old][old]      setWeight: 60  → pause 15s
[NEW][NEW][NEW][NEW][NEW]      완료
```

문제가 보이면 `abort` 로 바로 이전 버전으로 돌아갑니다. 운영 배포의 **"Promote"** 버튼이 바로 멈춰 있는 단계를 다음으로 넘기는 동작입니다.

## 이 실습의 두 갈래 흐름

```mermaid
sequenceDiagram
  autonumber
  actor Dev as 개발자
  participant GH as GitHub
  participant GA as GitHub Actions
  participant REG as GHCR
  participant ARGO as Argo CD
  participant K8S as 클러스터

  Dev->>GH: feature 브랜치 → develop PR
  GH->>GA: ci.yml (test, build)
  GA-->>GH: ✅ 통과해야 머지 가능
  Dev->>GH: develop 에 머지
  GH->>GA: cd.yml (push 이벤트)
  GA->>REG: 이미지 push (web:SHA)
  GA->>GH: values-dev.yaml tag=SHA 커밋
  ARGO->>GH: 3분마다 확인 → 변경 발견
  ARGO->>K8S: dev 자동 Sync → 카나리 자동 진행
  Note over Dev,K8S: ── 운영 ──
  Dev->>GH: develop → main PR · 머지
  Dev->>GA: cd.yml 수동 실행 (main)
  GA->>REG: 이미지 push
  GA->>GH: values-prod.yaml tag=SHA 커밋
  ARGO-->>Dev: web-prod OutOfSync 표시
  Dev->>ARGO: Sync (수동)
  ARGO->>K8S: 새 버전 20% 에서 멈춤
  Dev->>K8S: Promote → 100%
```

## 확인 질문

1. CI 가 쿠버네티스 접근 권한을 갖지 않아도 배포가 되는 이유는?
2. 같은 이미지로 dev · prod 를 다르게 띄우려면 어디를 바꾸나?
3. 카나리 20% 단계에서 문제가 생기면 사용자 중 몇 %가 영향을 받나?

<details><summary>답</summary>

1. CI 는 Git 의 values 만 바꾸고, 클러스터 안의 Argo CD 가 Git 을 읽어 직접 반영하기 때문 (Pull 방식)
2. Helm values 파일 (values-dev.yaml / values-prod.yaml)
3. 대략 20% (파드 수 비율로 나뉨. 트래픽 라우터를 붙이면 정확한 비율 제어 가능)
</details>

다음: [2. Docker](02-docker.md)
