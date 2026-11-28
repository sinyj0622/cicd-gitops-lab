import { getBuildInfo } from '../lib/build-info.mjs';

// 요청마다 다시 그린다. 빌드 때 값을 굳혀 버리면 어느 파드가 응답했는지 볼 수 없다.
export const dynamic = 'force-dynamic';

export default function Home() {
  const { version, env, pod } = getBuildInfo();
  return (
    <main>
      <h1>CI/CD GitOps Lab</h1>
      <p>이 숫자를 바꿔 커밋하면 파이프라인이 새 버전을 배포합니다 → <b>v4</b></p>
      <ul>
        <li>version(커밋): <code>{version}</code></li>
        <li>env: <code>{env}</code></li>
        <li>pod: <code>{pod}</code></li>
      </ul>
    </main>
  );
}
