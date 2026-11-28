import { test } from 'node:test';
import assert from 'node:assert/strict';
import { getBuildInfo } from '../src/lib/build-info.mjs';

test('환경변수가 없으면 기본값을 쓴다', () => {
  assert.deepEqual(getBuildInfo({}), { version: 'local', env: 'development', pod: 'not-in-k8s' });
});

test('CI 가 넣은 값을 그대로 돌려준다', () => {
  const info = getBuildInfo({ APP_VERSION: 'abc1234', APP_ENV: 'production', POD_NAME: 'web-6d9f' });
  assert.equal(info.version, 'abc1234');
  assert.equal(info.env, 'production');
  assert.equal(info.pod, 'web-6d9f');
});
