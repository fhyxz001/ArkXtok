/**
 * 当前网络状态。下载、预取与动态预览据此判断是否允许使用网络。
 */
import { connection } from '@kit.NetworkKit';
import { Debouncer } from '../common/Async';

export interface LanAddress {
  address: string;
  prefixLength: number;
}

@ObservedV2
export class Network {
  @Trace online: boolean = true;
  /** Wi-Fi 或有线网络 */
  @Trace wifi: boolean = true;
  private watcher: connection.NetConnection | null = null;
  private address: string = '';
  private readonly settle: Debouncer = new Debouncer(800);
  private readonly listeners: (() => void)[] = [];

  /** 启动时调用一次 */
  start(): void {
    this.update();
    try {
      const watcher: connection.NetConnection = connection.createNetConnection();
      this.watcher = watcher;
      watcher.on('netAvailable', (): void => this.changed());
      watcher.on('netCapabilitiesChange', (): void => this.changed());
      watcher.on('netLost', (): void => this.changed());
      watcher.register((): void => {
      });
    } catch (e) {
      console.error('ArkXtok 无法监听网络变化');
    }
  }

  onChange(listener: () => void): void {
    this.listeners.push(listener);
  }

  /** 回到前台时网络可能已经变化 */
  refresh(): void {
    this.changed();
  }

  /** 手机在当前 Wi-Fi 或有线网络中的地址；没有则为 null */
  lanAddress(): LanAddress | null {
    try {
      for (const net of connection.getAllNetsSync()) {
        if (!this.isLan(net)) {
          continue;
        }
        for (const link of connection.getConnectionPropertiesSync(net).linkAddresses) {
          if (new RegExp('^\\d+\\.\\d+\\.\\d+\\.\\d+$').test(link.address.address)) {
            return { address: link.address.address, prefixLength: link.prefixLength };
          }
        }
      }
    } catch (e) {
      // 没有权限或网络正在切换，当作不在局域网。
    }
    return null;
  }

  private isLan(net: connection.NetHandle): boolean {
    const types: connection.NetBearType[] = connection.getNetCapabilitiesSync(net).bearerTypes;
    return types.includes(connection.NetBearType.BEARER_WIFI) || types.includes(connection.NetBearType.BEARER_ETHERNET);
  }

  /** 切换网络时系统会连续通知多次，等稳定后再处理 */
  private changed(): void {
    this.settle.schedule((): void => {
      const before: string = this.signature();
      this.update();
      if (before !== this.signature()) {
        for (const listener of this.listeners) {
          listener();
        }
      }
    });
  }

  private signature(): string {
    return `${this.online} ${this.wifi} ${this.address}`;
  }
  private update(): void {
    try {
      this.online = connection.hasDefaultNetSync();
      let wifi: boolean = false;
      for (const net of connection.getAllNetsSync()) {
        wifi = wifi || this.isLan(net);
      }
      this.wifi = wifi;
      const lan: LanAddress | null = wifi ? this.lanAddress() : null;
      this.address = lan === null ? '' : lan.address;
    } catch (e) {
      // 查询失败时按在线处理，请求本身会给出准确的错误。
      this.online = true;
      this.wifi = false;
    }
  }
}

export const network: Network = new Network();
