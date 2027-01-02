/** 测试预先放入图库选择与保存确认的结果 */
export const galleryTest = { selected: [], targets: [], asked: [] };
export const photoAccessHelper = {
  PhotoViewMIMETypes: { IMAGE_TYPE: 'image/*', VIDEO_TYPE: 'video/*' }, PhotoType: { IMAGE: 1, VIDEO: 2 }, PhotoSubtype: { DEFAULT: 0 },
  PhotoSelectOptions: class {}, PhotoViewPicker: class { async select() { return { photoUris: galleryTest.selected }; } },
  getPhotoAccessHelper: () => ({ showAssetsCreationDialog: async (uris, configs) => { galleryTest.asked.push([uris, configs]); return galleryTest.targets; } })
};
