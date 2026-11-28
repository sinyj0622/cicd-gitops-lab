// 빌드와 배포 정보. 값은 모두 환경변수에서 온다.
//   APP_VERSION : CI 가 docker build 때 넘기는 커밋 SHA (에러 추적 도구의 release 값과 같은 역할)
//   APP_ENV     : 어느 환경 이미지인지 (development | production)
//   POD_NAME    : 쿠버네티스가 넣어 주는 파드 이름 (Downward API)
export function getBuildInfo(env = process.env) {
  return {
    version: env.APP_VERSION || 'local',
    env: env.APP_ENV || 'development',
    pod: env.POD_NAME || 'not-in-k8s',
  };
}
