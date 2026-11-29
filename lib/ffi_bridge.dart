import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';

/// Minecraft 启动器 FFI 桥接：加载 Rust 动态库并声明 C ABI 函数
class McLauncherBridge {
  static final McLauncherBridge _instance = McLauncherBridge._internal();
  factory McLauncherBridge() => _instance;
  McLauncherBridge._internal();

  DynamicLibrary? _lib;
  bool _loaded = false;
  String? _soFilePath;

  /// 已提取的 .so 路径，供后台 isolate 直接加载（无需再次访问 assets）
  String? get soFilePath => _soFilePath;

  // FFI 函数指针（Dart 可调用类型）
  Pointer<Utf8> Function()? _mcVersion;
  void Function(Pointer<Utf8>)? _mcFreeString;
  Pointer<Utf8> Function()? _mcFetchVersionManifest;
  Pointer<Utf8> Function(int)? _mcFetchAnnouncement;
  int Function(Pointer<Utf8>, Pointer<Utf8>)? _mcDownloadFile;
  Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>)?
      _mcInstallVersion;
  Pointer<Utf8> Function()? _mcLastError;
  int Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>,
      Pointer<Utf8>)? _mcLaunch;

  // Vulkan 渲染 FFI 函数
  Pointer<Void> Function()? _vulkanRendererNew;
  int Function(Pointer<Void>, int, int)? _vulkanRendererInit;
  int Function(
    Pointer<Void>,
    Pointer<Uint8>,
    int,
    int,
    int,
    Pointer<Uint8>,
    int,
  )? _vulkanRendererRenderFrame;
  void Function(Pointer<Void>)? _vulkanRendererFree;
  Pointer<Utf8> Function()? _vulkanRendererVersion;
  Pointer<Utf8> Function()? _vulkanRendererLastError;

  /// 初始化并加载动态库（从 Flutter 资源提取到应用文档目录）
  Future<void> init() async {
    if (_loaded) return;

    final dir = await getApplicationDocumentsDirectory();
    final soFile = File('${dir.path}/libmc_launcher_core.so');

    // 每次启动都从资源重新写入，避免使用设备上缓存的旧 .so（可能带 libssl 依赖）
    final data =
        await rootBundle.load('assets/rust_lib/libmc_launcher_core.so');
    await soFile.writeAsBytes(data.buffer.asUint8List(), flush: true);

    await initFromPath(soFile.path);
  }

  /// 从指定路径加载动态库。后台 isolate 无法使用 rootBundle / path_provider，
  /// 因此由主 isolate 提取好文件后把路径传进来。
  Future<void> initFromPath(String path) async {
    if (_loaded) return;

    _soFilePath = path;
    if (Platform.isAndroid) {
      await Process.run('chmod', ['+x', path]);
    }

    _lib = DynamicLibrary.open(path);
    _bindFunctions();
    _loaded = true;
  }

  void _bindFunctions() {
    _mcVersion = _lib!
        .lookup<NativeFunction<Pointer<Utf8> Function()>>('mc_version')
        .asFunction<Pointer<Utf8> Function()>();
    _mcFreeString = _lib!
        .lookup<NativeFunction<Void Function(Pointer<Utf8>)>>('mc_free_string')
        .asFunction<void Function(Pointer<Utf8>)>();
    _mcFetchVersionManifest = _lib!
        .lookup<NativeFunction<Pointer<Utf8> Function()>>(
          'mc_fetch_version_manifest',
        )
        .asFunction<Pointer<Utf8> Function()>();
    _mcFetchAnnouncement = _lib!
        .lookup<NativeFunction<Pointer<Utf8> Function(Int32)>>(
          'mc_fetch_announcement',
        )
        .asFunction<Pointer<Utf8> Function(int)>();
    _mcDownloadFile = _lib!
        .lookup<NativeFunction<Int64 Function(Pointer<Utf8>, Pointer<Utf8>)>>(
          'mc_download_file',
        )
        .asFunction<int Function(Pointer<Utf8>, Pointer<Utf8>)>();
    // 旧的已提取 .so 可能没有安装接口：延迟报错，避免整个应用启动失败。
    try {
      _mcInstallVersion = _lib!
          .lookup<
              NativeFunction<
                  Pointer<Utf8> Function(
                    Pointer<Utf8>,
                    Pointer<Utf8>,
                    Pointer<Utf8>,
                  )>>('mc_install_version')
          .asFunction<
              Pointer<Utf8> Function(
                Pointer<Utf8>,
                Pointer<Utf8>,
                Pointer<Utf8>,
              )>();
    } catch (_) {
      _mcInstallVersion = null;
    }
    _mcLastError = _lib!
        .lookup<NativeFunction<Pointer<Utf8> Function()>>('mc_last_error')
        .asFunction<Pointer<Utf8> Function()>();
    _mcLaunch = _lib!
        .lookup<
            NativeFunction<
                Int32 Function(
                  Pointer<Utf8>,
                  Pointer<Utf8>,
                  Pointer<Utf8>,
                  Pointer<Utf8>,
                  Pointer<Utf8>,
                )>>('mc_launch')
        .asFunction<
            int Function(
              Pointer<Utf8>,
              Pointer<Utf8>,
              Pointer<Utf8>,
              Pointer<Utf8>,
              Pointer<Utf8>,
            )>();

    // Vulkan 渲染函数绑定
    _vulkanRendererNew = _lib!
        .lookup<NativeFunction<Pointer<Void> Function()>>(
          'vulkan_renderer_new',
        )
        .asFunction<Pointer<Void> Function()>();
    _vulkanRendererInit = _lib!
        .lookup<NativeFunction<Int32 Function(Pointer<Void>, Int32, Int32)>>(
          'vulkan_renderer_init',
        )
        .asFunction<int Function(Pointer<Void>, int, int)>();
    _vulkanRendererRenderFrame = _lib!
        .lookup<
            NativeFunction<
                Int32 Function(
                  Pointer<Void>,
                  Pointer<Uint8>,
                  Int32,
                  Int32,
                  Int32,
                  Pointer<Uint8>,
                  Int32,
                )>>('vulkan_renderer_render_frame')
        .asFunction<
            int Function(
              Pointer<Void>,
              Pointer<Uint8>,
              int,
              int,
              int,
              Pointer<Uint8>,
              int,
            )>();
    _vulkanRendererFree = _lib!
        .lookup<NativeFunction<Void Function(Pointer<Void>)>>(
          'vulkan_renderer_free',
        )
        .asFunction<void Function(Pointer<Void>)>();
    _vulkanRendererVersion = _lib!
        .lookup<NativeFunction<Pointer<Utf8> Function()>>(
          'vulkan_renderer_version',
        )
        .asFunction<Pointer<Utf8> Function()>();
    _vulkanRendererLastError = _lib!
        .lookup<NativeFunction<Pointer<Utf8> Function()>>(
          'vulkan_renderer_last_error',
        )
        .asFunction<Pointer<Utf8> Function()>();
  }

  String _consumeUtf8(Pointer<Utf8> ptr) {
    if (ptr.address == 0) return '';
    try {
      return ptr.toDartString();
    } finally {
      _mcFreeString!(ptr);
    }
  }

  /// 获取 Rust 库版本
  String get version {
    if (!_loaded) return 'not loaded';
    return _consumeUtf8(_mcVersion!());
  }

  /// 获取版本清单 JSON 字符串
  String fetchVersionManifest() {
    if (!_loaded) return 'not loaded';
    return _consumeUtf8(_mcFetchVersionManifest!());
  }

  /// 获取公告 JSON 字符串
  /// cn: true 使用中文源（Gitee），false 使用国际源（GitHub raw）
  String fetchAnnouncement({required bool cn}) {
    if (!_loaded) return 'not loaded';
    return _consumeUtf8(_mcFetchAnnouncement!(cn ? 1 : 0));
  }

  /// 下载文件，返回下载字节数；失败返回 -1
  int downloadFile(String url, String dest) {
    if (!_loaded) return -1;
    final urlPtr = url.toNativeUtf8();
    final destPtr = dest.toNativeUtf8();
    final result = _mcDownloadFile!(urlPtr, destPtr);
    malloc.free(urlPtr);
    malloc.free(destPtr);
    return result;
  }

  /// 安装指定版本，返回 JSON 结果。阻塞调用，需在后台 isolate 中使用。
  String installVersion({
    required String versionId,
    required String gameDir,
    required String progressFile,
  }) {
    if (!_loaded) return '{"error":"Rust 动态库未加载"}';
    if (_mcInstallVersion == null) {
      return '{"error":"当前 libmc_launcher_core.so 不包含安装接口，请重新构建 Rust 核心"}';
    }
    final vPtr = versionId.toNativeUtf8();
    final gPtr = gameDir.toNativeUtf8();
    final pPtr = progressFile.toNativeUtf8();
    try {
      return _consumeUtf8(_mcInstallVersion!(vPtr, gPtr, pPtr));
    } finally {
      malloc.free(vPtr);
      malloc.free(gPtr);
      malloc.free(pPtr);
    }
  }

  /// 获取上次错误信息
  String get lastError {
    if (!_loaded) return 'not loaded';
    return _consumeUtf8(_mcLastError!());
  }

  /// 启动 Minecraft（阻塞调用，返回退出码）
  int launch({
    required String versionId,
    required String gameDir,
    required String authToken,
    required String authUuid,
    required String userName,
  }) {
    if (!_loaded) return -1;
    final vPtr = versionId.toNativeUtf8();
    final gPtr = gameDir.toNativeUtf8();
    final tPtr = authToken.toNativeUtf8();
    final uPtr = authUuid.toNativeUtf8();
    final nPtr = userName.toNativeUtf8();

    final result = _mcLaunch!(vPtr, gPtr, tPtr, uPtr, nPtr);

    malloc.free(vPtr);
    malloc.free(gPtr);
    malloc.free(tPtr);
    malloc.free(uPtr);
    malloc.free(nPtr);

    return result;
  }

  // ==================== Vulkan 渲染方法 ====================

  /// 创建 Vulkan 渲染器实例，返回指针
  Pointer<Void> vulkanRendererNew() {
    if (!_loaded) return Pointer<Void>.fromAddress(0);
    return _vulkanRendererNew!();
  }

  /// 初始化 Vulkan 渲染器
  /// 返回：0 成功，-1 失败
  int vulkanRendererInit(Pointer<Void> rendererPtr, int width, int height) {
    if (!_loaded) return -1;
    return _vulkanRendererInit!(rendererPtr, width, height);
  }

  /// 渲染一帧 3D 皮肤模型
  /// 返回：写入的字节数，失败返回 -1
  int vulkanRendererRenderFrame(
    Pointer<Void> rendererPtr,
    Uint8List skinData,
    int width,
    int height,
    Pointer<Uint8> outData,
    int outLen,
  ) {
    if (!_loaded) return -1;
    final skinPtr = malloc.allocate<Uint8>(skinData.length);
    final skinTyped = skinPtr.asTypedList(skinData.length);
    skinTyped.setAll(0, skinData);
    try {
      return _vulkanRendererRenderFrame!(
        rendererPtr,
        skinPtr,
        skinData.length,
        width,
        height,
        outData,
        outLen,
      );
    } finally {
      malloc.free(skinPtr);
    }
  }

  /// 销毁 Vulkan 渲染器
  void vulkanRendererFree(Pointer<Void> rendererPtr) {
    if (!_loaded) return;
    _vulkanRendererFree!(rendererPtr);
  }

  /// 获取 Vulkan 渲染器版本
  String vulkanRendererVersion() {
    if (!_loaded) return 'not loaded';
    return _consumeUtf8(_vulkanRendererVersion!());
  }

  /// 获取 Vulkan 渲染器上次错误信息
  String vulkanRendererLastError() {
    if (!_loaded) return 'not loaded';
    return _consumeUtf8(_vulkanRendererLastError!());
  }
}

/// 后台 isolate 使用：拉取版本清单。
/// 同步 FFI（网络请求）会阻塞所在线程，因此必须放到 UI isolate 之外。
Future<String> fetchManifestInBackground(String soPath) async {
  final bridge = McLauncherBridge();
  await bridge.initFromPath(soPath);
  return bridge.fetchVersionManifest();
}

/// 可跨 isolate 传递的安装参数
class InstallArgs {
  final String soPath;
  final String versionId;
  final String gameDir;
  final String progressFile;

  const InstallArgs({
    required this.soPath,
    required this.versionId,
    required this.gameDir,
    required this.progressFile,
  });
}

/// 后台 isolate 使用：执行真实下载安装（阻塞调用）。
Future<String> installInBackground(InstallArgs args) async {
  final bridge = McLauncherBridge();
  await bridge.initFromPath(args.soPath);
  return bridge.installVersion(
    versionId: args.versionId,
    gameDir: args.gameDir,
    progressFile: args.progressFile,
  );
}

/// 可跨 isolate 传递的启动参数
class LaunchArgs {
  final String soPath;
  final String versionId;
  final String gameDir;
  final String authToken;
  final String authUuid;
  final String userName;

  const LaunchArgs({
    required this.soPath,
    required this.versionId,
    required this.gameDir,
    required this.authToken,
    required this.authUuid,
    required this.userName,
  });
}

/// 后台 isolate 的启动结果（包含 Rust 侧错误信息）
class LaunchResult {
  final int exitCode;
  final String error;

  const LaunchResult({required this.exitCode, required this.error});
}

/// 后台 isolate 使用：启动 Minecraft 并等待退出（阻塞调用）。
Future<LaunchResult> launchInBackground(LaunchArgs args) async {
  final bridge = McLauncherBridge();
  await bridge.initFromPath(args.soPath);
  final exitCode = bridge.launch(
    versionId: args.versionId,
    gameDir: args.gameDir,
    authToken: args.authToken,
    authUuid: args.authUuid,
    userName: args.userName,
  );
  return LaunchResult(
    exitCode: exitCode,
    error: exitCode < 0 ? bridge.lastError : '',
  );
}
