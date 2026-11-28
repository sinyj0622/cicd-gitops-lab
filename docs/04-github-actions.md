# 4. GitHub Actions

목표: 이 레포를 내 GitHub 에 올리고, PR 마다 도는 **CI** 와 머지 후 도는 **CD** 를 직접 돌려 본다. GitLab CI 문법과 어떻게 대응하는지 익힌다.

## 4-1. GitHub 레포 만들기

```bash
brew install gh
gh auth login            # GitHub.com → HTTPS → 브라우저 로그인
gh api user -q .login    # 내 사용자명 확인
```

### OWNER 자리표시자 바꾸기

values 파일과 Argo CD Application 에는 `OWNER` 라는 자리표시자가 있습니다. 내 사용자명으로 바꿉니다.
**이미지 이름은 소문자만 허용**되므로 values 에는 소문자를 씁니다.

```bash
GH_USER="$(gh api user -q .login)"
GH_OWNER="$(echo "$GH_USER" | tr '[:upper:]' '[:lower:]')"
sed -i '' "s#ghcr.io/OWNER/#ghcr.io/${GH_OWNER}/#" manifests/chart/values-dev.yaml manifests/chart/values-prod.yaml
sed -i '' "s#github.com/OWNER/#github.com/${GH_USER}/#" manifests/argocd/*.yaml
grep -rn OWNER manifests/        # 아무것도 안 나와야 한다
```

### 비공개 레포 생성 · push

```bash
git add -A
git commit -m "init: cicd-gitops-lab"
gh repo create cicd-gitops-lab --private --source . --push

# 개발 브랜치
git switch -c develop
git push -u origin develop
```

브랜치 전략은 흔히 쓰는 구성을 따릅니다.

```
feature/* ──PR──▶ develop ──(자동 배포)──▶ dev
                     └──PR──▶ main ──(수동 배포)──▶ prod
```

## 4-2. 워크플로 파일의 뼈대

```yaml
name: ci                 # Actions 탭에 보이는 이름
on: ...                  # 언제 실행하나 (트리거)
jobs:                    # 잡 목록. 기본은 서로 병렬 실행
  test:
    runs-on: ubuntu-latest   # 어떤 머신(러너)에서
    steps:                   # 순서대로 실행
      - uses: actions/checkout@v4   # uses: 남이 만든 액션 가져다 쓰기
      - run: pnpm test              # run: 셸 명령
```

잡마다 **새 머신**에서 시작합니다. 앞 잡에서 설치한 `node_modules` 는 다음 잡에 없습니다. 그래서 잡마다 checkout · install 이 반복됩니다. (GitLab CI 도 마찬가지)

## 4-3. ci.yml 한 줄씩

```yaml
on:
  pull_request:
    branches: [develop, main]   # develop·main 으로 향하는 PR 에서
    paths:                      # 이 경로가 바뀐 PR 만
      - 'app/**'
      - '.github/workflows/ci.yml'
```

문서만 고친 PR 에서는 돌지 않습니다. GitLab 의 `rules: changes:` 와 같은 역할입니다.

```yaml
concurrency:
  group: ci-${{ github.ref }}
  cancel-in-progress: true
```

같은 PR 에 커밋을 연달아 올리면 이전 실행은 취소하고 마지막 것만 돌립니다.

```yaml
- uses: pnpm/action-setup@v4
  with:
    package_json_file: app/package.json   # packageManager: pnpm@9.15.9 를 읽어 같은 버전 설치
- uses: actions/setup-node@v4
  with:
    node-version: 22
    cache: pnpm                           # pnpm 저장소를 캐시 (lockfile 이 같으면 재사용)
    cache-dependency-path: app/pnpm-lock.yaml
- run: pnpm install --frozen-lockfile     # lockfile 과 package.json 이 안 맞으면 실패
- run: pnpm test
```

`build` 잡은 이미지를 만들지 않고 `pnpm build` 만 합니다. "머지해도 빌드가 깨지지 않는다" 만 빠르게 확인하는 용도입니다.

## 4-4. cd.yml 한 줄씩

### 트리거와 권한

```yaml
on:
  push:
    branches: [develop]       # develop 에 머지(=push)되면 자동
    paths: ['app/**']
  workflow_dispatch:          # Actions 탭의 "Run workflow" 버튼으로 수동 실행

permissions:
  contents: write             # values 파일을 커밋·push 하려고
  packages: write             # GHCR 에 이미지를 push 하려고
```

`main` 은 push 트리거에 없습니다. 운영 배포는 **사람이 버튼을 눌러야** 시작됩니다.

모든 워크플로에는 `GITHUB_TOKEN` 이라는 임시 토큰이 자동으로 주어집니다. `permissions:` 는 이 토큰에 줄 권한입니다. 비밀번호를 따로 등록하지 않아도 같은 레포에 push 하고 GHCR 에 이미지를 올릴 수 있는 이유입니다.

### build 잡 — 환경·태그 결정

```bash
case "${GITHUB_REF_NAME}" in        # 실행한 브랜치 이름
  develop) echo "env=dev"  >> "$GITHUB_OUTPUT" ;;
  main)    echo "env=prod" >> "$GITHUB_OUTPUT" ;;
  *) exit 1 ;;                       # 다른 브랜치에서 수동 실행하면 막는다
esac
echo "tag=${GITHUB_SHA::7}" >> "$GITHUB_OUTPUT"                       # 커밋 SHA 앞 7자리
echo "image=${REGISTRY}/${GITHUB_REPOSITORY,,}/web" >> "$GITHUB_OUTPUT" # ,, = 소문자로
```

`$GITHUB_OUTPUT` 에 쓴 값은 `steps.vars.outputs.tag` 로 다음 스텝에서, 잡의 `outputs:` 를 거쳐 `needs.build.outputs.tag` 로 다른 잡에서 읽습니다.

### build 잡 — 이미지 빌드 · push

| 스텝 | 하는 일 |
|---|---|
| `docker/setup-qemu-action` | amd64 러너에서 arm64 를 흉내 내는 에뮬레이터. Apple Silicon 맥의 kind 노드가 arm64 라서 필요 |
| `docker/setup-buildx-action` | BuildKit 빌더 준비 (2장 2-7) |
| `docker/login-action` | `GITHUB_TOKEN` 으로 ghcr.io 로그인 |
| `docker/build-push-action` | 빌드 + push. `platforms`, `build-args`, `tags`, `cache-from/to` 를 받음 |

태그는 세 개를 붙입니다.

```
ghcr.io/<owner>/cicd-gitops-lab/web:3f2a1c9   ← 배포에 쓰는 태그 (불변)
ghcr.io/<owner>/cicd-gitops-lab/web:develop   ← 이 브랜치 최신
ghcr.io/<owner>/cicd-gitops-lab/web:latest    ← 아무 브랜치 최신
```

배포에는 **항상 SHA 태그**를 씁니다. `latest` 는 계속 다른 이미지를 가리키므로, 어떤 코드가 떠 있는지 알 수 없고 롤백도 어렵습니다.

> arm64 빌드는 QEMU 에뮬레이션이라 느립니다. 첫 실행은 10분 가까이 걸릴 수 있고, 두 번째부터는 레지스트리 캐시 덕에 빨라집니다.

### deploy 잡 — values 태그 갱신

```yaml
deploy:
  needs: [test, build]            # 둘 다 성공해야 시작
  concurrency:
    group: deploy-${{ needs.build.outputs.env }}
    cancel-in-progress: false     # 취소하지 말고 줄을 세운다
```

스크립트의 핵심은 세 줄입니다.

```bash
git reset --hard "origin/${GITHUB_REF_NAME}"          # 최신 브랜치에서 시작
yq -i '.image.tag = strenv(TAG)' "$VALUES"            # values-dev.yaml 의 tag 한 줄 교체
git commit -m "deploy(dev): web ${TAG}" && git push   # Git 에 기록 → Argo CD 가 본다
```

- push 가 거절되면(그 사이 누가 먼저 push) 5초 쉬고 다시 받아서 최대 3번 시도합니다
- `GITHUB_TOKEN` 으로 한 push 는 **새 워크플로를 트리거하지 않습니다**. 그래서 "CD 가 커밋 → 그 커밋이 다시 CD 를 실행" 하는 무한 루프가 생기지 않습니다

## 4-5. 직접 돌려 보기

### CI (PR 게이트)

```bash
git switch develop && git pull
git switch -c feature/v2
# app/src/app/page.jsx 의 <b>v1</b> 을 <b>v2</b> 로 바꾸고
git commit -am "feat: v2"
git push -u origin feature/v2
gh pr create --base develop --fill
gh pr checks --watch              # ci / test, ci / build 가 ✓ 가 될 때까지
```

일부러 실패도 시켜 보세요. `app/test/build-info.test.mjs` 의 기대값 하나를 바꿔 push 하면 PR 에 ✗ 가 뜹니다.

### CD (develop 자동)

```bash
gh pr merge --merge
gh run list --workflow cd.yml     # 방금 시작된 실행
gh run watch                      # 진행 상황 따라가기
```

끝나면 확인할 것

```bash
git switch develop && git pull
git log --oneline -3              # github-actions[bot] 의 "deploy(dev): web xxxxxxx" 커밋
yq '.image.tag' manifests/chart/values-dev.yaml
```

이미지는 GitHub 프로필의 **Packages** 탭에서 볼 수 있습니다.
비공개 레포에서 올린 GHCR 패키지는 **비공개**로 만들어집니다. 그래서 클러스터가 이미지를 받으려면 인증(pull secret)이 필요합니다 — 5장에서 만듭니다.

> CD 가 develop 에 커밋을 하나 더 얹었으니, 다음 작업 전에는 항상 `git pull` 부터 합니다.

### CD (main 수동)

5장에서 Argo CD 를 연결한 뒤 해 봅니다. 미리 보면:

```bash
gh workflow run cd.yml --ref main
```

## 4-6. GitLab CI 문법 대응표

| 하고 싶은 것 | GitLab CI | GitHub Actions |
|---|---|---|
| 파일 위치 | `.gitlab-ci.yml` (하나 + include) | `.github/workflows/*.yml` (여러 개) |
| 단계 나누기 | `stages:` + 잡마다 `stage:` | 잡 사이 `needs:` 로 순서 |
| 앞 잡 기다리기 | `needs: [build]` | `needs: [build]` |
| MR/PR 에서만 | `rules: - if: $CI_MERGE_REQUEST_ID` | `on: pull_request` |
| 특정 브랜치 push | `rules: - if: $CI_COMMIT_BRANCH == "develop"` | `on: push: branches: [develop]` |
| 특정 파일이 바뀔 때만 | `rules: - changes: [app/**]` | `on: push: paths: [app/**]` |
| 수동 실행 | `when: manual` (파이프라인 안의 ▶ 버튼) | `on: workflow_dispatch` (Run workflow 버튼) |
| 같은 배포 직렬화 | `resource_group: deploy-dev` | `concurrency: { group: deploy-dev }` |
| 새 커밋 오면 이전 취소 | `interruptible: true` + auto cancel | `concurrency: { cancel-in-progress: true }` |
| 비밀값 | Settings → CI/CD → Variables (masked) | Settings → Secrets → `${{ secrets.X }}` |
| 레지스트리 인증 | `CI_REGISTRY_PASSWORD`, `DOCKER_AUTH_CONFIG` | `GITHUB_TOKEN` + `permissions: packages: write` |
| 커밋 SHA | `$CI_COMMIT_SHA` / `$CI_COMMIT_SHORT_SHA` | `${{ github.sha }}` / 셸에서 `${GITHUB_SHA::7}` |
| 브랜치 이름 | `$CI_COMMIT_REF_NAME` | `${{ github.ref_name }}` / `$GITHUB_REF_NAME` |
| 캐시 | `cache: key: files: [pnpm-lock.yaml]` | `actions/setup-node` 의 `cache: pnpm` 또는 `actions/cache` |
| 잡 사이 값 넘기기 | `artifacts:` / `dotenv` 리포트 | `$GITHUB_OUTPUT` → `outputs:` → `needs.<잡>.outputs` |
| 같은 잡을 값만 바꿔 여러 번 | `parallel: matrix:` | `strategy: matrix:` |
| 다른 파이프라인 실행 | `trigger:` (자식 파이프라인) | 재사용 워크플로 `uses: ./.github/workflows/x.yml` |
| 실행 머신 | Runner (`tags:` 로 선택) | `runs-on:` (GitHub 호스팅 또는 self-hosted) |

## 4-7. 브랜치 보호 (필수 체크)

PR 에서 CI 가 통과해야만 머지할 수 있게 하려면 Settings → **Rules → Rulesets** (또는 Branches) 에서 develop · main 에 "Require status checks to pass" 를 켜고 `test`, `build` 를 고릅니다. GitLab 의 "Pipelines must succeed" 와 같습니다.

이 실습에서는 세 가지를 알고 넘어가세요.

1. **무료 플랜의 비공개 레포에서는 브랜치 보호를 강제할 수 없습니다.** 설정 화면에 업그레이드 안내가 뜨면 그 때문입니다. (공개 레포이거나 Pro 이상이면 가능)
2. **CD 의 deploy 잡은 develop · main 에 직접 push 합니다.** "PR 필수" 나 "필수 체크" 를 걸면 이 push 가 거절됩니다. 배포 설정을 앱과 다른 레포로 분리하는 방식이 쓰이는 이유 중 하나입니다. 이 실습에서 보호를 켠다면 Ruleset 의 bypass 목록에 배포 주체를 넣어야 합니다.
3. **`paths:` 필터와 필수 체크는 상성이 나쁩니다.** `app/` 을 건드리지 않은 PR 에서는 ci 가 아예 돌지 않아서 체크가 "Expected — Waiting for status" 로 영원히 기다립니다. 그래서 필수 체크로 쓰는 워크플로에는 경로 필터를 두지 않는 경우가 많습니다.

## 확인 질문

1. `latest` 태그 대신 커밋 SHA 태그로 배포하는 이유는?
2. deploy 잡이 values 파일을 커밋해도 cd.yml 이 다시 실행되지 않는 이유 두 가지는?
3. GitLab 의 `when: manual` 과 GitHub 의 `workflow_dispatch` 는 어떤 점이 다른가?
4. `concurrency` 가 ci.yml 에서는 `cancel-in-progress: true`, deploy 잡에서는 `false` 인 이유는?
5. ci.yml 에 `paths:` 가 있는 상태로 필수 체크를 켜면 어떤 PR 이 머지되지 못하나?

<details><summary>답</summary>

1. SHA 태그는 한 번 만들면 바뀌지 않아 "지금 어떤 코드가 떠 있는지" 를 정확히 알 수 있고, 예전 태그로 되돌리면 그대로 롤백된다. `latest` 는 계속 다른 이미지를 가리킨다
2. ① `GITHUB_TOKEN` 으로 한 push 는 워크플로를 트리거하지 않는다 ② 바뀐 파일이 `manifests/` 라서 `paths: app/**` 에도 걸리지 않는다
3. GitLab 은 이미 만들어진 파이프라인 안의 잡 하나를 나중에 누르는 것이고, GitHub 은 워크플로 전체를 새로 실행한다 (브랜치를 골라서)
4. PR 검사는 마지막 커밋 결과만 의미가 있어 이전 것을 취소해도 된다. 배포는 중간에 끊기면 values 커밋이 꼬일 수 있어 순서대로 끝까지 돌려야 한다
5. `app/` 이나 `ci.yml` 을 건드리지 않은 PR. ci 가 돌지 않으니 필수 체크 결과가 영영 오지 않는다
</details>

다음: [5. GitOps 와 Argo CD](05-gitops-argocd.md)
