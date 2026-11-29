# Minecraft Launcher

一个仿 FCL 交互风格的 Minecraft Java 版启动器原型：Flutter 负责界面，Rust 编译为 `cdylib`，通过 `dart:ffi` 提供版本清单、下载、启动与 Vulkan 3D 皮肤渲染能力。

## 架构

```
lib/
  main.dart        三栏主界面、首页皮肤预览、版本页、安装/启动页
  ffi_bridge.dart  C ABI 绑定、.so 提取与加载、后台 isolate 入口
rust_core/
  src/ffi.rs             C ABI 出口函数
  src/version.rs         版本清单/版本 JSON 解析、Mojang API
  src/download.rs        流式下载、SHA1 校验、解压
  src/install.rs         版本 jar / 库 / natives / 资源下载，生成启动配置
  src/auth.rs            账号认证接口（Microsoft 登录仍为占位，token 校验可用）
  src/launch.rs          构建 Java 启动命令并拉起进程
  src/vulkan_renderer.rs Vulkan 立方体皮肤渲染器（ash + SPIR-V）
  src/shaders/           GLSL 源码与编译后的 SPIR-V
assets/rust_lib/         本地构建产物（.so 被 .gitignore 忽略，由 CI 自动生成）
appveyor.yml             Linux CI：编译着色器 → 交叉编译 .so → 打包 APK
```

## 构建

```bash
# 本地开发（需要已安装 Flutter 与 Android SDK）
flutter pub get
flutter run

# 重新构建 Rust 核心库（需要 Android NDK 与 Rust 工具链）
cd rust_core
cargo build --release --target aarch64-linux-android
cp target/aarch64-linux-android/release/libmc_launcher_core.so ../assets/rust_lib/

# 修改 GLSL 后重新编译 SPIR-V
glslangValidator -V rust_core/src/shaders/vert.glsl -o rust_core/src/shaders/vert.spv
glslangValidator -V rust_core/src/shaders/frag.glsl -o rust_core/src/shaders/frag.spv
```

CI 会在 AppVeyor 上自动完成上述步骤，产物为 `app-release.apk`（仅 arm64）。

## 当前状态

已完成：界面外壳、Rust FFI 桥接、版本清单解析、Vulkan 离屏渲染与 PNG 回传、真实版本安装（jar / 库 / Linux natives / 资源对象 + SHA1/大小校验）、由安装配置生成 classpath 并启动游戏、FCL 公告数据源、CI 打包。

待完成：账号认证（OAuth 设备码流程）、Java 运行时自动探测/内置 JRE、Forge/Fabric 等派生版本支持。

> 启动时使用离线账号 `Player`（token 为空）。要进入正版服务器需先接入认证流程；游戏本体仍需要设备上存在可用的 Java 运行时。
