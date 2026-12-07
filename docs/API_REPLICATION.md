# 橘汁 v3.0.8.0 Android — 视频列表与在线播放 API 复刻文档

> 基于静态逆向（REA 6.7.0 + JADX headless 0.7.1 + Apktool 3.0.3），未执行 APK，未做真机抓包。
> 分析对象：`橘汁_v3.0.8.0.apk`，SHA256 `fa7eca6e981a4c20edb82bd135a3021108f44f811aca05d8716eb4c46c5a1983`。
> 包名：`com.asjdhjhd.mgd.p3`，versionName `3.0.8.0`，versionCode `3080`。

## 1. 已确证结论（静态证据）

### 1.1 架构与网络层
- Kotlin + Retrofit + OkHttp + RxJava2 (`Flowable`) + Gson/ProtoBuf。
- API 客户端单例：`o00OOOO.OooO00o`（`OooO0oo()` 返回接口实现），接口定义 `o00OOOO.OooO0O0`。
- 接口实现中混入一个响应拦截器 `o00OOOOo.OooO00o`，仅检查 HTTP/业务 `error_code` 并触发 401 事件，**不修改请求参数**。
- 缓存头：`Cache-Control: max-age={config.api.cache.time}`；强制刷新时 `Cache-Control: no-cache`（`CacheControl.FORCE_NETWORK`）。
- 业务请求体为 `Map<String,String>`；通用响应包装 `o00O0oO.o000`：`{code:int, msg:string, data:T, str:string, time:long}`，`isSuccess()` 由 code 判断。

### 1.2 API 路径（从 DEX 字符串 + 调用点还原）
| 功能 | 路径 | 请求 | 返回 |
|---|---|---|---|
| 配置中心 | `/api/v2/config/getConfigList.do?brief=true` | GET | 全局配置（包含 `config.api.cache.time`、`config.app.base` 等键值） |
| 视频列表（推荐/分类） | `/api/proto/v5/drama/list`（另见 `/api/v3/drama/list`） | POST Map | `RespDrama {code,msg,data}` |
| 分类 | `/api/proto/v5/drama/category`、`/api/v3/drama/getCategory?orderBy=type_id` | GET/POST | 分类列表 |
| 搜索 | `/api/proto/v5/drama/search` | POST | 同列表 |
| 热门 | `/api/proto/v5/drama/popular` | POST | 同列表 |
| 榜单 | `/api/proto/v5/rank/dramaList`、`/api/ex/v3/ranking/rankList` | POST Map | 榜单 |
| 分类扩展 | `/api/ex/v3/drama/typeExtend` | POST `{cate: "<分类ID>"}` | 分类扩展数据（反编译确证） |
| 详情 | `/api/proto/v5/drama/getDetail`、`/api/v3/drama/getDetail` | POST | `DramaBean` 详情 |
| 选季/选集 | `/api/v3/drama/getSeasonDetail` | POST | `DramaSeasonBean` 列表 |
| 播放地址 | `/api/proto/v5/videoUsableUrl`、`/api/ex/v3/security/videoUsableUrl` | POST `SecureRequest` 包装体 | 加密字符串 → `RespParseVideo`/`ParsePlayUrlBean` |

`o00OOOO.OooO0O0` 中确证的方法签名：
- `OooOO0O(Map query, Map header) -> Flowable<RespDrama>`（视频列表）
- `OooOo(String id, Map header) -> Flowable<Wrap<DramaBean>>`（详情）
- `OooOo0O(int id) -> Flowable<Wrap<List<DramaSeasonBean>>>`（选季）
- `OooO0oo(RequestBody) -> Flowable<Wrap<String>>`（播放地址/安全请求）

### 1.3 视频列表请求参数（反编译确证）
`com.hive.request.utils.OooOO0O.OooO0o(int page, int pagesize, String vodIds, String orderBy, cb)`：
```text
page      = 页码（从 1 开始）
pagesize  = 每页条数
vodIds    = 可选，影片 ID 列表（非空时加入）
orderBy   = 可选，排序字段（非空时加入）
```
示例（JSON Map 形式，最终以服务端要求的表单/JSON 为准）：
```json
{"page":1,"pagesize":20,"orderBy":"type_id"}
```

### 1.4 视频列表返回结构（字段来自 Gson 模型）
```json
{
  "code": 200,
  "msg": "ok",
  "data": {
    "list": [
      {
        "id": 123,
        "name": "示例短剧",
        "actor": "...", "area": "...", "director": "...",
        "brief": "...", "intro": "...", "keyword": "...", "tag": "...",
        "coverImage": {"path":"https://...","thumbnailPath":"https://...","width":0,"height":0,"order":0,"select":false},
        "type": 1, "cateType1": 0, "cateType2": 0,
        "isEnd": true, "isHot": false, "isSeason": false, "isSerial": true, "isVip": false,
        "stars": 0.0, "starsCount": 0, "like": 0,
        "year": 2026, "vodPubdate": "0",
        "videos": [ { "episode":1, "source":"...", "sourceCn":"线路一", "path":"...", "title":"第1集", "format":"...", "size":0, "isVip":false, "playable":true, "hasDownload":false } ],
        "videoSourceData": [ {"source":"...","sourceName":"线路一","episodeCount":1,"videoList":[...]} ]
      }
    ]
  }
}
```
说明：`RespDrama.DataBean` 的内部类未被 JADX 单独命名，分页容器字段名需真机抓包最终确认；上面 `list` 是按常见结构给出的复刻占位，可直接改为服务端实际字段。

`DramaVideosBean` 确证字段：`dramaId, episode, season, source, sourceCn, path, title, titleOld, format, size, time, fps, frame, width, height, shortInfo, type, curTime, isVip, playable, selected, hasDownload`。

### 1.5 线路与选集组织算法（已确证）
- 按 `sourceCn`（线路中文名）分组，保持首次出现顺序：`LinkedHashMap<sourceCn, List<DramaVideosBean>>` → `VideoSourceData{sourceName, source, episodeCount, videoList}`。
- `source` 取该线路第一项的 `source`。
- 二维分组：外层 key 为 `((episode / size)+1)*size`，内层 key 为 `episode`，用于分季/分栏。
- 匹配播放项：同 `episode` 且未下载；本地缓存存在时优先用本地 `path` 覆盖网络 `path`。
- `getPath()` 空值返回空串；`{inviteCode}/{shareUrl}/{movieId}/{channelName}/{apkName}/{versionName}` 模板在分享/跳转 URL 中替换。

### 1.6 在线播放流程（已确证部分）
1. 点击播放时从 `DramaBean.videos/downloads` 取对应 `DramaVideosBean`，拿到 `path`（视频源 ID 或 URL）。
2. 调用播放地址接口（`/api/proto/v5/videoUsableUrl` 或 `/api/ex/v3/security/videoUsableUrl`），请求体经 ProtoBuf `SecureRequest` 包装：`{randomStr, timestamp, aesEncrypt1, aesEncrypt2, aesFakestr}`。
3. 响应为加密字符串，解密后映射为 `RespParseVideo`：`{playUrl:string, headers:map, direct:int, timeout:int, fitMode:int, mirrorMode:int}`。`direct` 非 0 表示重定向/直跳。
4. 播放器支持阿里云播放器、腾讯云 liteav、ijkplayer、ExoPlayer/GSY；播放地址可能是 m3u8/mp4，需携带 `headers`。

### 1.7 安全请求协议（结构确证，算法未完全还原）
ProtoBuf 模型：
- `RSARequestProto.RSARequest {fake1, fake2, randomStr, sign, timestamp}`
- `RSAPublicProto.RSAPublic {str1..str5}`（疑似分片公钥）
- `SecureRequestProto.SecureRequest {randomStr, timestamp, aesEncrypt1, aesEncrypt2, aesFakestr}`
- `ApiResultProto.ApiResult {code:long, msg:string, data:bytes}`

DEX 中发现两片 1024-bit RSA 公钥（PEM 拼接片段）：
```text
MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCzbMQ22qV6umuPXYWXEOGdlpJR
BWMP68/ArS7XG8+7GmRbWMW1HOMLOOdwuIfPFp9QiwOshG0mYXlm1ecQ/fCXhRMW
fh+OMCoBdl7vnCpoDYPmjYQBkm9fRW6oej33UhZtlnTZjECAsyC2Eybha7jg3Lft
gYVnwaPShTmv5+Z9SQIDAQAB
---
MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDKta2b5Vw5YkWHCAj4rJCwS227
/35FZ29e4I6pS2B8zSq2RgBpXUuMg7oZF1Qt3x0iyg8PeyblyNeCRB6gIMehFThe
1Y7m1FaQyaZp+CJYOTLM4/THKp9UndrEgJ/5a83vP1375YCV2lMvWARrNlBep4RN
nESUJhQz58Gr/F39TwIDAQAB
```
`assets/site_config` 是 `{"cypher":2,"message":"<Base64>"}` 的加密配置 Blob，需 AES/RSA 解密后才能得到 `config.app.base`（API Base URL）。官网 `https://juzhi777.app/` 仅是下载站；直接请求 `/api/...` 返回 404，**不能当作 API host**。

## 2. 可复刻服务端建议（兼容层）

### 2.1 最小实现模块
```
GET  /api/v2/config/getConfigList.do?brief=true  -> 返回键值配置（至少 config.api.cache.time）
POST /api/proto/v5/drama/list                    -> page/pagesize/vodIds/orderBy -> RespDrama
POST /api/proto/v5/drama/category                -> 分类
POST /api/proto/v5/drama/search                  -> keyword/page/pagesize -> RespDrama
POST /api/proto/v5/drama/getDetail               -> id/vodId -> DramaBean
POST /api/v3/drama/getSeasonDetail               -> id -> List<DramaSeasonBean>
POST /api/proto/v5/videoUsableUrl                -> 播放地址解析 -> RespParseVideo
```

### 2.2 响应包装
```json
{"code":200,"msg":"ok","data":{},"str":"","time":1710000000000}
```
- `code=200` 成功；业务错误码 >300 触发错误上报；`code=400/401/200001` 客户端弹“登录状态错误”。

### 2.3 播放地址复刻策略
- 若自建源：直接返回 `playUrl`（m3u8/mp4）+ `headers`，`direct=0`，客户端按普通 URL 播放。
- 若对接原站：需实现 `SecureRequest` 加密与响应解密（算法未完全静态还原，建议真机抓包 + Frida hook 补齐随机密钥/AES 参数）。
- 浏览器复刻时注意：m3u8 跨域与切片伪装（可参照同项目 `guoguo-clone/server.js` 的 `/api/stream-proxy` 思路）。

## 3. 尚需动态验证的项目（重要）
1. **API Base URL**：`config.app.base` 的明文，需解密 `assets/site_config` 或真机抓包。
2. **请求方法细节**：Retrofit 接口方法是抽象的，JADX 不保留注解；列表/详情确证走 Map 参数，但最终是 `@FieldMap` 表单还是 `@Body` JSON 需抓包确认。
3. **播放地址加解密**：AES key/iv、RSA 分段方式、签名串拼接顺序未完全还原；`RespParseVideo.createFromJsonStr()` 被 JADX 还原为空实现（可能依赖运行时注解/反射）。
4. `RespDrama.DataBean` 的实际分页字段名、分类/搜索的具体参数名。
5. `site_config` 解密后的域名列表与备用域名切换规则。

## 4. 证据索引

- REA 包分析：`/tmp/juzhi-package2.json`
- REA 资源解码：`/tmp/juzhi-res3.json`
- 列表方法：`/tmp/juzhi-list-method.json`
- 详情方法：`/tmp/juzhi-detail-method.json`
- 线路分组：`/tmp/juzhi-sourcegroup.json`、`/tmp/juzhi-sourcegroup2.json`
- 响应包装模型：`/tmp/juzhi-response.json`
- 视频模型：`/tmp/juzhi-dramabean.json`、`/tmp/juzhi-class2.json`
- 播放解析响应模型：`/tmp/juzhi-parsevideo.json`
- 安全请求协议类：`com.base.model.proto.SecureRequestProto.SecureRequest`、`RSARequestProto.RSARequest`、`ApiResultProto.ApiResult`

## 5. 复刻最小可用流程（伪代码）
```js
// 1. 拉取列表
const list = await post(base + '/api/proto/v5/drama/list', {page:1,pagesize:20});
// 2. 按线路分组
const sources = groupBy(list.data.list[0].videos, v => v.sourceCn);
// 3. 点击第 n 集在线播放
const v = sources['线路一'].videoList[n-1];
const parsed = await post(base + '/api/proto/v5/videoUsableUrl', secureWrap({dramaId:v.dramaId, episode:v.episode, source:v.source}));
// parsed.playUrl -> 传给播放器（携带 parsed.headers）
```

---

## 6. 已完成静态补全与实网验证（2026-12-07）

通过直接反编译 `classes4.dex`（`com.hive.module.MaxApplication`、`p184oOooo0o.o0O0ooO`、`p105o00OOOo.OooO0OO`、`o00O.OooO00o`、`com.hive.request.utils.o00oO0o`、`p118o00Oo0o0.o00O000`）并对线上服务发起实测，已补齐第 3 节中的全部未知项并确认接口与音视频流可正常访问：

### 6.1 纠偏与域名发现
- **`assets/site_config` 并非 API 配置**：实际由 `MaxAdsManager`（`p086o00O00o.OooOOO`）读取，仅用于聚合广告 SDK。
- **真实域名引导来源**：`MaxApplication.attachBaseContext` 调用 `OooOo00.OooO00o.OooOOOo(...)` 注入 15 个常量，经 `AES-256-ECB + PKCS7`（密钥 `KEY1+KEY4+KEY6+MAX_ENCRYPT_KEY+"Md1khdaF"` = `AWSS@EAAA112U*YjgtUITB)FMd1khdaF`）解密 `OSS_URLS` 后得到 5 个 `az.txt` 地址（其中 4 个实测 HTTP 200）：
  - `https://1848463092.cdn.123clouddisk.com/1848463092/cct/az.txt`（HTTP 200）
  - `http://tenxuncos.gexuanyi.top/az.txt`（HTTP 200）
  - `http://oss.gexuanyi.top/az.txt`（HTTP 200）
  - `http://oss2.gexuanyi.top/az.txt`（HTTP 200）
  - `https://1844283286.cdn.123clouddisk.com/1844283286/yybfyynb/az.txt`（HTTP 403，未开启直链空间）
- 当前返回：`{"domain":"http://vip1.hzhcbkj.cn","enabled":true}`。

### 6.2 完整加解密与握手协议（纯客户端无 JNI 依赖）
- **通用 AES 算法**：`AES/ECB/PKCS7Padding`（32 字节密钥）。
  - `SAFE_SECRET_KEY` = `OC1A06E197EF10CF3F6058CA7A803B5E`（亦与 `getConfigList.do` 中 `app.config.aeskey` 一致）。
  - `safeCode` = `ZU1DSFFWNENKMDYXVUQRN0ZJDUC4PQ==`（由 APK `META-INF/CERT.RSA` 证书 `MD5######SHA1~~~~~~com.asjdhjhd.mgd.p3>>>+++3080` 经 `KEY2+KEY3+KEY5+MAX_ENCRYPT_KEY+"Md1khdaF"` 加密后二次 Base64，取首尾各 16 位转大写）。
- **一级 RSA-1024 公钥（`HIJLKMO`）**：`MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCr8SzZhjYy+rsya1K09t8d2K50pWFoBkgUqMpKOiW+3IEVKd4eTdvg9RSOjQ82kypL6R9BnsmrS1V8s4PVDwjQbUtYhTPPC9Hz16qY7rpD6m0d2vr09/UpWQ5uOy9PR0QTrsioveZ+DIe9jc3C+zBCu/kZSY/R8stwJoiitki3gwIDAQAB`，`fakePos`（`IJKLMOP`）= `1`。
- **二级公钥握手**：`POST /api/v5/find/app/zone`（`application/x-protobuf`），请求头带明文 JSON `publicParams`（服务端兼容未加密格式，其中 `pkg` 为 `com.asjdhjhd.mgd.p3`、`vApp` 为 `3080`），请求体为 `RSARequest(1:ts, 2:RSA_PKCS1(pub1, ts+rand16), 3:fake1, 4:rand16, 5:fake2)`；响应 `ApiResult(1:code, 2:msg, 3:data)` 解出 `RSAPublic(1..5)`，因 `fakePos=1`，拼接 `str2+str3+str4+str5` 即得二级公钥 `pub2`。
- **业务请求签名头（`publicParams`）**：在基础 JSON 中追加 `timestamp`、`random_str`（16 位）、`sig = RSA_PKCS1(pub2, ts+rand16+"3080")`、`aesSig = AES(SAFE_SECRET_KEY, ts+rand16)`、`sig2 = aesSig[0..<8]`、`sig3 = aesSig[8...]`。
- **`SecureRequest` 请求体**：`combined = rand8 + AES(safeCode, queryString + ts)`，拆分为 `1:aes_encrypt1 = combined[0..<20]`、`2:aes_encrypt2 = combined[20...]`、`3:aes_fakestr`（20 位）、`4:timestamp`、`5:random_str`（8 位）。
- **双层 AES 响应解密（`tag/list`）**：`AES_dec(SAFE_SECRET_KEY, AES_dec(safeCode, data))`。

### 6.3 实测可用接口与参数
| 功能 | 方法与路径 | 参数 / 说明 | 实测结果 |
|---|---|---|---|
| 全局配置 | `GET /api/v2/config/getConfigList.do?brief=true` | 无需签名头 | HTTP 200，22 项配置 |
| 二级公钥握手 | `POST /api/v5/find/app/zone` | `RSARequest` ProtoBuf | HTTP 200，`code=200`，返回 216 字符 SPKI 公钥 |
| 首页轮播/货架/分类 | `GET /api/ex/v3/security/tag/list` | `data` 为双层 AES 密文 | HTTP 200，解密得 9 个 Tab（推荐 / Netflix / 剧集 21 / 电影 20 / 综艺 22 / 动漫 23 / 短剧 24 / 漫剧 26 / 直播 25） |
| 分类筛选项 | `GET /api/ex/v3/drama/typeExtend?cate={typeId}` | 返回 `movieClass/area/lang/year/star` | HTTP 200 |
| 榜单分类 | `GET /api/ex/v3/ranking/rankList` | JSON 数组 | HTTP 200 |
| 分类列表 | `POST /api/proto/v5/drama/category` | `page`、`pagesize`、`typeId1`、`vodOrderBy`（`vod_id`/`vod_year`/`vod_hits`/`vod_score`）、`vodClass`、`vodArea`、`vodLang`、`vodYear` | HTTP 200，全部 7 个分类返回 `DramaBeanPage` |
| 榜单列表 | `POST /api/proto/v5/rank/dramaList` | `id`、`page`、`pagesize` | HTTP 200 |
| 搜索 | `POST /api/proto/v5/drama/search` | `searchKeys`、`page`、`pagesize`、`typeId1`（可选） | HTTP 200 |
| 详情 | `POST /api/proto/v5/drama/getDetail` | `id` | HTTP 200，`DramaDetailBean`（含多线路 `videos`） |
| 相关推荐 | `POST /api/proto/v5/drama/recommend` | `id`、`page`、`pagesize` | HTTP 200 |
| 播放解析 | `POST /api/proto/v5/videoUsableUrl` | `vodPlayFrom={source}&playUrl={URLEncode(path)}` | HTTP 200，返回 `ParsePlayUrlBean` |
| 本地视频弹幕 | `POST /api/danmu/getMovieDanmuList.do` | `movieId`、`movieKey`、`danmuStart=0`、`danmuEnd=600000` | HTTP 200，返回橘汁用户弹幕（`danmuContent`/`danmuTime`/`danmuAttrs`） |
| 三方官源弹幕 | `GET {app.config.danmu.url}{officialPath}` | `app.config.danmu` 下发网关与 `playGroup`（`mgtv/qq/qiyi/youku/bilibili`） | HTTP 200，同集官源链接返回数千至两万余条官方 `danmuku` |

> 注：旧路径 `/api/v3/drama/getCategory` 与 `/api/v3/drama/list` 在线上已下线（HTTP 200 / `code=400 No static resource`），需统一走 `/api/proto/v5/*` 与 `/api/ex/v3/*`。

### 6.4 播放流实测
- `pylg`（自建蓝光，如《多喜一家人》id `786071`）：返回直链 MP4（HTTP 200，`ftypisom` AVC1）。
- `PAN1`（NS蓝光-1）、`bfzym3u8`（B蓝光）、`qiyi`（QY，如《唐朝诡事录之长安》id `283037`）：均返回有效 HLS `#EXTM3U`（HTTP 200）。
- `qsvip`（神话蓝光）：返回 `.m3u8`（使用自签名 HTTPS 证书，MPV 内核默认可播放）。
- `SH4K`（VIP4K）：部分剧集原样回显 `SH4K-...` token（非 HTTP 地址），HPlayer 客户端在 `JuzhiClient.resolvePlayback(for:)` 中已实现自动回退尝试同集其他可用线路。

### 6.5 HPlayer 接入位置
- 首页频道栏顺序：`推荐 / 动漫 / 片库 / 橘汁 / Jable / MissAV`（位于 `片库` 与 `Jable` 中间）。
- 代码文件：`Models/JuzhiModels.swift`、`Services/JuzhiCrypto.swift`、`Services/JuzhiClient.swift`、`Views/JuzhiViews.swift`、`HPlayerTests/JuzhiTests.swift`。

