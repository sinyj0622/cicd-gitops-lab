# 2. Docker

목표: `app/Dockerfile` 을 한 줄씩 이해하고, 이미지를 직접 빌드·실행해 본다.

## 2-1. 일단 돌려 보기

```bash
cd app
docker build -t web:try1 --build-arg APP_VERSION=try1 .
docker run --rm -p 3000:3000 web:try1
```

다른 터미널에서:

```bash
curl localhost:3000/api/version
# {"version":"try1","env":"development","pod":"not-in-k8s"}
```

`Ctrl+C` 로 종료.

## 2-2. 멀티 스테이지 빌드

`app/Dockerfile` 은 `FROM` 이 5번 나옵니다. `FROM` 하나가 한 단계(stage)이고, **마지막 단계만 최종 이미지**가 됩니다.

```
base     Node + pnpm                        ─┐
deps     pnpm install (node_modules)         │ 빌드용. 최종 이미지에 안 들어감
builder  next build (.next 생성)             │
static   _next/static 만 담은 빈 이미지      ─┘ 정적 파일만 따로 꺼낼 때 사용
runner   node + standalone 결과물만           ← 최종 이미지
```

빌드 도구, 소스 전체, devDependencies 가 운영 이미지에 남지 않아 **작고 안전**해집니다.

크기를 직접 비교해 보세요.

```bash
docker build -t web:builder --target builder .   # 중간 단계에서 멈춰서 이미지로 만들기
docker images | grep web
# web  builder  ...  약 700MB+
# web  try1     ...  약 400MB 안팎 (실측 425MB)
```

## 2-3. 레이어 캐시

Dockerfile 의 각 줄은 **레이어**가 됩니다. 다시 빌드할 때 Docker 는 위에서부터 보면서 "입력이 그대로면 저장해 둔 결과를 재사용"하다가, **처음 바뀐 줄부터 아래는 전부 다시 실행**합니다.

```dockerfile
FROM base AS deps
COPY package.json pnpm-lock.yaml ./   # ① 의존성 목록만 먼저
RUN pnpm install --frozen-lockfile    # ② 설치 (오래 걸림)

FROM base AS builder
COPY --from=deps /app/node_modules ./node_modules
COPY . .                              # ③ 소스 전체
RUN pnpm build
```

- 소스만 고침 → ①② 캐시 재사용, ③부터 다시 → **빠름**
- `COPY . .` 를 맨 위에 두면 → 소스 한 글자만 바뀌어도 `pnpm install` 부터 다시 → **느림**

실험:

```bash
docker build -t web:try2 .     # 캐시 상태 확인 (CACHED 표시가 많음)
# src/app/page.jsx 의 v1 을 v2 로 바꾸고
docker build -t web:try3 .     # pnpm install 은 CACHED, build 부터 다시 도는지 확인
```

같은 이유로 `APP_VERSION` 처럼 **커밋마다 바뀌는 값은 맨 끝**에 둡니다. 위에 두면 그 아래 레이어가 매번 다시 만들어집니다.

## 2-4. 빌드 인자(ARG) 와 환경변수(ENV)

| | 언제 쓰이나 | 예 |
|---|---|---|
| `ARG` | **빌드할 때만** 존재 | `--build-arg APP_VERSION=abc` |
| `ENV` | 이미지에 남아 **실행할 때** 앱이 읽음 | `process.env.APP_VERSION` |

Dockerfile 끝의 `ARG APP_VERSION` → `ENV APP_VERSION=${APP_VERSION}` 은 "빌드 때 받은 값을 실행 때도 쓰도록 굳히는" 패턴입니다.

> ⚠️ 비밀값(API 토큰 등)은 ARG/ENV 로 넣지 마세요. 이미지 레이어에 남아 누구나 꺼내 볼 수 있습니다.
> BuildKit 의 `RUN --mount=type=secret` 을 쓰면 빌드하는 동안에만 파일로 보이고 이미지에 남지 않습니다.

## 2-5. standalone 출력

`next.config.mjs` 의 `output: 'standalone'` 이 켜져 있으면 `next build` 가 `.next/standalone/` 에 **서버 실행에 꼭 필요한 파일만** 모읍니다 (`node_modules` 도 필요한 것만).
그래서 runner 단계는 `pnpm install` 없이 이 폴더만 복사하고 `node server.js` 로 실행합니다.
단, `.next/static` 과 `public` 은 standalone 에 포함되지 않아 따로 복사합니다.

## 2-6. non-root 실행

```dockerfile
RUN addgroup --system --gid 1001 nodejs && adduser --system --uid 1001 --ingroup nodejs nextjs
USER nextjs
```

컨테이너 안의 프로세스가 root 면 취약점이 뚫렸을 때 피해가 커집니다. 실행 계정을 일반 사용자로 바꾸는 게 기본입니다.

```bash
docker run --rm web:try1 whoami   # nextjs
```

## 2-7. BuildKit 과 레지스트리 캐시

요즘 `docker build` 는 내부적으로 **BuildKit** 엔진을 씁니다. CI 에서는 매번 새 머신에서 빌드하므로 로컬 레이어 캐시가 없습니다. 그래서 캐시를 **레지스트리에 이미지처럼 저장**해 두고 다음 빌드가 받아 씁니다.

```yaml
# .github/workflows/cd.yml
cache-from: type=registry,ref=ghcr.io/.../web:buildcache
cache-to:   type=registry,ref=ghcr.io/.../web:buildcache,mode=max   # mode=max: 중간 단계 레이어까지 저장
```


## 확인 질문

1. `COPY . .` 를 `COPY package.json ...` 보다 먼저 두면 무슨 일이 생기나?
2. `--target builder` 로 빌드한 이미지가 큰 이유는?
3. CI 에서 레지스트리 캐시가 필요한 이유는?

<details><summary>답</summary>

1. 소스가 바뀔 때마다 `pnpm install` 레이어 캐시가 깨져 빌드가 매번 느려진다
2. node_modules 전체 · 소스 · 빌드 중간 산출물이 다 들어 있어서
3. CI 러너는 매번 깨끗한 머신이라 로컬 캐시가 없기 때문
</details>

다음: [3. 로컬 쿠버네티스](03-kubernetes-local.md)
