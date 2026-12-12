// 源工坊使用的 YSP-v2 字段。


// 执行引擎类型枚举
export type SourceEngineType = 'catalog' | 'cms' | 'rule' | 'js' | 'legacyJsV1';

// 视频源能力标签枚举
export type SourceCapability =
  | 'home'
  | 'search'
  | 'filter'
  | 'detail'
  | 'play'
  | 'shortFeed'
  | 'danmaku'
  | 'creator'
  | 'download'
  | 'sniff';

// 语义化排版提示枚举
export type LayoutHint =
  | 'posterGrid'
  | 'landscapeGrid'
  | 'waterfall'
  | 'bannerCarousel'
  | 'horizontalRail'
  | 'shortFeed'
  | 'compactList';

// 源清单模型
export interface SourceManifest {
  id: string;
  name: string;
  version: string;
  protocolVersion?: string;
  author?: string;
  description?: string;
  icon?: string;
  homepage?: string;
  tags?: string[];
  nsfw?: boolean;
  engineType: SourceEngineType;
  capabilities?: SourceCapability[];
  config?: Record<string, unknown>;
  scriptCode?: string;
  scriptUrl?: string;
  updateUrl?: string;
  sha256?: string;
  minAppVersion?: string;
  headers?: Record<string, string>;
}

// 清单校验结果
export interface ValidationResult {
  valid: boolean;
  errors: string[];
  warnings: string[];
}

export const CAPABILITY_META: Record<SourceCapability, string> = {
  home: '首页推荐流',
  search: '关键词搜索',
  filter: '多维筛选',
  detail: '多线路详情',
  play: '播放解析',
  shortFeed: '沉浸短视频',
  danmaku: '弹幕支持',
  creator: '创作者主页',
  download: '离线缓存',
  sniff: '网页嗅探',
};

// 7 种语义化排版提示中文元信息
export const LAYOUT_HINT_META: Record<
  LayoutHint,
  { name: string; ratio: string; desc: string }
> = {
  posterGrid: {
    name: '竖版海报网格',
    ratio: '2:3 竖向封面',
    desc: '适合电影、剧集、动漫等标准影视库。',
  },
  landscapeGrid: {
    name: '横屏缩略图网格',
    ratio: '16:9 宽屏封面',
    desc: '适合纪录片、公开课、科普实验与横屏短视频。',
  },
  waterfall: {
    name: '自适应瀑布流',
    ratio: '动态 aspectRatio',
    desc: '依据每个条目的 aspectRatio 自动错落排布，适合混合比例摄影与创意短片。',
  },
  bannerCarousel: {
    name: '焦点轮播横幅',
    ratio: '16:9 沉浸大图',
    desc: '适合首页轮播的横向大图。',
  },
  horizontalRail: {
    name: '横向滑动推荐栏',
    ratio: '单行横向滚动',
    desc: '节约纵向空间，适合预告花絮、关联专题或精选合集横滑浏览。',
  },
  shortFeed: {
    name: '沉浸短视频流',
    ratio: '9:16 竖屏卡片',
    desc: '适合竖屏短视频与花絮片段。',
  },
  compactList: {
    name: '紧凑图文列表',
    ratio: '左图右文高密度',
    desc: '适合直播测试频道、搜索结果或文字信息量大的条目列表。',
  },
};
