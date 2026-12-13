# Music 歌词移植实验

## 16.1.1 基线

iPhone12,8，20B101，Darwin 22.1.0，T8030。Dopamine /var/jb，ElleKit 1.2，dpkg iphoneos-arm64。mobile 通过 sudo -l 已验证可以运行 dpkg -i。dpkg 已有 com.kdt.trollpad 缺少 Description 的警告。

对 com.apple.Music 的 Frameworks/MusicApplication.framework/MusicApplication 使用 otool -L、nm -u 和 strings，筛选结果见 [20B101](evidence/20B101.txt)。

- 数据请求引用 MPStoreLyricsRequest，日志模板显示订阅能力与曲目歌词可用性会影响加载。
- 解析引用 MSVLyricsTTMLParser、MSVLyricsSongInfo、MSVLyricsSection、MSVLyricsLine，存在 initWithTTMLData:。仅凭字符串无法确认调用顺序。
- MusicNowPlayingLyricsViewController、MusicApplication.SyncedLyricsViewController 与 MusicCoreUI.new_SyncedLyricsViewController 均有符号。MusicCoreUI 以模块名称出现，不要求独立 framework 文件存在。
- 本报告只记录静态证据，不能证明任一具体曲目的返回内容。

## 26.6.2 分析复现

GitHub Actions → Firmware → Run workflow。固件来源为 [iPhone12,8 23G90](https://api.ipsw.me/v4/ipsw/iPhone12,8/23G90)。运行器校验 SHA-256 后挂载映像。仅保存筛选结果，固件与二进制不进入仓库。

## 移植设计

参见 [23G90 符号对照](evidence/23G90.md)。保留 16.1.1 上的 MPStoreLyricsRequest 和原生歌词滚动。仅在 Music 内观察 MSVLyricsTTMLParser 初始化时的 NSData，独立解析 XML，按行键对应原文和两类扩展。用系统播放器时间选行，切歌时清空旧状态。禁用外部实体解析，不持久化歌词、账户或请求头。

旧版 MusicApplication 未见新版轨道控制器及相关模型调用。以 UIKit 附加字幕面板替代新版图层，翻译与发音分别开关，缺轨明确提示。按行同步的实现不等同于逐词注音。通过包过滤器和进程内 bundle ID 双重限制，运行时检查解析器选择子。只记录加载、解析计数和 UI 事件。用真机评估无轨、换歌、暂停、跳转和窄屏显示。未证实的请求字段不写入原生请求。

## 真机使用与验收

0.1.5 安装包来自 [Actions](https://github.com/Justintunsday/music-lrc/actions/runs/49125289380)，SHA-256 为 e45ecf2a353e130a7b153420e91617fb4f0f8ef87f455cf7e051b7ed93eedf2b。插件名 JT Track Caption，包 ID io.github.justintunsday.musiclrc。设备原有 com.icraze.musiclrc 1.2 已保留。

进入正在播放的同步歌词页，点右下角字符气泡。菜单提供显示翻译、显示发音、隐藏原文、放大发音。对应轨道为空时选项置灰。启用任一轨道后使用 UITableView 按行重绘，关闭后返回系统歌词。异步 MediaRemote 时钟跟随播放。暂未实现逐词注音和原生逐词动效。

“翻译设置”接受 HTTPS 地址、模型名、可选密钥和目标语言。裸域名补 /v1/chat/completions，已含路径的地址补 /chat/completions。密钥按地址存入设备钥匙串。保存会关闭自动翻译。单独点“LLM 自动翻译”并确认才启用。仅使用可信端点，服务方会收到缺轨的歌词文本，可能收费。停用会取消请求，已产生的结果可能留在进程内。参考 [AM-plus-plus](https://github.com/Zennmn/AM-plus-plus) 的接口规范与缓存思路，独立实现 Objective-C 客户端。一次最多 350 条去重行、48000 字节输入 JSON，结果按编号合并，内存缓存最多 15 项。

- 0.1.2 在同步取播放时间时出现两次超时退出。0.1.3 改用异步时钟，此后检查未发现新增 Music 崩溃报告。
- 0.1.4 通过本地 Test.ttml 验证 3 行原文、3 条译文、3 条注音及菜单状态。已删除临时样例和测试替换入口。
- 0.1.5 实机注入、菜单显示与无轨置灰通过。两次实曲观测分别为 19 和 36 行，两类轨道计数均为 0。不能据此推断所有目录曲目的行为。
- [离线测试](https://github.com/Justintunsday/music-lrc/actions/runs/49125574791) 仅增加 Test.m，模拟 HTTP 回包验证关闭零请求、合并、缓存与格式校验。未连接第三方服务，未验证真实模型、钥匙串读写或官方供轨。

卸载时可在 Sileo 中移除 JT Track Caption 并重启 Music。若设置过密钥，先在翻译设置删除当前地址的密钥。
