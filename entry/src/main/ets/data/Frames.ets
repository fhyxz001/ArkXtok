/**
 * 读取视频信息与截取画面。
 */
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { media } from '@kit.MediaKit';
import { Limiter } from '../common/Async';
import { removeFile } from './Files';

/** 缩略图长边的像素数 */
const THUMB_SIZE: number = 480;

export interface VideoInfo {
  durationMs: number;
  /** 已按旋转方向换算；0 表示未知 */
  width: number;
  height: number;
}

/** 解码器数量有限，截图不能与播放抢资源 */
const decoders: Limiter = new Limiter(2);

/** 读不出来返回 null */
export function readVideoInfo(path: string): Promise<VideoInfo | null> {
  return decoders.run((): Promise<VideoInfo | null> => inspect(path));
}

/**
 * 截取一帧保存为 JPEG。longSide 为 0 表示保持原始大小。
 * positionMs 为 -1 时自动选择片头附近的画面，避开常见的黑屏首帧。
 */
export function captureFrame(path: string, target: string, positionMs: number, longSide: number): Promise<boolean> {
  return decoders.run((): Promise<boolean> => capture(path, target, positionMs, longSide));
}

export function captureThumbnail(path: string, target: string): Promise<boolean> {
  return captureFrame(path, target, -1, THUMB_SIZE);
}

async function inspect(path: string): Promise<VideoInfo | null> {
  let file: fileIo.File | null = null;
  let extractor: media.AVMetadataExtractor | null = null;
  try {
    file = await fileIo.open(path, fileIo.OpenMode.READ_ONLY);
    extractor = await media.createAVMetadataExtractor();
    extractor.fdSrc = { fd: file.fd };
    const data: media.AVMetadata = await extractor.fetchMetadata();
    const width: number = positive(data.videoWidth);
    const height: number = positive(data.videoHeight);
    const rotated: boolean = positive(data.videoOrientation) % 180 === 90;
    return { durationMs: positive(data.duration), width: rotated ? height : width, height: rotated ? width : height };
  } catch (e) {
    return null;
  } finally {
    if (extractor !== null) {
      await quietly(extractor.release());
    }
    if (file !== null) {
      fileIo.closeSync(file);
    }
  }
}

async function capture(path: string, target: string, positionMs: number, longSide: number): Promise<boolean> {
  const info: VideoInfo | null = await inspect(path);
  let source: fileIo.File | null = null;
  let output: fileIo.File | null = null;
  let generator: media.AVImageGenerator | null = null;
  let pixels: image.PixelMap | null = null;
  const temp: string = `${target}.tmp`;
  let done: boolean = false;
  try {
    source = await fileIo.open(path, fileIo.OpenMode.READ_ONLY);
    generator = await media.createAVImageGenerator();
    generator.fdSrc = { fd: source.fd };
    const duration: number = info === null ? 0 : info.durationMs;
    const at: number = positionMs >= 0 ? positionMs : Math.min(1000, duration / 10);
    pixels = await generator.fetchFrameByTime(Math.floor(at * 1000), positionMs >= 0 ?
      media.AVImageQueryOptions.AV_IMAGE_QUERY_CLOSEST : media.AVImageQueryOptions.AV_IMAGE_QUERY_CLOSEST_SYNC,
      frameSize(info, longSide));
    if (pixels !== null && pixels !== undefined) {
      output = await fileIo.open(temp, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      const packer: image.ImagePacker = image.createImagePacker();
      try {
        await packer.packToFile(pixels, output.fd, { format: 'image/jpeg', quality: longSide > 0 ? 82 : 92 });
      } finally {
        await quietly(packer.release());
      }
      done = true;
    }
  } catch (e) {
    done = false;
  } finally {
    if (pixels !== null && pixels !== undefined) {
      await quietly(pixels.release());
    }
    if (generator !== null) {
      await quietly(generator.release());
    }
    for (const file of [source, output]) {
      if (file !== null) {
        fileIo.closeSync(file);
      }
    }
  }
  if (!done) {
    await removeFile(temp);
    return false;
  }
  await fileIo.rename(temp, target);
  return true;
}

/** 大于原始尺寸时系统不会缩放，所以只给缩小后的尺寸 */
function frameSize(info: VideoInfo | null, longSide: number): media.PixelMapParams {
  if (info === null || info.width <= 0 || info.height <= 0) {
    return {};
  }
  const scale: number = longSide > 0 ? Math.min(1, longSide / Math.max(info.width, info.height)) : 1;
  return { width: Math.max(1, Math.round(info.width * scale)), height: Math.max(1, Math.round(info.height * scale)) };
}

function positive(text: string | undefined): number {
  const value: number = Number(text);
  return Number.isFinite(value) && value > 0 ? value : 0;
}

async function quietly(task: Promise<void>): Promise<void> {
  try {
    await task;
  } catch (e) {
    // 释放失败时系统会在进程结束后回收。
  }
}
