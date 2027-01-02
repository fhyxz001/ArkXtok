/**
 * 全局视觉规范：颜色、字号、圆角、间距。
 *
 * 普通页面用 COLOR_* 资源色，深浅主题自动切换，取值在 resources/base 与 resources/dark 的 color.json。
 * 视频画面上的文字和浮层始终压在黑底上，用 VIDEO_* 与 COLOR_WHITE_* 固定色，不随主题变化。
 * 黑白灰分层级，红色只用于动作，青色只用于播放与下载反馈；数值与 Android 版一致。
 */

// —— 随主题变化 ——

/** 页面底色 */
export const COLOR_BG: Resource = $r('app.color.bg');
/** 面板、弹层底色 */
export const COLOR_RAISED: Resource = $r('app.color.raised');
/** 卡片底色 */
export const COLOR_CARD: Resource = $r('app.color.card');
/** 输入框、筛选片等控件底色 */
export const COLOR_FILL: Resource = $r('app.color.fill');
export const COLOR_FILL_HI: Resource = $r('app.color.fill_high');
/** 列表行按下时的底色 */
export const COLOR_FILL_PRESS: Resource = $r('app.color.fill_press');
export const COLOR_BORDER: Resource = $r('app.color.line');
export const COLOR_BORDER_STRONG: Resource = $r('app.color.line_strong');
/** 正文与标题 */
export const COLOR_INK: Resource = $r('app.color.ink');
/** 次级文字 */
export const COLOR_MUTED: Resource = $r('app.color.ink_soft');
/** 占位、时间等最弱的文字 */
export const COLOR_FAINT: Resource = $r('app.color.ink_faint');
/** 反色文字，用在 COLOR_INK 底色的选中片上 */
export const COLOR_INK_INVERSE: Resource = $r('app.color.ink_inverse');
/** 主按钮底色 */
export const COLOR_ACCENT: Resource = $r('app.color.accent');
/** 主按钮上的文字 */
export const COLOR_ON_ACCENT: Resource = $r('app.color.on_accent');
/** 红色文字：比按钮底色更易读 */
export const COLOR_ACCENT_INK: Resource = $r('app.color.accent_ink');
/** 选中行、红色提示的浅底 */
export const COLOR_ACCENT_TINT: Resource = $r('app.color.accent_tint');
/** 进度与成功反馈 */
export const COLOR_FEEDBACK: Resource = $r('app.color.feedback');
/** 删除等危险操作的文字 */
export const COLOR_DANGER: Resource = $r('app.color.danger');
/** 底部导航底色 */
export const COLOR_TAB_BAR: Resource = $r('app.color.tab_bar');
/** 骨架屏底色与扫光 */
export const COLOR_SKELETON: Resource = $r('app.color.skeleton');
export const COLOR_SKELETON_LIGHT: Resource = $r('app.color.skeleton_light');

// —— 固定色：视频画面与品牌 ——

export const COLOR_HEART: string = '#FE2C55';
export const COLOR_CYAN: string = '#25F4EE';
export const COLOR_GOLD: string = '#FFC83D';
export const COLOR_WHITE: string = '#FFFFFF';
/** 白 82%：视频浮层上的次级文字 */
export const COLOR_WHITE_82: string = '#D1FFFFFF';
/** 白 68%：底部导航未选中态 */
export const COLOR_WHITE_68: string = '#ADFFFFFF';
/** 白 30%：进度条轨道 */
export const COLOR_WHITE_30: string = '#4DFFFFFF';
/** 黑 35%：视频上的半透明控件底 */
export const COLOR_SCRIM: string = '#59000000';
/** 黑 75%：视频上的提示气泡底 */
export const COLOR_SCRIM_DEEP: string = '#BF000000';
export const VIDEO_BG: string = '#000000';
/** 首页底部导航底色，深浅主题都是深色 */
export const VIDEO_BAR: string = '#161616';
/** 视频画面上文字的阴影。半径与偏移的单位是 px，不是 vp */
export const VIDEO_TEXT_SHADOW: ShadowOptions = { radius: 14, color: '#99000000', offsetX: 0, offsetY: 2 };
/** 没有封面时的占位底色 */
export const VIDEO_PLACEHOLDER: string = '#141820';

// —— 字号（fp）——

export const FONT_HEADLINE: number = 22;
export const FONT_TITLE_LARGE: number = 20;
/** 视频作者名、顶部频道 */
export const FONT_CHANNEL: number = 18;
export const FONT_TITLE: number = 16;
export const FONT_BODY: number = 15;
export const FONT_LABEL: number = 14;
export const FONT_SMALL: number = 12;
/** 底部导航、角标 */
export const FONT_TINY: number = 11;

// —— 圆角与间距（vp）——

export const RADIUS_TAG: number = 4;
/** 封面、输入框、按钮 */
export const RADIUS_COVER: number = 8;
export const RADIUS_CARD: number = 12;
/** 底部面板顶角 */
export const RADIUS_SHEET: number = 16;
export const RADIUS_PILL: number = 999;

export const PAGE_GUTTER: number = 16;
/** 可点击区域的最小边长 */
export const TOUCH_SIZE: number = 48;
/** 底部导航高度，不含系统导航条 */
export const TAB_BAR_HEIGHT: number = 50;
/** 二级页面标题栏高度 */
export const HEADER_HEIGHT: number = 52;
