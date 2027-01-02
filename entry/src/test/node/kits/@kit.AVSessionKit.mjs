/** 系统只允许应用同时存在一个会话 */
export const castTest = { created: 0, alive: 0 };
export const avSession = {
  ProtocolType: { TYPE_CAST_PLUS_STREAM: 2, TYPE_DLNA: 4 },
  PlaybackState: { PLAYBACK_STATE_PLAY: 2, PLAYBACK_STATE_PAUSE: 3 },
  ConnectionState: { STATE_CONNECTING: 0, STATE_CONNECTED: 1, STATE_DISCONNECTED: 6 },
  AVCastCategory: { CATEGORY_LOCAL: 0, CATEGORY_REMOTE: 1 },
  async createAVSession() {
    if (castTest.alive > 0) throw new Error('session exists');
    castTest.created++;
    castTest.alive++;
    await new Promise((resolve) => setTimeout(resolve, 5));
    return { on() {}, async activate() {}, async setAVMetadata() {}, async setAVPlaybackState() {}, async destroy() { castTest.alive--; } };
  }
};
