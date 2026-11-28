/** @type {import('next').NextConfig} */
const nextConfig = {
  // 이미지에 node_modules 전체를 넣지 않고, 서버 실행에 필요한 파일만 .next/standalone 에 모은다.
  // Dockerfile 의 runner 스테이지가 이 폴더만 복사하는 이유.
  output: 'standalone',
};

export default nextConfig;
