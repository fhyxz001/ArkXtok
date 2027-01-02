/**
 * 应用上下文。EntryAbility.onCreate 最先设置，之后任何服务都可以取用。
 */
import { common } from '@kit.AbilityKit';

class ContextHolder {
  current: common.UIAbilityContext | null = null;
}

const holder: ContextHolder = new ContextHolder();

export function initAppContext(context: common.UIAbilityContext): void {
  holder.current = context;
}

export function appContext(): common.UIAbilityContext {
  if (holder.current === null) {
    throw new Error('应用尚未初始化');
  }
  return holder.current;
}