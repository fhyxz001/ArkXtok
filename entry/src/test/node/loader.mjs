/**
 * 让 Node 直接加载 .ets：剥离类型、去掉 V2 装饰器、把 @kit.* 换成 kits/ 下的假实现。
 * 只用 Node 自带能力。它不做类型检查，也不是鸿蒙编译。
 */
import { readFileSync, existsSync } from 'node:fs';
import { registerHooks, stripTypeScriptTypes } from 'node:module';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const typeNames = new Map();

/** 只作为类型存在的导出名，运行时没有对应的值 */
function exportedTypes(file) {
  if (!typeNames.has(file)) {
    const source = readFileSync(file, 'utf8');
    typeNames.set(file, new Set([...source.matchAll(/^export (?:interface|type) (\w+)/gm)].map((m) => m[1])));
  }
  return typeNames.get(file);
}

function target(specifier, parentFile) {
  if (specifier.startsWith('@kit.')) {
    return join(here, 'kits', `${specifier}.mjs`);
  }
  if (specifier.startsWith('.')) {
    const base = join(dirname(parentFile), specifier);
    return existsSync(`${base}.ets`) ? `${base}.ets` : base;
  }
  return null;
}

/** 假 Kit 里没有的名字（BusinessError、Want 等）只作为类型使用 */
function kitValues(file) {
  const source = existsSync(file) ? readFileSync(file, 'utf8') : '';
  return new Set([...source.matchAll(/^export (?:const|class|function|async function) (\w+)/gm)].map((m) => m[1]));
}

export function transpile(source, file) {
  const withoutTypes = source.replace(/^import \{([^}]*)\} from '([^']+)';/gm, (line, names, specifier) => {
    const path = target(specifier, file);
    if (path === null) {
      return line;
    }
    const isKit = specifier.startsWith('@kit.');
    const known = isKit ? kitValues(path) : exportedTypes(path);
    const kept = names.split(',').map((n) => n.trim()).filter((n) => n.length > 0 && known.has(n) === isKit);
    // 保留换行，报错行号才对得上。
    const padding = '\n'.repeat(line.split('\n').length - 1);
    return kept.length > 0 ? `import { ${kept.join(', ')} } from '${specifier}';${padding}` : padding;
  });
  const plain = withoutTypes
    .replace(/^@ObservedV2\s*$/gm, '')
    .replace(/^ *@(?:Monitor|Computed)\b.*$/gm, '')
    .replace(/^(\s*)@Trace /gm, '$1');
  return stripTypeScriptTypes(plain, { mode: 'transform', sourceUrl: file });
}

registerHooks({
  resolve(specifier, context, next) {
    if (context.parentURL?.startsWith('file:')) {
      const path = target(specifier, fileURLToPath(context.parentURL));
      if (path !== null && (path.endsWith('.ets') || specifier.startsWith('@kit.'))) {
        return { url: pathToFileURL(path).href, format: 'module', shortCircuit: true };
      }
    }
    return next(specifier, context);
  },
  load(url, context, next) {
    if (!url.endsWith('.ets')) {
      return next(url, context);
    }
    const file = fileURLToPath(url);
    return { format: 'module', shortCircuit: true, source: transpile(readFileSync(file, 'utf8'), file) };
  }
});

/** 按相对 ets 目录的路径加载模块，例如 load('plugin/PluginSpec') */
export function load(path) {
  return import(pathToFileURL(join(here, '../../main/ets', `${path}.ets`)).href);
}

export function fixture(name) {
  return readFileSync(join(here, 'fixtures', name), 'utf8');
}