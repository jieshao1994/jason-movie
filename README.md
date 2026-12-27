# Jason Movie Flutter 源码

这是一个干净的 Flutter 播放器源码，功能包括：

- 手动添加 m3u8 / mp4 等直链播放地址
- 每个条目可填多个播放源，主源失败时自动切备用源
- 手动重试、手动切换播放源、倍速
- 导入你自己控制的 JSON 目录
- 本地保存已添加条目、按标题搜索

请只添加你自己拥有、已获得授权，或属于公有领域的媒体。

## JSON 目录格式

```json
{
  "items": [
    {
      "title": "示例影片",
      "poster": "https://example.com/poster.jpg",
      "urls": [
        "https://example.com/movie.m3u8",
        "https://example.com/movie-backup.m3u8"
      ]
    }
  ]
}
```

也可以直接使用条目数组：`[{"title":"示例","url":"https://example.com/movie.mp4"}]`。

## 用 GitHub Actions 编译（不需要自己的 Mac）

仓库里已经带了 `.github/workflows/build-ios.yml`，它会在 GitHub 的 macOS 构建机上自动生成 iOS 工程、安装依赖、编译，并打包出未签名的 IPA。

1. 在 GitHub 新建一个仓库（公开或私有都可以；私有仓库的 macOS 构建分钟数会计入你的 Actions 额度）。
2. 把本包解压后的**全部内容**上传到仓库根目录，注意 `.github` 文件夹也要一起上传，`lib/`、`pubspec.yaml` 要在根目录，不要多套一层文件夹。
3. 打开仓库的 **Actions** 页面，选择 **Build iOS (unsigned IPA)**，点 **Run workflow**；或者直接往 `main` 分支 push，也会自动触发。
4. 等任务跑完，在任务页面底部的 **Artifacts** 里下载 `JasonMovie-unsigned-ipa`，里面就是 `JasonMovie-unsigned.ipa`。
5. 这个 IPA 是未签名的，安装前需要用你自己的证书/签名工具签名。如果任务失败，把 Actions 里标红步骤的完整日志发回来即可继续修。

## 在 Mac 上生成 iOS 工程并运行

这个压缩包只包含核心源码（`lib/main.dart`、`pubspec.yaml`），不包含 Xcode 工程。先用 Flutter 生成工程，再覆盖核心文件：

```bash
flutter create --org com.example --project-name jason_movie jason_movie
cd jason_movie
# 把本包的 lib/main.dart 和 pubspec.yaml 复制进来，覆盖同名文件
flutter pub get
flutter analyze
flutter run
```

打包未签名 IPA 的常见做法（之后用你自己的证书/工具签名）：

```bash
flutter build ios --release --no-codesign
```

产物在 `build/ios/iphoneos/Runner.app`，把 `Runner.app` 放进 `Payload/` 文件夹后压缩为 `.ipa`。

## v2 修复（2026-12-26）

- 修复一个会让 Actions 在 Analyze 步骤直接失败的问题：`flutter create` 生成的模板测试引用了不存在的 `MyApp`，workflow 现在会删掉模板 `test/`，且只分析 `lib/`。
- workflow 自动给 `Info.plist` 加显示名 Jason Movie、ATS 放行（http 的目录/海报地址也能加载；上架 App Store 时需说明理由）和后台音频模式，并把 Xcode 工程部署目标统一到 iOS 13.0。
- 首次打开会预置一条 Apple 官方测试流（带 Mux 备用源），装好就能先验证播放器本身是否正常，删掉后不会再出现。

## iOS 注意事项

- 优先使用 HTTPS 播放地址和海报地址。
- 如果你自己的测试服务器只能用 HTTP，需要在 `ios/Runner/Info.plist` 里加 ATS 例外；上架 App Store 时要能说明理由。能用 HTTPS 就不要加。

```xml
<key>NSAppTransportSecurity</key>
<dict>
  <key>NSAllowsArbitraryLoads</key>
  <true/>
</dict>
```

- 如果 `pod install` 报 iOS 版本太低，把 `ios/Podfile` 顶部的 platform 改为 `platform :ios, '13.0'` 后重试。
- 本源码编写时未做实际编译验证，第一次编译请以 GitHub Actions 或本地 `flutter analyze` 的结果为准；有报错把完整日志发回来即可继续修。

## v3（2026-12-26 下午）

- 新增专属 App 图标 `assets/icon.png`（1024×1024，深蓝底 + 青色播放键，和 App 的深色青色主题一致）。
- workflow 在生成 iOS 工程后，会按 `AppIcon.appiconset/Contents.json` 声明的每个尺寸，用 macOS 自带的 `sips` 从这张图生成全部图标，装到桌面不再是默认 Flutter 图标。
- 其余与 v2 相同。还没上传的话直接用 v3；已经传了 v2 的话，只需补传 `assets/icon.png` 并覆盖 `.github/workflows/build-ios.yml` 再跑一次。
