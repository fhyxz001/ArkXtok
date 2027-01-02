import { vibrator } from '@kit.SensorServiceKit';

/**
 * 轻触感反馈。设备不支持或没有振动权限时静默跳过，不影响操作本身。
 * 需要 ohos.permission.VIBRATE。
 */
export class Haptics {
  private static lastAt: number = 0;

  /** 选中、切换页签、进度条跨过刻度 */
  static tick(): void {
    Haptics.play('haptic.effect.sharp', 40);
  }

  /** 点赞、收藏、关注成功 */
  static pop(): void {
    Haptics.play('haptic.effect.soft', 80);
  }

  /** 进入长按倍速、多选、锁定 */
  static heavy(): void {
    Haptics.play('haptic.effect.hard', 80);
  }

  /** minGap：两次触感的最小间隔，避免拖动时连续震动 */
  private static play(effectId: string, minGap: number): void {
    const now: number = Date.now();
    if (now - Haptics.lastAt < minGap) {
      return;
    }
    Haptics.lastAt = now;
    try {
      if (!vibrator.isSupportEffectSync(effectId)) {
        return;
      }
      vibrator.startVibration({ type: 'preset', effectId: effectId, count: 1 }, { id: 0, usage: 'touch' })
        .catch(() => {
        });
    } catch (e) {
      // 设备没有马达。
    }
  }
}
