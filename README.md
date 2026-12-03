<img src="Assets/AppIcon.png" width="80" alt="Fj">

# FJ 采音器

用 F、J 两个键跟着音乐敲节奏，记录每次按下、松开和长按的时间。支持 macOS 13 及以上。

1. 从 [Releases](https://github.com/YinMo19/fj-rhythm-recorder/releases/latest) 下载 ZIP，解压并打开 **FJ 采音器**。
2. 按 **⌘O** 选择含有 `base.ogg` 的曲目文件夹，点「开始录一遍」。
3. 跟着音乐按 **F / J**。播完自动保存，也可以点「结束并保存」提前收工。

每遍记录和多遍的 `参考汇总.json` 都在曲目目录的 `user-beat-recording/`。点「打开记录」即可查看。系统无法解码 Ogg 时可安装 FFmpeg 后重试。

从源码构建需要 Xcode 15 或更新版本的命令行工具。运行 `./build.sh` 生成应用，运行 `swift test` 执行测试。
