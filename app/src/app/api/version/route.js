import { getBuildInfo } from '../../../lib/build-info.mjs';

export const dynamic = 'force-dynamic';

// 카나리 배포 중에 curl 로 반복 호출하면 옛 버전과 새 버전 응답이 섞여 나오는 걸 볼 수 있다.
export function GET() {
  return Response.json(getBuildInfo());
}
