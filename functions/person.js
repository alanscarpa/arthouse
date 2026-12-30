// Who is calling: a Firebase sign-in token (a silent guest account) and an App Check token from the
// real app. Every address the phone calls goes through here first.

import { HttpError } from './errors.js';
import { note } from './log.js';

export function createDoor({ verifyUser, verifyApp, requireApp }) {
  return async function person(req) {
    if (requireApp()) {
      const token = req.get('X-Firebase-AppCheck');
      if (!token) throw new HttpError(401, 'Update Arthouse and try again.', { reason: 'no-app-check' });
      try { await verifyApp(token); } catch (cause) { throw new HttpError(401, 'Update Arthouse and try again.', { reason: 'bad-app-check', cause }); }
    }
    const [, token] = /^Bearer ([\w.-]{20,4000})$/.exec(req.get('Authorization') ?? '') ?? [];
    if (!token) throw new HttpError(401, 'Close Arthouse and open it again.', { reason: 'no-sign-in' });
    let uid;
    try { uid = await verifyUser(token); } catch (cause) { throw new HttpError(401, 'Close Arthouse and open it again.', { reason: 'bad-sign-in', cause }); }
    note({ uid });
    return uid;
  };
}
