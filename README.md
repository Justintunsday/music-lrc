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
