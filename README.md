# clip-inspector

<img src="Artwork/AppIcon.png" width="112" alt="Clip Inspector">

Clip Inspector 是 macOS 14+ 本地视频元数据浏览器。只读素材和同目录同主文件名 XML / SRT，无账号、上传或遥测。支持 MP4、MOV、M4V、MXF 的目录筛选，具体解码能力取决于系统。

## 安装

在 [Releases](https://github.com/ttu-dot/clip-inspector/releases) 下载 ClipInspector-universal.zip 和 SHA256SUMS。在下载目录执行 `shasum -a 256 -c SHA256SUMS` 核对文件，再解压并拖入“应用程序”。发布包面向 Apple Silicon 和 Intel。仅 ad-hoc 签名，未经 Apple 公证。首次启动若系统提示无法验证开发者，先核对来源和摘要。确认可信后在“系统设置 → 隐私与安全性”中对该应用选择“仍要打开”。如提示恶意软件或文件损坏，请停止并核查。[Apple 说明](https://support.apple.com/en-us/102445)

## 浏览

- ⌘O 选目录或视频，也可拖入。点左侧文件夹名称进入，点箭头展开或折叠，⌘[ / ⌘] 前后导航，⌘R 强制刷新。每次只枚举当前目录。
- 单击列头排序，拖动调序或改宽，右击列头选择显示列。搜索框匹配文件名、机型、镜头和标签值。方向键选择。
- 工具栏切换列表和图标，自动记住上次模式。只有图标模式按需读取一帧，无法解码时使用占位图。右栏只显示文件和元数据。应用内不播放视频。
- 设置中选择启动时打开上次目录、应用所在目录或指定目录。上次或指定目录失效时回退到应用所在目录。
- 时序参数一致时只显示数值，在「全部元数据」查看各采样点及来源。变化值显示采样范围，单点单独标注。自定义白平衡不代表已知色温，缺少明确 K 值时显示 —。
- 打开目录后自动读取内嵌时序数据，选中视频优先，未读出的字段显示 —。右击字段复制值，切换“全部元数据”查标签及来源。复制内容可能包含路径、位置和设备标识，分享前请检查。
- 两个后台读取任务，选中素材时可额外使用一个优先任务。缓存包括路径和标签，位于 ~/Library/Caches/io.ttudot.clipinspector，设置中可清除。最近目录另存于偏好设置。
- 发布包包含 ExifTool 13.30、原始发行包、版权声明及 Artistic 许可，调用 /usr/bin/perl。系统缺少 Perl 时可在设置选可信 exiftool，或安装 brew install exiftool。无 ExifTool 时仍尝试 AVFoundation。应用不会自动安装软件。

- 收藏夹支持拖入文件夹、点 + 收藏当前目录、右键移除或调整顺序。移除收藏不会删除文件。文件夹树按需展开，外置卷可从「磁盘」进入。为避免循环，目录树不跟随符号链接。手动选择的链接会解析到目标。
 
## 字段边界

列表和常用详情使用35 mm 全画幅等效焦距、光圈 f/、快门 s、曝光补偿 EV、帧率 fps、位深 bit、采样率 kHz、十进制文件大小和 Mbps（每秒一百万比特）。≈ 表示 AVFoundation 的单轨估算码率。保留原始值，排序和曝光计算使用未格式化的数值。

等效焦距优先采用文件明确记录的等效值和 [SMPTE RDD 18](https://pub.smpte.org/pub/rdd18/rdd18-2021.pdf) 镜头组 0x8004。物理焦距 FocalLength 保留在全部元数据。排除 Composite 推算值，未知全画幅或 S35 模式不套用固定倍率。[Canon V1 视频规格](https://www.usa.canon.com/support/p/powershot-v1) 的广角和长焦端仅在标准帧率 4K 模式下提供无额外裁切的条件参考，不作为实际值排序。[短片电子防抖](https://cam.start.canon/en/C016/manual/html/UG-04_Shooting_0400.html) 会改变视角。4K 50/60p、未知机型、已标明额外裁切或缺少有效数据时，不提供该参考。没有可用值时显示 —。标准 4K 16:9 无额外裁切的 8.2 mm 和 25.6 mm 两端分别约为 17 mm 和 52 mm。未确认实际裁切时保留 — 并附条件说明，不使用静态照片倍率，不在两个端点之间插值。

封装和尺寸排除嵌入预览图。Canon 采用 EXIF 分数曝光及光圈，容许厂商 APEX 在 1/8 EV 内的量化差异。直接 ISO 与 RecommendedExposureIndex 优先于 Composite 推导结果。厂商手动色温模式与 EXIF 手动白平衡相容；明显分歧仍提示冲突。ExifTool 已按 FocalUnits 把焦距换算成毫米，不再次缩放。

设置 → 外观提供跟随系统、Silver 浅色和 Graphite 深色。常用字段分组显示，右击可复制长值。

v0.1.6 从可用的 avcC 高规格扩展和 hvcC 读取亮度位深与色度采样。读取 [Canon LogInfo](https://exiftool.org/TagNames/Canon.html#LogInfo) 的 CanonLogVersion（数值 3 或 CLogV3 显示 C-Log3）。关闭、未知或缺失时不据此推断曲线。保留厂商拍摄参数，排除嵌入预览图的 EXIF 等效焦距。V1 实际焦距仍可用于有条件的视频规格参考。

Sony Gamma 优先读取相机 RTMD 0x3210 完整 16 字节标识，参考 [Sony 解析器](https://github.com/AdrianEddy/telemetry-parser/blob/master/src/sony/rtmd_tags.rs) 和 [SMPTE 标签注册表](https://registry.smpte-ra.org/view/published/Labels.xml)。支持 S-Log、S-Log2、BT.709、Linear、PQ、HLG 等明确映射，以及可识别的 CaptureGammaEquation / GammaEquation 名称。未知标识保留原值，不根据 Picture Profile、编码传递特性或色彩原色推测。

依据 [SMPTE RDD 18:2021 表 3、§5.4.20](https://pub.smpte.org/pub/rdd18/rdd18-2021.pdf) 实现 Sony RTMD 补充读取，支持常规非分片 MP4 / MOV 的 rtmd 轨道，依据采样表定位 KLV，直接读取 0x810E 的大端 Kelvin 数值。0x810D 与 0xE303 是模式字段，不作为温度。未检测到有效温度时保留 —。兼容已有 ExifTool 和旁车来源。补充扫描上限为 120000 个采样点、192 MiB 或 15 秒，只汇总实际读取的样本。合成测试覆盖明确温度、缺失、变化与截断数据。


内嵌 XML DeviceModelName / Model 与厂商字段保留在原始列表。拍摄 fps 只接受明确的拍摄标签，视频轨帧率和时间码不能替代。快门角度只在曝光与拍摄帧率都有依据且未发现冲突时计算。时序范围仅代表解析样本。通过分组、Doc 和 Copy 对照 SampleTime。SRT 仅处理时间块内已知方括号参数。XML 禁用外部实体并拒绝 DTD。超 16 MB 旁车跳过。ExifTool 快读限 20 秒，深读限 120 秒，输出上限 64 MB。

v0.1.6 使用四份私有原片只读回归，另用合成数据验证 0x8004 的正例和错误标签。文件内容 SHA-256 前后一致。没有实拍慢动作、动态曝光或旁车样本。未做 VFR 逐帧检测，AV 轨道名义速率仅作回放参考。色彩和编码高级字段可能缺失。原始列表是 ExifTool 数字模式的标签值。

## 开发

Xcode 打开 ClipInspector.xcodeproj 可直接开发应用，或打开 Package.swift 执行测试。开发运行使用外部 ExifTool。macOS 上安装 Xcode 后执行

```sh
swift test
bash build.sh
bash diagnose.sh "/absolute/path/to/video.mov"
```

构建脚本从 CPAN 下载并校验锁定的 ExifTool 发行包，生成 dist/ClipInspector-universal.zip，检查双架构、签名、解压权限和 Perl。诊断命令可用 EXIFTOOL 指向脚本，输出请仅保留在本机。不要把私有素材、诊断输出或旁车提交到仓库。

Linux Swift 6.0.3 测试覆盖分数帧率、缺失、冲突、样本范围、曝光、机型别名、旁车与缓存指纹。200 个空视频占位文件的目录枚举实测约 0.030 秒，不含解码、解析或 GUI。macOS 26 同组测试通过，枚举约 0.024 秒。构建及启动结果以 Actions 为准，界面交互和不同系统版本仍需人工验证。

[可编辑图标](Artwork/AppIcon.svg) 与 1024 px 主图位于 Artwork，构建时生成多尺寸 icns。

项目源码适用 [Apache 2.0](LICENSE)。[ExifTool](https://exiftool.org/) © Phil Harvey 按独立的 [Artistic License](Artistic) 分发。
