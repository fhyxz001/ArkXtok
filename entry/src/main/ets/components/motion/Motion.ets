import { curves } from '@kit.ArkUI';

/**
 * 全局动效参数。所有页面只用这里的时长、曲线和转场，不各写一套。
 * 约定：出现用 EASE_OUT，消失更快；可被打断的跟手效果用弹簧；循环动画只用在加载反馈上。
 */

// —— 时长（ms）——

/** 颜色、透明度等状态切换 */
export const DUR_FAST: number = 140;
export const DUR_NORMAL: number = 220;
/** 面板、页面 */
export const DUR_SLOW: number = 300;
/** 封面共享元素 */
export const DUR_SHARED: number = 320;

// —— 曲线 ——

/** 快起慢停，适合出现与位移 */
export const EASE_OUT = curves.cubicBezierCurve(0.22, 1, 0.36, 1);
/** 两端都缓，适合循环往复 */
export const EASE_IN_OUT = curves.cubicBezierCurve(0.45, 0, 0.55, 1);
/** 有回弹：点赞、角标、图标弹出 */
export const SPRING_POP = curves.springMotion(0.36, 0.55);
/** 几乎不回弹：指示条、面板落位 */
export const SPRING_SETTLE = curves.springMotion(0.38, 0.86);
/** 跟手：手指拖动过程中使用 */
export const SPRING_FOLLOW = curves.responsiveSpringMotion();

// —— 按压回弹，用法 .clickEffect(PRESS_ICON) ——

/** 图标按钮、操作栏 */
export const PRESS_ICON: ClickEffect = { level: ClickEffectLevel.LIGHT, scale: 0.84 };
/** 文字按钮、筛选片 */
export const PRESS_BUTTON: ClickEffect = { level: ClickEffectLevel.MIDDLE, scale: 0.95 };
/** 封面卡片、列表行 */
export const PRESS_CARD: ClickEffect = { level: ClickEffectLevel.HEAVY, scale: 0.97 };

// —— 出现与消失，用法 .transition(FADE) ——

export const FADE: TransitionEffect =
  TransitionEffect.OPACITY.animation({ duration: DUR_NORMAL, curve: EASE_OUT });

/** 视频浮层：进出都更快，不拖慢操作 */
export const FADE_FAST: TransitionEffect =
  TransitionEffect.OPACITY.animation({ duration: DUR_FAST, curve: EASE_OUT });

/** 从下方 24vp 浮起 */
export const RISE: TransitionEffect =
  TransitionEffect.asymmetric(
    TransitionEffect.OPACITY.animation({ duration: DUR_SLOW, curve: EASE_OUT })
      .combine(TransitionEffect.translate({ y: 24 })),
    TransitionEffect.OPACITY.animation({ duration: DUR_FAST, curve: EASE_OUT })
  );

/** 从上方落下，用于顶部提示气泡 */
export const DROP: TransitionEffect =
  TransitionEffect.OPACITY.animation({ duration: DUR_NORMAL, curve: EASE_OUT })
    .combine(TransitionEffect.translate({ y: -16 }));

/** 弹出：暂停图标、角标、选中勾 */
export const POP: TransitionEffect =
  TransitionEffect.asymmetric(
    TransitionEffect.OPACITY.animation({ duration: DUR_FAST, curve: EASE_OUT })
      .combine(TransitionEffect.scale({ x: 1.5, y: 1.5 }).animation({ curve: SPRING_POP })),
    TransitionEffect.OPACITY.animation({ duration: DUR_FAST, curve: EASE_OUT })
      .combine(TransitionEffect.scale({ x: 0.8, y: 0.8 }))
  );

/** 底部栏滑入滑出，与底部导航、多选操作栏的切换一致 */
export const SLIDE_BOTTOM: TransitionEffect =
  TransitionEffect.move(TransitionEdge.BOTTOM).animation({ duration: DUR_NORMAL, curve: EASE_OUT })
    .combine(TransitionEffect.OPACITY);

/**
 * 列表项依次浮起。只错开前 12 项，往后滚动出现的内容不再等待。
 * 用法：ForEach / LazyForEach 的子项 .transition(staggerRise(index))
 */
export function staggerRise(index: number): TransitionEffect {
  const delay: number = index > 0 && index < 12 ? index * 32 : 0;
  return TransitionEffect.asymmetric(
    TransitionEffect.OPACITY.animation({ duration: DUR_SLOW, curve: EASE_OUT, delay: delay })
      .combine(TransitionEffect.translate({ y: 20 })),
    TransitionEffect.OPACITY.animation({ duration: DUR_FAST, curve: EASE_OUT })
  );
}
