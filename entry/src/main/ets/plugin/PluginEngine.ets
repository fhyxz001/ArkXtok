/**
 * 插件引擎的网络部分：按插件配置请求一页数据。
 * 纯逻辑（拼 URL / 解析 / 映射）在 PluginMapping.ets。
 */
import { http } from '@kit.NetworkKit';
import { PluginSpec } from './PluginSpec';
import { buildRequestUrl, PageQuery, PageResult, parsePage } from './PluginMapping';

const CONNECT_TIMEOUT_MS: number = 10000;
const READ_TIMEOUT_MS: number = 20000;

/** 通用 GET 文本请求；非 200 抛 Error */
export async function fetchText(url: string, headers: Record<string, string>): Promise<string> {
  const request: http.HttpRequest = http.createHttp();
  try {
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: headers,
      expectDataType: http.HttpDataType.STRING,
      usingCache: false,
      connectTimeout: CONNECT_TIMEOUT_MS,
      readTimeout: READ_TIMEOUT_MS
    };
    const response: http.HttpResponse = await request.request(url, options);
    if (response.responseCode < 200 || response.responseCode >= 300) {
      throw new Error(`请求失败（HTTP ${response.responseCode}）`);
    }
    const body: string = typeof response.result === 'string' ? response.result : '';
    if (body.length === 0) {
      throw new Error('接口返回空响应');
    }
    return body;
  } finally {
    request.destroy();
  }
}

/** 按插件请求一页视频列表 */
export async function fetchPage(plugin: PluginSpec, query: PageQuery): Promise<PageResult> {
  const url: string = buildRequestUrl(plugin, query);
  const body: string = await fetchText(url, plugin.request.headers);
  return parsePage(plugin, body, query.page);
}
