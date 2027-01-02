/**
 * 「我的 NAS」：用户只填一次局域网 IP，Xtok 服务、WebDAV 与 OpenList 共用它。
 * 端口自动探测；配对后再用服务端给出的端口和路径校正。改 IP 时全部连接一起更新。
 *
 * 账号与令牌只发给用户确认过的地址：探测本身不带账号，认出对应的服务后才会登录。
 */
import { socket } from '@kit.NetworkKit';
import { AppError, ErrorKind, errorText } from '../common/AppError';
import { CancelToken, forEachLimit } from '../common/Async';
import { randomUuid } from '../common/Hash';
import { asObject, JsonObject, readFlag, readText } from '../common/Json';
import { notices } from '../common/Notices';
import { isLanHost } from '../common/Url';
import { PrefStore } from '../data/Prefs';
import { loadSecret, removeSecret, saveSecret } from '../data/Secrets';
import {
  NasCandidate, NasConnection, NasProfile, NasServiceConfig, NasServiceKind, NasServiceState, PairRequest, ProbeStatus
} from '../model/Nas';
import { NasCapabilities } from '../model/NasCodec';
import {
  accountOf, cleanBasePath, commonPorts, connectionOf, copyProfile, copyService, decodeProfile, defaultService,
  encodeProfile, HostInput, isPairCode, lanCandidates, NAS_KINDS, nasKindLabel, newProfile, parseHostInput,
  parsePairLink, PortChoice, serviceConfig, serviceOrigin, withService, XTOK_PORT
} from '../model/NasSetup';
import { nasApi, NasCall, nasGet, nasPost } from './NasApi';
import { FileProbe, openNasClient, probeFileService } from './NasClients';
import { nasServer } from './NasServer';
import { LanAddress, network } from './Network';
import { systemBridge } from './SystemBridge';

const SHARED: string = 'shared';
const SCAN_WORKERS: number = 32;
const SCAN_PORTS: number[] = [XTOK_PORT, 5005, 5244];
/** 距上次探测超过这个时间，回到前台时重新探测 */
const STALE_MS: number = 5 * 60 * 1000;

interface Hello {
  name: string;
  enabled: boolean;
  pairing: boolean;
  /** 没有 /hello 的旧版服务端 */
  legacy: boolean;
}

/** 用配对码换到的令牌 */
interface PairGrant {
  token: string;
  deviceId: string;
}

@ObservedV2
export class NasHub {
  /** null 表示还没有设置 */
  @Trace profile: NasProfile | null = null;
  @Trace loaded: boolean = false;
  /** 固定顺序：Xtok、WebDAV、OpenList、SMB */
  @Trace services: NasServiceState[] = [];
  @Trace probing: boolean = false;
  /** 局域网自动查找 */
  @Trace scanning: boolean = false;
  @Trace scanDone: number = 0;
  @Trace scanTotal: number = 0;
  /** 找到一台就追加一台 */
  @Trace candidates: NasCandidate[] = [];
  /** 扫码或外部链接带来的配对请求；界面弹出确认页，处理后置为 null */
  @Trace pendingPair: PairRequest | null = null;
  /** 已保存共用账号的密码（不代表密码正确） */
  @Trace hasPassword: boolean = false;

  private token: string = '';
  /** SHARED 或服务种类 → 密码 */
  private readonly passwords: Map<string, string> = new Map<string, string>();
  /** 曾经连接成功的文件服务：端口与路径不再被猜测覆盖，离线时也保留连接 */
  private settled: NasServiceKind[] = [];
  private generation: number = 0;
  private probedAt: number = 0;
  private scanToken: CancelToken | null = null;
  private readonly store: PrefStore = new PrefStore('arkxtok_nas');
  private readonly listeners: (() => void)[] = [];

  /** 启动时调用一次；读取完成后在后台探测 */
  async start(): Promise<void> {
    nasApi.setUnauthorizedHandler((): void => this.tokenRejected());
    const profile: NasProfile | null = decodeProfile(asObject(this.store.json('profile')));
    if (profile !== null) {
      const saved: string = this.store.text('settled', '');
      this.settled = NAS_KINDS.filter((kind: NasServiceKind): boolean => saved.split(',').includes(kind));
      try {
        this.token = await loadSecret('nas.token', this.binding(profile, 'token'));
        for (const slot of this.passwordSlots(profile)) {
          this.passwords.set(slot, await loadSecret(`nas.password.${slot}`, this.passwordBinding(profile, slot)));
        }
      } catch (e) {
        notices.show(errorText(e as Object, '无法读取已保存的 NAS 密码'));
      }
      if (profile.paired && this.token.length === 0) {
        profile.paired = false;
      }
      this.publish(profile);
      this.connectApi(profile);
    }
    this.loaded = true;
    this.changed();
    network.onChange((): void => this.probeQuietly());
    this.probeQuietly();
  }

  /** 连接列表变化时回调 */
  onChange(listener: () => void): void {
    this.listeners.push(listener);
  }

  onForeground(): void {
    if (Date.now() - this.probedAt > STALE_MS) {
      this.probeQuietly();
    }
  }

  /** 可以浏览的文件连接，供 nasFiles 使用 */
  connections(): NasConnection[] {
    const profile: NasProfile | null = this.profile;
    if (profile === null) {
      return [];
    }
    return [NasServiceKind.WEBDAV, NasServiceKind.OPENLIST].map((kind: NasServiceKind): NasServiceConfig =>
      serviceConfig(profile, kind))
      .filter((config: NasServiceConfig): boolean => config.enabled && this.settled.includes(config.kind))
      .map((config: NasServiceConfig): NasConnection => connectionOf(profile, config, this.passwordFor(config)));
  }

  /** 检查输入的地址，合法返回空字符串，否则返回原因 */
  checkHost(input: string): string {
    return parseHostInput(input).error;
  }

  /** 保存地址并探测全部服务。修改地址时保留配对、账号、历史与离线缓存 */
  async connect(host: string): Promise<void> {
    const input: HostInput = parseHostInput(host);
    if (input.error.length > 0) {
      throw new AppError(ErrorKind.FORMAT, input.error);
    }
    let next: NasProfile = this.withHost(input.host);
    if (input.port > 0) {
      next = withService(next, this.xtokConfig(input.port, input.tls));
    } else if (serviceConfig(next, NasServiceKind.XTOK).tls && this.profile !== null && this.profile.host !== input.host) {
      // 从 HTTPS 域名换回局域网 IP，原来的端口与协议不再适用。
      next = withService(next, defaultService(NasServiceKind.XTOK));
    }
    await this.save(next);
    await this.probe();
  }

  /** 重新探测；下拉刷新或网络变化时调用。不会抛错，结果在 services */
  async probe(): Promise<void> {
    const profile: NasProfile | null = this.profile;
    if (profile === null) {
      return;
    }
    const generation: number = ++this.generation;
    this.probing = true;
    this.probedAt = Date.now();
    for (const kind of NAS_KINDS) {
      this.report(kind, serviceConfig(profile, kind).enabled ? ProbeStatus.PROBING : ProbeStatus.IDLE,
        serviceConfig(profile, kind).enabled ? '' : '已停用');
    }
    this.report(NasServiceKind.SMB, ProbeStatus.UNSUPPORTED, '鸿蒙系统没有提供 SMB 客户端');
    try {
      await Promise.all([this.probeXtok(generation), this.probeFiles(NasServiceKind.WEBDAV, generation),
        this.probeFiles(NasServiceKind.OPENLIST, generation)]);
    } finally {
      if (generation === this.generation) {
        this.probing = false;
      }
    }
  }

  // ── 自动查找 ──

  /** 在当前 Wi-Fi 网段内查找，结果写入 candidates */
  async scan(): Promise<void> {
    this.cancelScan();
    const lan: LanAddress | null = network.lanAddress();
    const hosts: string[] = lan === null ? [] : lanCandidates(lan.address, lan.prefixLength);
    if (hosts.length === 0) {
      throw new AppError(ErrorKind.NETWORK, '请先连接 NAS 所在的 Wi-Fi');
    }
    const token: CancelToken = new CancelToken();
    this.scanToken = token;
    this.candidates = [];
    this.scanDone = 0;
    this.scanTotal = hosts.length;
    this.scanning = true;
    try {
      await forEachLimit(hosts, SCAN_WORKERS, async (host: string): Promise<void> => {
        if (token.canceled) {
          return;
        }
        const found: NasCandidate | null = await this.inspect(host);
        if (token.canceled) {
          return;
        }
        this.scanDone++;
        if (found !== null) {
          this.candidates = this.candidates.concat([found]);
        }
      });
    } finally {
      if (this.scanToken === token) {
        this.scanToken = null;
        this.scanning = false;
      }
    }
  }

  cancelScan(): void {
    if (this.scanToken !== null) {
      this.scanToken.cancel();
      this.scanToken = null;
    }
    this.scanning = false;
  }

  /** 先确认端口开放，再确认确实是对应的服务；不是 NAS 的设备不会出现 */
  private async inspect(host: string): Promise<NasCandidate | null> {
    const open: boolean[] = await Promise.all(SCAN_PORTS.map((port: number): Promise<boolean> => portOpen(host, port)));
    const kinds: NasServiceKind[] = [];
    let name: string = host;
    let pairing: boolean = false;
    if (open[0]) {
      const hello: Hello | null = await this.hello(serviceOrigin(host, XTOK_PORT, false));
      if (hello !== null) {
        kinds.push(NasServiceKind.XTOK);
        name = hello.name.length > 0 ? hello.name : host;
        pairing = hello.pairing;
      }
    }
    for (const kind of [NasServiceKind.WEBDAV, NasServiceKind.OPENLIST]) {
      if (open[kind === NasServiceKind.WEBDAV ? 1 : 2]) {
        const result: FileProbe = await probeFileService(kind, host, commonPorts(kind)[0].port, false, 2000);
        if (result === FileProbe.OPEN || result === FileProbe.LOCKED) {
          kinds.push(kind);
        }
      }
    }
    return kinds.length === 0 ? null : { host: host, name: name, kinds: kinds, pairing: pairing };
  }

  // ── 配对 ──

  /** 解析二维码或链接；不是有效的配对链接返回 null */
  parsePairLink(text: string): PairRequest | null {
    return parsePairLink(text);
  }

  /** 用户确认目标地址后调用。配对成功才切换过去；失败时原来的地址、配对与账号都不变，也不会发给新地址 */
  async acceptPair(request: PairRequest): Promise<void> {
    const before: NasProfile | null = this.profile;
    const next: NasProfile = withService(this.withHost(request.host), this.xtokConfig(request.port, request.tls));
    if (before === null) {
      // 首次设置先保存地址，配对码错误时可以直接重新输入。
      await this.save(next);
    }
    try {
      const grant: PairGrant = await this.exchangeCode(next, request.code);
      if (before !== null && before.host !== request.host && !isLanHost(request.host)) {
        // 换到公网主机时不沿用原来的 NAS 密码。
        this.passwords.clear();
      }
      await this.adoptToken(next, grant.token, grant.deviceId);
    } finally {
      // 配对码错误时其他服务也要显示结果。
      this.probeQuietly();
    }
  }

  /** 6 位配对码。失败抛 AppError，message 说明是码错误、过期还是次数过多 */
  async pair(code: string): Promise<void> {
    const profile: NasProfile | null = this.profile;
    if (profile === null) {
      throw new AppError(ErrorKind.MISSING, '请先填写 NAS 地址');
    }
    const grant: PairGrant = await this.exchangeCode(profile, code);
    await this.adoptToken(profile, grant.token, grant.deviceId);
  }

  private async exchangeCode(profile: NasProfile, code: string): Promise<PairGrant> {
    if (!isPairCode(code)) {
      throw new AppError(ErrorKind.FORMAT, '配对码是 6 位数字');
    }
    const base: string = this.xtokOrigin(profile);
    await this.requireXtok(base);
    const body: Record<string, Object> = { 'code': code, 'device': systemBridge.deviceName(), 'platform': 'harmony' };
    const call: NasCall = nasPost('/pair', body);
    call.isPublic = true;
    const reply: JsonObject = await nasApi.callAt(base, call);
    const token: string = readText(reply, 'token', 300);
    if (token.length === 0) {
      throw new AppError(ErrorKind.FORMAT, 'NAS 没有返回配对结果，请更新服务端');
    }
    return { token: token, deviceId: readText(reply, 'device_id', 80) };
  }

  /** 使用服务端环境变量里的访问密钥（旧版服务端没有配对码） */
  async useToken(token: string): Promise<void> {
    const profile: NasProfile | null = this.profile;
    if (profile === null) {
      throw new AppError(ErrorKind.MISSING, '请先填写 NAS 地址');
    }
    if (!new RegExp('^[\\x21-\\x7e]{24,300}$').test(token)) {
      throw new AppError(ErrorKind.FORMAT, '访问密钥至少 24 位，且只包含英文、数字和符号');
    }
    const base: string = this.xtokOrigin(profile);
    await this.requireXtok(base);
    try {
      await nasApi.callAt(base, nasGet('/capabilities'), token);
    } catch (e) {
      throw e instanceof AppError && e.kind === ErrorKind.AUTH ?
        new AppError(ErrorKind.AUTH, '访问密钥不正确', false, e.status) : e as Error;
    }
    await this.adoptToken(profile, token, '');
  }

  /** 解除配对，保留地址与文件连接 */
  async unpair(): Promise<void> {
    const profile: NasProfile | null = this.profile;
    if (profile === null) {
      return;
    }
    await this.forgetToken(profile);
    this.probeQuietly();
  }

  // ── 账号 ──

  /** 保存共用账号并重新校验 WebDAV / OpenList。password 为空表示不修改 */
  async setAccount(username: string, password: string, remember: boolean): Promise<void> {
    const current: NasProfile | null = this.profile;
    if (current === null) {
      throw new AppError(ErrorKind.MISSING, '请先填写 NAS 地址');
    }
    if (password.length === 0 && username !== current.username) {
      throw new AppError(ErrorKind.FORMAT, '更换用户名后需要重新输入密码');
    }
    const next: NasProfile = copyProfile(current);
    next.username = username;
    next.rememberPassword = remember;
    if (password.length > 0) {
      this.passwords.set(SHARED, password);
    }
    await this.save(next);
    const generation: number = this.generation;
    await Promise.all([this.probeFiles(NasServiceKind.WEBDAV, generation),
      this.probeFiles(NasServiceKind.OPENLIST, generation)]);
    const shared: NasServiceState[] = this.services.filter((item: NasServiceState): boolean =>
      (item.kind === NasServiceKind.WEBDAV || item.kind === NasServiceKind.OPENLIST) && !item.config.ownAccount);
    const failed: NasServiceState | undefined =
      shared.find((item: NasServiceState): boolean => item.status === ProbeStatus.AUTH_FAILED);
    if (failed !== undefined && !shared.some((item: NasServiceState): boolean => item.status === ProbeStatus.OK)) {
      throw new AppError(ErrorKind.AUTH, failed.detail);
    }
  }

  async clearPassword(): Promise<void> {
    const profile: NasProfile | null = this.profile;
    this.passwords.delete(SHARED);
    if (profile !== null) {
      await this.save(profile);
      this.probeQuietly();
    }
  }

  // ── 高级设置 ──

  /** 单独修改某个服务。password 为空表示不修改；ownAccount 为 false 时忽略 */
  async setService(config: NasServiceConfig, password: string): Promise<void> {
    const profile: NasProfile | null = this.profile;
    if (profile === null) {
      throw new AppError(ErrorKind.MISSING, '请先填写 NAS 地址');
    }
    const next: NasServiceConfig = copyService(config);
    next.basePath = cleanBasePath(config.basePath);
    const before: NasServiceConfig = serviceConfig(profile, config.kind);
    if (!next.ownAccount) {
      next.username = '';
      this.passwords.delete(config.kind);
    } else if (password.length > 0) {
      this.passwords.set(config.kind, password);
    } else if (!before.ownAccount || before.username !== next.username) {
      throw new AppError(ErrorKind.FORMAT, '请填写这个账号的密码');
    }
    await this.save(withService(profile, next));
    this.probeQuietly();
  }

  /** 恢复某个服务的自动设置 */
  async resetService(kind: NasServiceKind): Promise<void> {
    const profile: NasProfile | null = this.profile;
    if (profile === null) {
      return;
    }
    this.passwords.delete(kind);
    this.settled = this.settled.filter((item: NasServiceKind): boolean => item !== kind);
    await this.save(withService(profile, defaultService(kind)));
    await this.probe();
  }

  async rename(name: string): Promise<void> {
    const profile: NasProfile | null = this.profile;
    const clean: string = name.trim().substring(0, 40);
    if (profile !== null && clean.length > 0) {
      const next: NasProfile = copyProfile(profile);
      next.name = clean;
      this.store.put('named', true);
      await this.save(next);
    }
  }

  /** 删除全部 NAS 设置与密钥。离线副本保留，可在存储设置里清理 */
  async forget(): Promise<void> {
    const profile: NasProfile | null = this.profile;
    this.generation++;
    this.cancelScan();
    await removeSecret('nas.token');
    for (const slot of [SHARED as string].concat(NAS_KINDS)) {
      await removeSecret(`nas.password.${slot}`);
    }
    this.store.remove('profile');
    this.store.remove('settled');
    this.store.remove('named');
    await this.store.commit();
    this.token = '';
    this.passwords.clear();
    this.settled = [];
    this.profile = null;
    this.services = [];
    this.probing = false;
    this.hasPassword = false;
    if (profile !== null) {
      nasApi.configure('', '');
      nasServer.reset();
    }
    this.changed();
  }

  // ── 探测 ──

  private probeQuietly(): void {
    if (this.profile !== null) {
      this.probe().catch((): void => {
      });
    }
  }

  private async probeXtok(generation: number): Promise<void> {
    const profile: NasProfile | null = this.profile;
    if (profile === null || !serviceConfig(profile, NasServiceKind.XTOK).enabled) {
      return;
    }
    const config: NasServiceConfig = serviceConfig(profile, NasServiceKind.XTOK);
    let hello: Hello | null = null;
    try {
      hello = await this.askHello(this.xtokOrigin(profile));
    } catch (e) {
      const offline: boolean = e instanceof AppError && e.kind === ErrorKind.NETWORK && e.status === 0;
      const detail: string = offline && !(e as AppError).retryable ? (e as AppError).message :
        `端口 ${config.port} 没有响应，请确认容器已启动`;
      this.report(NasServiceKind.XTOK, offline ? ProbeStatus.OFFLINE : ProbeStatus.MISMATCH,
        offline ? detail : `端口 ${config.port} 上是其他程序`, generation);
      if (this.token.length > 0 && generation === this.generation) {
        nasServer.markOffline();
      }
      return;
    }
    if (generation !== this.generation) {
      return;
    }
    if (!hello.enabled) {
      this.report(NasServiceKind.XTOK, ProbeStatus.MISMATCH, '下载服务已在网页后台关闭', generation);
      return;
    }
    if (this.token.length === 0) {
      this.report(NasServiceKind.XTOK, ProbeStatus.NEED_AUTH,
        hello.legacy ? '旧版服务端，请在高级设置里填写访问密钥' : '在网页后台生成配对码后输入', generation);
      return;
    }
    await this.connectServer(generation);
  }

  /** 已有令牌：读取能力，并用服务端登记的端口与路径校正文件连接 */
  private async connectServer(generation: number): Promise<void> {
    const profile: NasProfile | null = this.profile;
    if (profile === null) {
      return;
    }
    this.connectApi(profile);
    try {
      const capabilities: NasCapabilities = await nasServer.connect();
      if (generation !== this.generation) {
        return;
      }
      this.report(NasServiceKind.XTOK, ProbeStatus.OK,
        `端口 ${serviceConfig(profile, NasServiceKind.XTOK).port}`, generation);
      await this.applyHints(capabilities, generation);
    } catch (e) {
      const auth: boolean = e instanceof AppError && e.kind === ErrorKind.AUTH;
      this.report(NasServiceKind.XTOK, auth ? ProbeStatus.NEED_AUTH : ProbeStatus.MISMATCH,
        auth ? '配对已失效，请重新配对' : errorText(e as Object, '服务没有正常响应'), generation);
    }
  }

  private async applyHints(capabilities: NasCapabilities, generation: number): Promise<void> {
    const current: NasProfile | null = this.profile;
    if (current === null) {
      return;
    }
    let next: NasProfile = copyProfile(current);
    if (capabilities.name.length > 0 && !this.store.flag('named', false)) {
      next.name = capabilities.name;
    }
    const changedKinds: NasServiceKind[] = [];
    for (const hint of capabilities.services) {
      const config: NasServiceConfig = serviceConfig(next, hint.kind);
      if (config.custom || hint.kind === NasServiceKind.SMB) {
        continue;
      }
      const merged: NasServiceConfig = copyService(config);
      merged.port = hint.port;
      merged.tls = hint.tls;
      if (!this.settled.includes(hint.kind)) {
        // 路径参与连接标识，连接成功后再改会让历史与离线缓存对不上。
        merged.basePath = cleanBasePath(hint.basePath);
      }
      if (JSON.stringify(merged) !== JSON.stringify(config)) {
        next = withService(next, merged);
        changedKinds.push(hint.kind);
      }
    }
    if (next.name !== current.name || changedKinds.length > 0) {
      await this.save(next);
    }
    await Promise.all(changedKinds.map((kind: NasServiceKind): Promise<void> => this.probeFiles(kind, generation)));
  }

  private async probeFiles(kind: NasServiceKind, generation: number): Promise<void> {
    const profile: NasProfile | null = this.profile;
    if (profile === null || !serviceConfig(profile, kind).enabled) {
      return;
    }
    const config: NasServiceConfig = serviceConfig(profile, kind);
    this.report(kind, ProbeStatus.PROBING, '', generation);
    let choices: PortChoice[] = [{ port: config.port, tls: config.tls }];
    if (!config.custom) {
      choices = choices.concat(commonPorts(kind).filter((item: PortChoice): boolean => item.port !== config.port));
    }
    let other: boolean = false;
    let certificate: number = 0;
    for (const choice of choices) {
      const result: FileProbe = await probeFileService(kind, profile.host, choice.port, choice.tls, 3000);
      if (generation !== this.generation) {
        return;
      }
      if (result === FileProbe.OPEN || result === FileProbe.LOCKED) {
        await this.signIn(kind, choice, result === FileProbe.OPEN, generation);
        return;
      }
      other = other || (result === FileProbe.OTHER && choice.port === config.port && config.custom);
      certificate = result === FileProbe.CERTIFICATE ? choice.port : certificate;
    }
    if (certificate > 0) {
      this.report(kind, ProbeStatus.MISMATCH, `端口 ${certificate} 的证书不受信任，请开启 HTTP 端口`, generation);
    } else if (other) {
      this.report(kind, ProbeStatus.MISMATCH, `端口 ${config.port} 上是其他程序`, generation);
    } else {
      this.report(kind, ProbeStatus.OFFLINE, kind === NasServiceKind.WEBDAV ? '需要时请在 NAS 上开启' : '没有安装可以忽略',
        generation);
    }
  }

  /** 认出服务后才发送账号 */
  private async signIn(kind: NasServiceKind, choice: PortChoice, anonymous: boolean, generation: number): Promise<void> {
    const profile: NasProfile | null = this.profile;
    if (profile === null) {
      return;
    }
    const config: NasServiceConfig = copyService(serviceConfig(profile, kind));
    config.port = choice.port;
    config.tls = choice.tls;
    const password: string = this.passwordFor(config);
    const conn: NasConnection = connectionOf(profile, config, password);
    const where: string = `端口 ${choice.port}${conn.basePath.length > 0 ? ` · /${conn.basePath}` : ''}`;
    try {
      await openNasClient(conn).list('', null);
      if (generation !== this.generation) {
        return;
      }
      await this.settle(kind, choice);
      this.report(kind, ProbeStatus.OK, where, generation);
    } catch (e) {
      const error: AppError = e instanceof AppError ? e : new AppError(ErrorKind.OTHER, '无法打开');
      if (error.kind === ErrorKind.AUTH && (password.length === 0 && !anonymous || accountOf(profile, config).length === 0)) {
        this.report(kind, ProbeStatus.NEED_AUTH, `${where} · 需要账号密码`, generation);
      } else if (error.kind === ErrorKind.AUTH || error.kind === ErrorKind.BLOCKED) {
        this.report(kind, ProbeStatus.AUTH_FAILED, error.message, generation);
      } else if (error.kind === ErrorKind.MISSING) {
        this.report(kind, ProbeStatus.MISMATCH, `目录 /${conn.basePath} 不存在，请检查路径`, generation);
      } else {
        this.report(kind, ProbeStatus.OFFLINE, error.message, generation);
      }
    }
  }

  private async settle(kind: NasServiceKind, choice: PortChoice): Promise<void> {
    const profile: NasProfile | null = this.profile;
    if (profile === null) {
      return;
    }
    const config: NasServiceConfig = copyService(serviceConfig(profile, kind));
    const moved: boolean = config.port !== choice.port || config.tls !== choice.tls;
    const fresh: boolean = !this.settled.includes(kind);
    if (moved || fresh) {
      config.port = choice.port;
      config.tls = choice.tls;
      if (fresh) {
        this.settled = this.settled.concat([kind]);
      }
      await this.save(withService(profile, config));
    }
  }

  private report(kind: NasServiceKind, status: ProbeStatus, detail: string, generation: number = this.generation): void {
    const profile: NasProfile | null = this.profile;
    if (profile === null || generation !== this.generation) {
      return;
    }
    const next: NasServiceState = {
      kind: kind, label: nasKindLabel(kind), status: status, detail: detail, config: serviceConfig(profile, kind)
    };
    this.services = this.services.some((item: NasServiceState): boolean => item.kind === kind) ?
      this.services.map((item: NasServiceState): NasServiceState => item.kind === kind ? next : item) :
      this.services.concat([next]);
  }

  // ── Xtok 服务 ──

  /** 响应不对返回 null，连不上也返回 null */
  private async hello(base: string): Promise<Hello | null> {
    try {
      return await this.askHello(base);
    } catch (e) {
      return null;
    }
  }

  /** 连不上抛 NETWORK（status 为 0）；有响应但不是 Xtok 服务抛 FORMAT */
  private async askHello(base: string): Promise<Hello> {
    const call: NasCall = nasGet('/hello');
    call.isPublic = true;
    call.totalMs = 6000;
    try {
      const reply: JsonObject = await nasApi.callAt(base, call);
      if (readText(reply, 'service', 40) === 'xtok-nas') {
        return {
          name: readText(reply, 'name', 40),
          enabled: readFlag(reply, 'enabled', true),
          pairing: readFlag(reply, 'pairing', false),
          legacy: false
        };
      }
    } catch (e) {
      if (!(e instanceof AppError) || e.status === 0 && e.kind === ErrorKind.NETWORK) {
        throw e as Error;
      }
      if (await this.isLegacy(base)) {
        return { name: '', enabled: true, pairing: false, legacy: true };
      }
    }
    throw new AppError(ErrorKind.FORMAT, '这个端口上不是 Xtok 服务');
  }

  /** 旧版服务端没有 /hello，但会对没有令牌的请求返回 401 或 503 */
  private async isLegacy(base: string): Promise<boolean> {
    const call: NasCall = nasGet('/capabilities');
    call.isPublic = true;
    call.totalMs = 6000;
    try {
      await nasApi.callAt(base, call);
      return false;
    } catch (e) {
      return e instanceof AppError && (e.status === 401 || e.status === 503);
    }
  }

  private async requireXtok(base: string): Promise<void> {
    const hello: Hello = await this.askHello(base);
    if (!hello.enabled) {
      throw new AppError(ErrorKind.UNSUPPORTED, '下载服务已在网页后台关闭，打开后再试');
    }
  }

  private async adoptToken(profile: NasProfile, token: string, deviceId: string): Promise<void> {
    // 等待期间探测可能更新了其他服务，以最新设置为准，只换地址与 Xtok 服务。
    const next: NasProfile =
      copyProfile(withService(this.withHost(profile.host), serviceConfig(profile, NasServiceKind.XTOK)));
    next.paired = true;
    next.deviceId = deviceId;
    this.token = token;
    this.publish(next);
    try {
      await this.save(next);
    } catch (e) {
      notices.show('已配对，但没能保存，下次启动需要重新配对');
    }
    await this.connectServer(this.generation);
  }

  private tokenRejected(): void {
    const profile: NasProfile | null = this.profile;
    if (profile !== null && profile.paired) {
      notices.show('NAS 配对已失效，请重新配对');
      this.forgetToken(profile).catch((): void => {
      });
      this.report(NasServiceKind.XTOK, ProbeStatus.NEED_AUTH, '配对已失效，请重新配对');
    }
  }

  private async forgetToken(profile: NasProfile): Promise<void> {
    const next: NasProfile = copyProfile(profile);
    next.paired = false;
    next.deviceId = '';
    this.token = '';
    nasApi.configure(this.xtokOrigin(next), '');
    nasServer.reset();
    await this.save(next);
  }

  // ── 保存 ──

  private withHost(host: string): NasProfile {
    const current: NasProfile | null = this.profile;
    if (current === null) {
      return newProfile(randomUuid(), host);
    }
    const next: NasProfile = copyProfile(current);
    next.host = host;
    return next;
  }

  private xtokConfig(port: number, tls: boolean): NasServiceConfig {
    const config: NasServiceConfig = defaultService(NasServiceKind.XTOK);
    config.port = port;
    config.tls = tls;
    config.custom = port !== XTOK_PORT || tls;
    return config;
  }

  private xtokOrigin(profile: NasProfile): string {
    const config: NasServiceConfig = serviceConfig(profile, NasServiceKind.XTOK);
    return serviceOrigin(profile.host, config.port, config.tls);
  }

  private connectApi(profile: NasProfile): void {
    const enabled: boolean = serviceConfig(profile, NasServiceKind.XTOK).enabled;
    nasApi.configure(enabled ? this.xtokOrigin(profile) : '', enabled ? this.token : '');
    nasServer.setPaired(nasApi.hasToken);
  }

  private passwordFor(config: NasServiceConfig): string {
    return this.passwords.get(config.ownAccount ? config.kind as string : SHARED) ?? '';
  }

  private passwordSlots(profile: NasProfile): string[] {
    const slots: string[] = [SHARED];
    for (const config of profile.services) {
      if (config.ownAccount) {
        slots.push(config.kind);
      }
    }
    return slots;
  }

  /** 密钥绑定到具体主机；改 IP 由用户发起，保存时会重新绑定 */
  private binding(profile: NasProfile, use: string): string {
    return [profile.id, use, profile.host].join('\n');
  }

  private passwordBinding(profile: NasProfile, slot: string): string {
    const config: NasServiceConfig | undefined =
      profile.services.find((item: NasServiceConfig): boolean => item.kind === slot);
    return `${this.binding(profile, slot)}\n${config === undefined ? profile.username : config.username}`;
  }

  /** 先保存密钥再保存设置：中途失败时旧设置仍然可用 */
  private async save(next: NasProfile): Promise<void> {
    await saveSecret('nas.token', this.binding(next, 'token'), next.paired ? this.token : '');
    const slots: string[] = this.passwordSlots(next);
    for (const slot of [SHARED as string, NasServiceKind.WEBDAV, NasServiceKind.OPENLIST]) {
      const keep: boolean = next.rememberPassword && slots.includes(slot);
      await saveSecret(`nas.password.${slot}`, this.passwordBinding(next, slot), keep ? this.passwords.get(slot) ?? '' : '');
    }
    this.store.put('profile', encodeProfile(next));
    this.store.put('settled', this.settled.join(','));
    await this.store.commit();
    this.publish(next);
    this.connectApi(next);
    this.changed();
  }

  private publish(next: NasProfile): void {
    this.profile = next;
    this.hasPassword = (this.passwords.get(SHARED) ?? '').length > 0;
    const known: NasServiceState[] = this.services;
    this.services = NAS_KINDS.map((kind: NasServiceKind): NasServiceState => {
      const old: NasServiceState | undefined = known.find((item: NasServiceState): boolean => item.kind === kind);
      const unsupported: boolean = kind === NasServiceKind.SMB;
      return {
        kind: kind,
        label: nasKindLabel(kind),
        status: unsupported ? ProbeStatus.UNSUPPORTED : old === undefined ? ProbeStatus.IDLE : old.status,
        detail: old === undefined ? '' : old.detail,
        config: serviceConfig(next, kind)
      };
    });
  }

  private changed(): void {
    for (const listener of this.listeners) {
      listener();
    }
  }
}

async function portOpen(host: string, port: number): Promise<boolean> {
  const tcp: socket.TCPSocket = socket.constructTCPSocketInstance();
  let open: boolean = false;
  try {
    await tcp.connect({ address: { address: host, port: port, family: 1 }, timeout: 600 });
    open = true;
  } catch (e) {
    open = false;
  }
  try {
    await tcp.close();
  } catch (e) {
    // 没有连上时无需关闭。
  }
  return open;
}

export const nasHub: NasHub = new NasHub();
