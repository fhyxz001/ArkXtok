/** 截图总是失败，业务代码应当容忍 */
export const media = {
  AVImageQueryOptions: { AV_IMAGE_QUERY_NEXT_SYNC: 0, AV_IMAGE_QUERY_PREVIOUS_SYNC: 1, AV_IMAGE_QUERY_CLOSEST_SYNC: 2, AV_IMAGE_QUERY_CLOSEST: 3 },
  createAVMetadataExtractor: async () => { throw new Error('unsupported'); },
  createAVImageGenerator: async () => { throw new Error('unsupported'); },
  createMediaSourceWithUrl: (url, headers) => ({ url, headers })
};
