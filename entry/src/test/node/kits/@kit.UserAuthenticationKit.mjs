/** status 为 PIN 查询要抛出的错误码，0 表示可用；result 为验证结果 */
export const authTest = { status: 0, result: 12500000, asked: 0 };
export const userAuth = {
  UserAuthType: { PIN: 1, FACE: 2, FINGERPRINT: 4 },
  AuthTrustLevel: { ATL1: 10000 },
  UserAuthResultCode: { SUCCESS: 12500000, CANCELED: 12500003, LOCKED: 12500009 },
  getAvailableStatus(type) {
    const code = type === 1 ? authTest.status : 12500010;
    if (code !== 0) throw Object.assign(new Error('auth'), { code });
  },
  getUserAuthInstance(param) {
    if (param.authType.length === 0) throw Object.assign(new Error('param'), { code: 401 });
    let handler = null;
    return {
      on(_type, callback) { handler = callback; },
      off() { handler = null; },
      start() { authTest.asked++; setTimeout(() => handler.onResult({ result: authTest.result }), 0); }
    };
  }
};
