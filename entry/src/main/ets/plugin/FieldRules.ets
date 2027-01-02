/**
 * 执行插件的取值规则：从一条原始数据里取出文本，再按规则匹配、替换和解码。
 * 纯逻辑，不依赖系统 Kit。
 */
import { safeId } from '../common/MediaRules';
import { FieldRule, JsonRecord } from './PluginSpec';
import { SafeMatch, SafeRegex, StepBudget } from './SafeRegex';

/** 单个字段最多保留的字符数 */
const MAX_TEXT: number = 8192;
const MAX_CACHED_PATTERNS: number = 200;

const compiled: Map<string, SafeRegex> = new Map<string, SafeRegex>();

/** 编译并缓存；插件导入时已校验过，这里不会再出现语法错误 */
export function pluginRegex(pattern: string, flags: string): SafeRegex {
  const key: string = `${flags}/${pattern}`;
  let regex: SafeRegex | undefined = compiled.get(key);
  if (regex === undefined) {
    if (compiled.size >= MAX_CACHED_PATTERNS) {
      compiled.clear();
    }
    regex = SafeRegex.compile(pattern, flags);
    compiled.set(key, regex);
  }
  return regex;
}

/** 按点分隔路径取值，任一层缺失返回 undefined */
export function valueAtPath(root: Object, path: string): Object | undefined {
  if (path.length === 0) {
    return root;
  }
  let current: Object | undefined | null = root;
  for (const part of path.split('.')) {
    if (current === undefined || current === null || typeof current !== 'object' || Array.isArray(current)) {
      return undefined;
    }
    const record: JsonRecord = current as JsonRecord;
    // 只读自身字段，避免 constructor、__proto__ 之类的路径取到内部对象。
    current = Object.keys(record).includes(part) ? record[part] : undefined;
  }
  return current === null ? undefined : current;
}

/** 字符串与数字转成文本，其余类型一律视为没有值 */
export function textOf(value: Object | undefined): string {
  if (typeof value === 'string') {
    return value.trim().substring(0, MAX_TEXT);
  }
  if (typeof value === 'number' && Number.isFinite(value)) {
    return `${value}`;
  }
  return '';
}

/** 一条原始数据，以及已经算出的字段（以 @ 开头引用） */
export class RuleContext {
  private readonly raw: Object;
  private readonly budget: StepBudget;
  private readonly known: Map<string, string> = new Map<string, string>();

  constructor(raw: Object, budget: StepBudget) {
    this.raw = raw;
    this.budget = budget;
  }

  set(name: string, value: string): void {
    this.known.set(name, value);
  }

  value(path: string): string {
    if (path.startsWith('@')) {
      const known: string | undefined = this.known.get(path.substring(1));
      return known === undefined ? '' : known;
    }
    return textOf(valueAtPath(this.raw, path));
  }

  /** 依次尝试规则，返回第一个被 accept 接受的非空值 */
  first(rules: FieldRule[], accept: (value: string) => boolean): string {
    for (const rule of rules) {
      const value: string = this.apply(rule);
      if (value.length > 0 && accept(value)) {
        return value;
      }
    }
    return '';
  }

  private apply(rule: FieldRule): string {
    if (rule.requires.length > 0 && this.value(rule.requires).length === 0) {
      return '';
    }
    let value: string = rule.template.length > 0 ? this.expand(rule.template) : this.value(rule.from);
    if (value.length === 0) {
      return '';
    }
    if (rule.match.length > 0) {
      const match: SafeMatch | null = pluginRegex(rule.match, rule.flags).exec(value, 0, this.budget);
      if (match === null) {
        return '';
      }
      if (rule.output.length > 0) {
        value = rule.output.replace(new RegExp('\\{(\\d{1,2})\\}', 'g'), (_all: string, index: string): string => {
          const group: string | undefined = match.groups[Number(index)];
          return group === undefined ? '' : group;
        });
      } else {
        value = match.groups.length > 1 ? match.groups[1] : match.groups[0];
      }
    }
    if (rule.remove.length > 0) {
      const match: SafeMatch | null = pluginRegex(rule.remove, rule.flags).exec(value, 0, this.budget);
      if (match !== null) {
        value = value.substring(0, match.index) + value.substring(match.end);
      }
    }
    if (rule.decode === 'html') {
      value = decodeHtml(value);
    } else if (rule.decode === 'json') {
      value = decodeJsonText(value);
    }
    if (rule.upgrade && value.toLowerCase().startsWith('http://')) {
      value = `https://${value.substring(7)}`;
    }
    return rule.safe ? safeId(value) : value.trim();
  }

  /** 任一占位符没有值时返回空字符串 */
  private expand(template: string): string {
    let missing: boolean = false;
    const out: string = template.replace(new RegExp('\\{([^{}]{1,200})\\}', 'g'), (_all: string, path: string): string => {
      const value: string = this.value(path);
      if (value.length === 0) {
        missing = true;
      }
      return value;
    });
    return missing ? '' : out;
  }
}

/** 常见 HTML 实体；&amp; 最后处理，避免二次解码 */
export function decodeHtml(text: string): string {
  return text
    .replace(new RegExp('&#(\\d{1,7});', 'g'), (all: string, code: string): string => codePoint(Number(code), all))
    .replace(new RegExp('&#[xX]([0-9a-fA-F]{1,6});', 'g'),
      (all: string, code: string): string => codePoint(parseInt(code, 16), all))
    .replace(new RegExp('&lt;', 'g'), '<')
    .replace(new RegExp('&gt;', 'g'), '>')
    .replace(new RegExp('&quot;', 'g'), '"')
    .replace(new RegExp('&apos;', 'g'), '\'')
    .replace(new RegExp('&nbsp;', 'g'), ' ')
    .replace(new RegExp('&amp;', 'g'), '&');
}

function codePoint(code: number, fallback: string): string {
  return code >= 32 && code <= 0x10ffff && !(code >= 0xd800 && code <= 0xdfff) ? String.fromCodePoint(code) : fallback;
}

/** 还原 JSON 字符串里的转义，例如 \/ 与 \u0026 */
function decodeJsonText(text: string): string {
  try {
    const value: Object = JSON.parse(`"${text}"`) as Object;
    return typeof value === 'string' ? value : text;
  } catch (e) {
    return text;
  }
}
