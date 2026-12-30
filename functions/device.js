// Has this very iPhone used its free tries before? Apple keeps two yes-or-no marks for each device
// and developer, which stay when the app is deleted. We use the first one: "used its free tries".
// We never learn which device it is.

import { createPrivateKey, randomUUID, sign } from 'node:crypto';

const url = (text) => Buffer.from(text).toString('base64url');

export function deviceMarks({ key, keyId, team, live, fetch: get = fetch, now = Date.now }) {
  const base = live ? 'https://api.devicecheck.apple.com/v1' : 'https://api.development.devicecheck.apple.com/v1';
  const pass = () => {
    const body = `${url(JSON.stringify({ alg: 'ES256', kid: keyId }))}.${url(JSON.stringify({ iss: team, iat: Math.floor(now() / 1000) }))}`;
    return `${body}.${sign('sha256', Buffer.from(body), { key: createPrivateKey(key), dsaEncoding: 'ieee-p1363' }).toString('base64url')}`;
  };
  const call = async (path, body) => {
    const response = await get(`${base}/${path}`, {
      method: 'POST', signal: AbortSignal.timeout(8000),
      headers: { Authorization: `Bearer ${pass()}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ ...body, transaction_id: randomUUID(), timestamp: now() }),
    });
    if (!response.ok) throw new Error(`DeviceCheck ${path}: ${response.status}`);
    return response.text();
  };
  return {
    async used(token) {
      const answer = await call('query_two_bits', { device_token: token });
      if (!answer.startsWith('{')) return false; // Apple's way of saying the marks were never set
      return JSON.parse(answer).bit0 === true;
    },
    mark: (token) => call('update_two_bits', { device_token: token, bit0: true, bit1: false }),
  };
}
