import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'ffi_bridge.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  runApp(const McLauncherApp());
}

class McLauncherApp extends StatelessWidget {
  const McLauncherApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Minecraft Launcher',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF121212),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF4e79a7),
          secondary: Color(0xFFf2c94c),
          surface: Color(0xFF1e1e2e),
        ),
      ),
      home: const LauncherHomePage(),
    );
  }
}

// ==================== 外壳：对应 FCL MainActivity ====================
class LauncherHomePage extends StatefulWidget {
  const LauncherHomePage({super.key});

  @override
  State<LauncherHomePage> createState() => _LauncherHomePageState();
}

class _LauncherHomePageState extends State<LauncherHomePage> {
  int _pageIndex = 0;
  bool _isInitialized = false;
  String _initMessage = '正在初始化 Rust 核心...';

  final List<Widget> _pages = [
    const MainHomePage(), // 首页（对应 FCL MainUI）
    const VersionsPage(), // 版本
    const InstallPage(), // 安装
  ];

  @override
  void initState() {
    super.initState();
    _initBridge();
  }

  Future<void> _initBridge() async {
    final bridge = McLauncherBridge();
    try {
      await bridge.init();
      setState(() {
        _isInitialized = true;
        _initMessage = '初始化完成 (Rust ${bridge.version})';
      });
    } catch (e) {
      setState(() {
        _isInitialized = true;
        _initMessage = '初始化失败: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _isInitialized
          ? Row(
              children: [
                // ========== 左侧窄侧边栏（对应 FCL 左菜单，仅图标） ==========
                NavigationRail(
                  selectedIndex: _pageIndex,
                  onDestinationSelected: (i) => setState(() => _pageIndex = i),
                  labelType: NavigationRailLabelType.none,
                  backgroundColor: const Color(0xFF5a6b8c),
                  elevation: 4,
                  groupAlignment: -0.9,
                  minWidth: 72,
                  destinations: const [
                    NavigationRailDestination(
                      icon: Icon(Icons.home, size: 32),
                      selectedIcon:
                          Icon(Icons.home, size: 32, color: Colors.white),
                      label: Text(''),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.build, size: 32),
                      selectedIcon:
                          Icon(Icons.build, size: 32, color: Colors.white),
                      label: Text(''),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.cloud_download, size: 32),
                      selectedIcon: Icon(Icons.cloud_download,
                          size: 32, color: Colors.white),
                      label: Text(''),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.games, size: 32),
                      selectedIcon:
                          Icon(Icons.games, size: 32, color: Colors.white),
                      label: Text(''),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.extension, size: 32),
                      selectedIcon:
                          Icon(Icons.extension, size: 32, color: Colors.white),
                      label: Text(''),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.settings, size: 32),
                      selectedIcon:
                          Icon(Icons.settings, size: 32, color: Colors.white),
                      label: Text(''),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.arrow_back, size: 32),
                      selectedIcon:
                          Icon(Icons.arrow_back, size: 32, color: Colors.white),
                      label: Text(''),
                    ),
                  ],
                ),

                // ========== 中间：3D 皮肤模型 + 游戏场景背景（主内容区） ==========
                Expanded(
                  flex: 4,
                  child: IndexedStack(
                    index: _pageIndex,
                    children: _pages,
                  ),
                ),

                // ========== 右侧面板：账户 + 版本 + 启动按钮（对应 FCL 右菜单） ==========
                Expanded(
                  flex: 1,
                  child: _buildRightPanel(),
                ),
              ],
            )
          : Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text(_initMessage),
                ],
              ),
            ),
    );
  }

  // 右侧面板：账户头像、账户状态、版本状态、设置、启动按钮
  Widget _buildRightPanel() {
    return Container(
      color: Colors.white.withValues(alpha: 0.1),
      child: Column(
        children: [
          const Spacer(flex: 1),

          // 右上角设置齿轮
          Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: IconButton(
                icon: const Icon(Icons.settings, color: Colors.white),
                onPressed: () {},
              ),
            ),
          ),

          // 账户头像
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            child: const CircleAvatar(
              radius: 40,
              backgroundColor: Color(0xFF4e79a7),
              child: Icon(Icons.person, size: 40, color: Colors.white),
            ),
          ),

          // 账户状态
          const Text(
            '没有账户',
            style: TextStyle(
                fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
          ),
          const SizedBox(height: 4),
          const Text(
            '点击添加账户',
            style: TextStyle(fontSize: 14, color: Colors.white70),
          ),

          const SizedBox(height: 32),

          // 版本状态
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.settings, color: Colors.white54, size: 24),
              const SizedBox(width: 8),
              const Text(
                '没有版本',
                style: TextStyle(fontSize: 16, color: Colors.white),
              ),
            ],
          ),

          const Spacer(flex: 2),

          // 启动按钮（对应 FCL start 按钮，右下角宽大按钮）
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: SizedBox(
              width: double.infinity,
              height: 60,
              child: ElevatedButton.icon(
                onPressed: () {
                  // 对应 FCL 启动按钮：launchVersion(Profiles.getSelectedVersion())
                },
                icon: const Icon(Icons.play_arrow, size: 30),
                label: const Text(
                  '启动',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green,
                  foregroundColor: Colors.white,
                  elevation: 12,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
            ),
          ),

          const Spacer(flex: 1),
        ],
      ),
    );
  }
}

// ==================== 首页：对应 FCL MainUI ====================
class MainHomePage extends StatefulWidget {
  const MainHomePage({super.key});

  @override
  State<MainHomePage> createState() => _MainHomePageState();
}

class _MainHomePageState extends State<MainHomePage> {
  // Vulkan 渲染器指针（对应 FCL SkinRenderer / SkinViewer）
  Pointer<Void>? _vulkanRenderer;
  bool _vulkanReady = false;
  Uint8List? _skinBytes; // 原始皮肤贴图（PNG），作为 Vulkan 输入
  Uint8List? _displayBytes; // Vulkan 渲染结果（编码为 PNG），供 Image.memory 显示
  int _skinWidth = 512;
  int _skinHeight = 512;
  bool _isLoading = false;
  String? _skinError;
  String _skinSource = '默认';

  @override
  void initState() {
    super.initState();
    // 对应 FCL defaultSkin()：立即显示嵌入式默认皮肤，不等网络下载
    _skinBytes = _generateDefaultSkin();
    // 初始化 Vulkan 渲染器（完全使用 Vulkan 实现 3D 皮肤模型）
    _initVulkanRenderer();
    // 异步尝试下载网络皮肤（可选增强，失败不影响默认皮肤显示）
    _downloadNetworkSkin();
  }

  /// 初始化 Vulkan 渲染器（对应 FCL SkinRenderer 初始化）
  Future<void> _initVulkanRenderer() async {
    try {
      final bridge = McLauncherBridge();
      await bridge.init();
      if (!mounted) return;

      // 创建 Vulkan 渲染器实例
      _vulkanRenderer = bridge.vulkanRendererNew();

      // 初始化 Vulkan（创建实例、设备、命令池等）
      final ret =
          bridge.vulkanRendererInit(_vulkanRenderer!, _skinWidth, _skinHeight);
      if (!mounted) return;

      if (ret == 0) {
        // 渲染一帧 3D 皮肤模型（完全使用 Vulkan）
        _renderSkinFrame(bridge);
        if (!mounted) return;
        setState(() {
          _vulkanReady = true;
        });
      } else {
        final err = bridge.vulkanRendererLastError();
        setState(() {
          _skinError = 'Vulkan 初始化失败: $err，显示默认皮肤';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _skinError = 'Vulkan 不可用: $e，显示默认皮肤';
      });
    }
  }

  /// 渲染皮肤帧（调用 Vulkan render_frame，完全使用 Vulkan 渲染）
  void _renderSkinFrame(McLauncherBridge bridge) {
    if (_vulkanRenderer == null || _skinBytes == null) return;

    final bufferSize = _skinWidth * _skinHeight * 4;
    final outData = malloc.allocate<Uint8>(bufferSize);

    try {
      final bytes = bridge.vulkanRendererRenderFrame(
        _vulkanRenderer!,
        _skinBytes!, // 始终用原始皮肤贴图作为输入，避免二次渲染污染
        _skinWidth,
        _skinHeight,
        outData.cast(),
        bufferSize,
      );

      if (bytes > 0 && mounted) {
        // Vulkan 回读的是原始 RGBA 像素，而 Image.memory 只接受编码图片，
        // 因此先编码成 PNG 再交给 Flutter 显示。
        final rgba = Uint8List.fromList(outData.asTypedList(bytes));
        final image = img.Image.fromBytes(
          width: _skinWidth,
          height: _skinHeight,
          bytes: rgba.buffer,
          bytesOffset: rgba.offsetInBytes,
          numChannels: 4,
        );
        setState(() {
          _displayBytes = Uint8List.fromList(img.encodePng(image));
          _skinSource = 'Vulkan 渲染';
        });
      } else if (bytes < 0 && mounted) {
        setState(() {
          _skinError = 'Vulkan 渲染失败: ${bridge.vulkanRendererLastError()}';
        });
      }
    } finally {
      malloc.free(outData);
    }
  }

  /// 下载网络皮肤（可选增强，失败不影响默认皮肤显示）
  /// 必须是 64x64 皮肤图集而非头像图片，否则 Vulkan 的头部 UV 映射会采错区域。
  /// 尝试多个源：Minotar → Visage
  Future<void> _downloadNetworkSkin() async {
    final urls = [
      'https://minotar.net/skin/Alex',
      'https://visage.surgeplay.com/skin/Alex',
    ];

    for (final url in urls) {
      try {
        print('尝试下载皮肤: $url');
        final response =
            await http.get(Uri.parse(url)).timeout(const Duration(seconds: 8));
        print('状态码: ${response.statusCode}, 字节: ${response.bodyBytes.length}');
        if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
          final skinImage = img.decodeImage(response.bodyBytes);
          if (skinImage != null && mounted) {
            setState(() {
              _skinBytes = Uint8List.fromList(img.encodePng(skinImage));
              _skinSource = url;
            });
            // 重新渲染 Vulkan 帧（仅在渲染器已就绪时）
            final bridge = McLauncherBridge();
            if (_vulkanReady && _vulkanRenderer != null) {
              _renderSkinFrame(bridge);
            }
            print('皮肤下载成功: $url');
            return;
          }
        }
      } catch (e) {
        print('下载失败 $url: $e');
      }
    }
    print('所有皮肤源都失败，保持默认皮肤');
  }

  /// 生成嵌入式默认皮肤（64x64 图集，对应 FCL alex.png）
  /// 按 Minecraft 头部 UV 布局填好六个面，避免立方体侧面透明。
  Uint8List _generateDefaultSkin() {
    final image = img.Image(width: 64, height: 64);
    final skin = img.ColorRgb8(222, 184, 135);
    final hair = img.ColorRgb8(210, 105, 30);

    void fill(int x0, int y0, int x1, int y1, img.ColorRgb8 color) {
      for (int y = y0; y < y1; y++) {
        for (int x = x0; x < x1; x++) {
          image.setPixel(x, y, color);
        }
      }
    }

    // 头部六个面：底、顶、右、正、左、后
    fill(16, 0, 24, 8, skin);
    fill(8, 0, 16, 8, hair);
    fill(0, 8, 8, 16, skin);
    fill(8, 8, 16, 16, skin);
    fill(16, 8, 24, 16, skin);
    fill(24, 8, 32, 16, skin);
    // 侧脸与后脸上半部分作为头发
    fill(0, 8, 8, 12, hair);
    fill(8, 8, 16, 12, hair);
    fill(16, 8, 24, 12, hair);
    fill(24, 8, 32, 12, hair);

    // 身体正面（绿衬衫）与腿部正面（棕裤子），供未来全身模型使用
    fill(20, 20, 24, 32, img.ColorRgb8(102, 178, 102));
    fill(4, 20, 8, 32, img.ColorRgb8(139, 69, 19));
    fill(20, 52, 24, 64, img.ColorRgb8(139, 69, 19));

    return Uint8List.fromList(img.encodePng(image));
  }

  /// 点击模型打开皮肤动画设置（对应 FCL SkinViewer.setOnTwoFingerTap）
  void _onSkinTapped() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('皮肤动画设置'),
        content: Text(
            '来源: $_skinSource\n尺寸: ${_skinWidth}x$_skinHeight\n渲染: ${_vulkanReady ? "Vulkan" : "默认"}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    // 清理 Vulkan 渲染器，并让仍在运行的异步回调不会继续使用已释放的指针
    final renderer = _vulkanRenderer;
    _vulkanRenderer = null;
    _vulkanReady = false;
    if (renderer != null) {
      final bridge = McLauncherBridge();
      bridge.vulkanRendererFree(renderer);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1a1a2e), Color(0xFF16213e)],
        ),
      ),
      child: Center(
        child: _buildSkinViewerPanel(),
      ),
    );
  }

  // 皮肤模型面板（对应 FCL SkinViewer）
  // 完全使用 Vulkan 渲染 3D 皮肤模型
  // 点击模型打开皮肤动画设置
  Widget _buildSkinViewerPanel() {
    if (!_vulkanReady && _skinBytes == null) {
      return const Center(
        child: CircularProgressIndicator(
          color: Color(0xFF4e79a7),
        ),
      );
    }

    if (_skinError != null && !_vulkanReady) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(_skinError!),
            const SizedBox(height: 16),
            if (_skinBytes != null)
              Image.memory(
                _displayBytes ?? _skinBytes!,
                width: _skinWidth.toDouble(),
                height: _skinHeight.toDouble(),
                fit: BoxFit.contain,
              ),
          ],
        ),
      );
    }

    return GestureDetector(
      onTap: _onSkinTapped,
      child: Center(
        child: _skinBytes != null
            ? Image.memory(
                _displayBytes ?? _skinBytes!,
                width: _skinWidth.toDouble(),
                height: _skinHeight.toDouble(),
                fit: BoxFit.contain,
              )
            : const Center(
                child: Text(
                  'Vulkan 渲染失败',
                  style: TextStyle(color: Colors.white54),
                ),
              ),
      ),
    );
  }
}

// ==================== 版本页面（保留原有，对应 FCL manageUI）====================
class VersionsPage extends StatefulWidget {
  const VersionsPage({super.key});

  @override
  State<VersionsPage> createState() => _VersionsPageState();
}

class _VersionsPageState extends State<VersionsPage> {
  List<dynamic> _versions = [];
  bool _loading = false;
  String _error = '';
  String? _selectedVersion;

  @override
  void initState() {
    super.initState();
    _loadVersions();
  }

  Future<void> _loadVersions() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final bridge = McLauncherBridge();
      await bridge.init();
      final soPath = bridge.soFilePath;
      if (soPath == null) throw StateError('Rust 动态库尚未初始化');
      // 该 FFI 是同步网络请求，放到后台 isolate 避免卡住 UI
      final jsonStr = await compute(fetchManifestInBackground, soPath);
      final data = jsonDecode(jsonStr) as Map<String, dynamic>;
      final versions = data['versions'] as List<dynamic>;
      final releases =
          versions.where((v) => v['type'] == 'release').take(20).toList();
      setState(() {
        _versions = releases;
        _loading = false;
        if (releases.isNotEmpty) {
          _selectedVersion = releases.first['id'] as String;
        }
      });
    } catch (e) {
      setState(() {
        _error = '加载版本失败: $e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error.isNotEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(_error, style: const TextStyle(color: Colors.red)),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        onPressed: _loadVersions,
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  itemCount: _versions.length,
                  itemBuilder: (context, index) {
                    final v = _versions[index];
                    final id = v['id'] as String;
                    final type = v['type'] as String;
                    final isSelected = _selectedVersion == id;
                    return ListTile(
                      leading: Icon(Icons.settings,
                          color: isSelected ? Colors.blue : null),
                      title: Text(id),
                      subtitle: Text(type),
                      selected: isSelected,
                      onTap: () {
                        setState(() => _selectedVersion = id);
                      },
                    );
                  },
                ),
    );
  }
}

// ==================== 安装页面（保留原有）====================
class InstallPage extends StatefulWidget {
  const InstallPage({super.key});

  @override
  State<InstallPage> createState() => _InstallPageState();
}

class _InstallPageState extends State<InstallPage> {
  final TextEditingController _versionController =
      TextEditingController(text: '1.20.1');
  Timer? _progressTimer;
  double _progress = 0.0;
  String _status = '等待中...';
  bool _installing = false;
  bool _launched = false;

  @override
  void dispose() {
    _progressTimer?.cancel();
    _versionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              '安装与启动',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _versionController,
              enabled: !_installing && !_launched,
              textAlign: TextAlign.center,
              decoration: const InputDecoration(
                labelText: 'Minecraft 版本',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            Text(_status),
            const SizedBox(height: 24),
            LinearProgressIndicator(value: _progress),
            const SizedBox(height: 24),
            if (!_installing && !_launched)
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: _startInstall,
                  icon: const Icon(Icons.download),
                  label: const Text('开始安装'),
                ),
              ),
            if (_installing)
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: null,
                  child: const Text('安装中...'),
                ),
              ),
            if (_launched)
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: _launchGame,
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('启动 Minecraft'),
                ),
              ),
            const SizedBox(height: 16),
            if (_launched)
              TextButton(
                onPressed: () => setState(() {
                  _launched = false;
                  _progress = 0.0;
                  _status = '等待中...';
                }),
                child: const Text('重置'),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _startInstall() async {
    final versionId = _versionController.text.trim();
    if (versionId.isEmpty) {
      setState(() => _status = '请输入版本号');
      return;
    }

    setState(() {
      _installing = true;
      _progress = 0.0;
      _status = '初始化安装...';
    });
    try {
      final bridge = McLauncherBridge();
      await bridge.init();
      final soPath = bridge.soFilePath;
      if (soPath == null) throw StateError('Rust 动态库尚未初始化');

      final gameDir = await _gameDirectory();
      final progressFile = File('$gameDir/install_progress.json');
      if (await progressFile.exists()) {
        await progressFile.delete();
      }
      _startProgressPolling(progressFile.path);

      final resultJson = await compute(
        installInBackground,
        InstallArgs(
          soPath: soPath,
          versionId: versionId,
          gameDir: gameDir,
          progressFile: progressFile.path,
        ),
      );
      final result = jsonDecode(resultJson) as Map<String, dynamic>;
      final error = result['error'] as String?;
      if (error != null) throw StateError(error);

      _stopProgressPolling();
      if (!mounted) return;
      setState(() {
        _progress = 1.0;
        _status =
            '安装完成：$versionId（库 ${result['libraries'] ?? 0} 个，资源 ${result['assets'] ?? 0} 个）';
        _installing = false;
        _launched = true;
      });
    } catch (e) {
      _stopProgressPolling();
      if (!mounted) return;
      setState(() {
        _installing = false;
        _status = '安装失败: $e';
      });
    }
  }

  Future<String> _gameDirectory() async {
    final dir = await getApplicationDocumentsDirectory();
    return '${dir.path}/minecraft';
  }

  void _startProgressPolling(String progressFile) {
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(const Duration(milliseconds: 300), (
      timer,
    ) async {
      try {
        final file = File(progressFile);
        if (!await file.exists()) return;
        final data =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        if (!mounted) return;
        final percent = (data['progress'] as num?)?.toInt() ?? 0;
        final stage = data['stage'] as String? ?? '安装中';
        final error = data['error'] as String?;
        setState(() {
          _progress = percent / 100.0;
          _status = error != null ? '安装失败: $error' : '$stage $percent%';
        });
      } catch (_) {
        // 进度文件可能正在被 Rust 侧重写，忽略瞬时解析失败
      }
    });
  }

  void _stopProgressPolling() {
    _progressTimer?.cancel();
    _progressTimer = null;
  }

  Future<void> _launchGame() async {
    setState(() {
      _status = '正在启动 Minecraft...';
    });
    try {
      final bridge = McLauncherBridge();
      await bridge.init();
      final soPath = bridge.soFilePath;
      if (soPath == null) throw StateError('Rust 动态库尚未初始化');
      final versionId = _versionController.text.trim();
      final gameDir = await _gameDirectory();
      // 该 FFI 会一直阻塞到游戏退出，必须放到后台 isolate
      final result = await compute(
        launchInBackground,
        LaunchArgs(
          soPath: soPath,
          versionId: versionId,
          gameDir: gameDir,
          authToken: '',
          authUuid: '',
          userName: 'Player',
        ),
      );
      if (!mounted) return;
      setState(() {
        _status = result.exitCode == 0
            ? '游戏已正常退出'
            : result.error.isNotEmpty
                ? '启动失败: ${result.error} (${result.exitCode})'
                : '游戏已退出 (退出码: ${result.exitCode})';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _status = '启动失败: $e';
      });
    }
  }
}
