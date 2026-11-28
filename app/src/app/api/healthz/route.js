export const dynamic = 'force-dynamic';

// 쿠버네티스 readiness/liveness probe 가 부르는 주소
export function GET() {
  return new Response('ok');
}
