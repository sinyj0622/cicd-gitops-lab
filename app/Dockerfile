# syntax=docker/dockerfile:1
# 멀티 스테이지 빌드: 단계마다 FROM 이 새로 시작하고, 마지막 runner 만 최종 이미지가 된다.
# 앞 단계(설치와 빌드 도구, 소스 전체)는 이미지에 남지 않아 이미지가 작고 안전해진다.
# 단계: base → deps → builder → static → runner

# ===== base: 모든 단계가 공유하는 Node + pnpm =====
FROM node:22-bookworm-slim AS base
RUN corepack enable
WORKDIR /app

# ===== deps: 의존성 설치 =====
# package.json 과 lockfile 만 먼저 복사한다. 소스만 고친 커밋은 이 레이어가 캐시로 재사용돼
# pnpm install 을 건너뛴다 (레이어 캐시는 "위에서부터 바뀐 줄 전까지" 재사용된다).
FROM base AS deps
COPY package.json pnpm-lock.yaml ./
RUN pnpm install --frozen-lockfile

# ===== builder: next build =====
FROM base AS builder
COPY --from=deps /app/node_modules ./node_modules
COPY . .
ENV NEXT_TELEMETRY_DISABLED=1
RUN pnpm build

# ===== static: _next/static 만 꺼내는 빈 이미지 =====
# 정적 파일만 따로 필요할 때 `--target static --output type=local,dest=out` 로 파일만 뽑는다.
# 이 실습의 배포에는 쓰지 않는다.
FROM scratch AS static
COPY --from=builder /app/.next/static /_next/static

# ===== runner: 실제로 배포되는 이미지 =====
FROM node:22-bookworm-slim AS runner
WORKDIR /app
ENV NODE_ENV=production \
    NEXT_TELEMETRY_DISABLED=1 \
    HOSTNAME=0.0.0.0 \
    PORT=3000

# root 가 아닌 계정으로 실행 (컨테이너가 뚫려도 피해를 줄인다)
RUN addgroup --system --gid 1001 nodejs \
 && adduser --system --uid 1001 --ingroup nodejs nextjs

COPY --from=builder --chown=nextjs:nodejs /app/.next/standalone ./
COPY --from=builder --chown=nextjs:nodejs /app/.next/static ./.next/static
COPY --from=builder --chown=nextjs:nodejs /app/public ./public

# 커밋마다 바뀌는 값은 맨 끝에 둔다. 위에 두면 그 아래 레이어 캐시가 매번 깨진다.
ARG APP_VERSION=local
ARG APP_ENV=development
ENV APP_VERSION=${APP_VERSION} \
    APP_ENV=${APP_ENV}

USER nextjs
EXPOSE 3000
CMD ["node", "server.js"]
