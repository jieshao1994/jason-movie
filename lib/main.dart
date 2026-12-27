import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const JasonMovieApp());
}

class JasonMovieApp extends StatelessWidget {
  const JasonMovieApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Jason Movie',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.teal,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

/// One playable item. [urls] are ordered: primary first, then backups.
/// Only add media that you own, have a licence for, or that is public domain.
class CatalogItem {
  const CatalogItem({
    required this.title,
    required this.urls,
    this.poster,
  });

  final String title;
  final List<String> urls;
  final String? poster;

  factory CatalogItem.fromJson(Map<String, dynamic> json) {
    final urls = <String>[];
    final rawUrls = json['urls'];
    if (rawUrls is List) {
      for (final value in rawUrls) {
        if (value is String && value.trim().isNotEmpty) {
          urls.add(value.trim());
        }
      }
    }
    final rawUrl = json['url'];
    if (rawUrl is String && rawUrl.trim().isNotEmpty) {
      urls.add(rawUrl.trim());
    }

    final rawPoster = json['poster'];
    return CatalogItem(
      title: (json['title'] as String?)?.trim().isNotEmpty == true
          ? (json['title'] as String).trim()
          : '未命名',
      urls: urls,
      poster: rawPoster is String && rawPoster.trim().isNotEmpty
          ? rawPoster.trim()
          : null,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'title': title,
        'urls': urls,
        if (poster != null) 'poster': poster,
      };

  bool get isValid =>
      urls.isNotEmpty &&
      urls.every((url) {
        final uri = Uri.tryParse(url);
        return uri != null &&
            (uri.scheme == 'https' || uri.scheme == 'http') &&
            uri.host.isNotEmpty;
      });
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const _storageKey = 'catalog_items_v1';

  final _titleController = TextEditingController();
  final _urlsController = TextEditingController();
  final _importController = TextEditingController();
  final _searchController = TextEditingController();

  List<CatalogItem> _items = const [];
  bool _loading = true;
  bool _importing = false;
  String _query = '';

  List<CatalogItem> get _visibleItems {
    if (_query.trim().isEmpty) return _items;
    final q = _query.trim().toLowerCase();
    return _items
        .where((item) => item.title.toLowerCase().contains(q))
        .toList(growable: false);
  }

  @override
  void initState() {
    super.initState();
    _loadSavedItems();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _urlsController.dispose();
    _importController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedItems() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_storageKey) ?? const <String>[];
      final items = <CatalogItem>[];
      for (final text in saved) {
        final decoded = jsonDecode(text);
        if (decoded is Map) {
          final item =
              CatalogItem.fromJson(Map<String, dynamic>.from(decoded));
          if (item.isValid) items.add(item);
        }
      }
      // First launch only: seed a public test stream so playback can be
      // verified immediately. Deleting it will not bring it back.
      if (prefs.getBool('seeded_test_stream_v1') != true) {
        items.insert(
          0,
          const CatalogItem(
            title: '测试流（Apple 官方示例，可删）',
            urls: [
              'https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_hevc/master.m3u8',
              'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8',
            ],
          ),
        );
        await prefs.setBool('seeded_test_stream_v1', true);
        _items = items;
        await _saveItems();
      }
      if (!mounted) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _saveItems() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _storageKey,
      _items.map((item) => jsonEncode(item.toJson())).toList(),
    );
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _addManualItem() async {
    final urls = _urlsController.text
        .split(RegExp(r'[\n,]'))
        .map((url) => url.trim())
        .where((url) => url.isNotEmpty)
        .toList();
    final item = CatalogItem(
      title: _titleController.text.trim().isEmpty
          ? '未命名'
          : _titleController.text.trim(),
      urls: urls,
    );
    if (!item.isValid) {
      _showMessage('请填写有效的 http/https 播放地址，每行一个，主地址放第一行。');
      return;
    }
    setState(() => _items = [item, ..._items]);
    await _saveItems();
    _titleController.clear();
    _urlsController.clear();
    _showMessage('已添加。');
  }

  /// Imports a JSON catalogue that you control, for example:
  /// {"items":[{"title":"示例","urls":["https://example.com/a.m3u8",
  /// "https://example.com/backup.m3u8"],"poster":"https://example.com/p.jpg"}]}
  /// A bare JSON list of the same objects is also accepted.
  Future<void> _importCatalog() async {
    final uri = Uri.tryParse(_importController.text.trim());
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty) {
      _showMessage('请填写有效的 JSON 目录地址。');
      return;
    }

    setState(() => _importing = true);
    try {
      final response = await http
          .get(uri, headers: const {'User-Agent': 'JasonMovie/1.0'})
          .timeout(const Duration(seconds: 15));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('HTTP ${response.statusCode}');
      }

      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      final List<dynamic> rawItems;
      if (decoded is List) {
        rawItems = decoded;
      } else if (decoded is Map && decoded['items'] is List) {
        rawItems = decoded['items'] as List<dynamic>;
      } else {
        throw const FormatException('JSON 格式不正确，需要列表或 {"items": [...]}。');
      }

      final imported = <CatalogItem>[];
      for (final raw in rawItems) {
        if (raw is Map) {
          final item = CatalogItem.fromJson(Map<String, dynamic>.from(raw));
          if (item.isValid) imported.add(item);
        }
      }
      if (imported.isEmpty) {
        throw const FormatException('目录里没有可播放的条目。');
      }

      if (!mounted) return;
      setState(() => _items = [...imported, ..._items]);
      await _saveItems();
      _showMessage('已导入 ${imported.length} 条。');
    } catch (error) {
      _showMessage('导入失败：$error');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _deleteItem(CatalogItem item) async {
    setState(() => _items = _items.where((e) => e != item).toList());
    await _saveItems();
  }

  void _openPlayer(CatalogItem item) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlayerPage(item: item),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Jason Movie')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            '添加你有授权播放的视频地址',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _titleController,
            decoration: const InputDecoration(
              labelText: '标题',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _urlsController,
            minLines: 2,
            maxLines: 5,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: '播放地址（m3u8 / mp4 等）',
              hintText: '第一行主地址，后面每行一个备用地址',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _addManualItem,
            icon: const Icon(Icons.add),
            label: const Text('添加'),
          ),
          const SizedBox(height: 24),
          const Text(
            '或导入你自己的 JSON 目录',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _importController,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'JSON 目录地址',
              hintText: 'https://example.com/catalog.json',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _importing ? null : _importCatalog,
            icon: _importing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.download),
            label: Text(_importing ? '导入中…' : '导入目录'),
          ),
          const SizedBox(height: 24),
          TextField(
            controller: _searchController,
            onChanged: (value) => setState(() => _query = value),
            decoration: const InputDecoration(
              labelText: '搜索已添加内容',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else if (_visibleItems.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: Center(child: Text('还没有内容，先添加一个播放地址。')),
            )
          else
            for (final item in _visibleItems)
              Card(
                child: ListTile(
                  leading: item.poster == null
                      ? const Icon(Icons.movie_outlined, size: 36)
                      : ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Image.network(
                            item.poster!,
                            width: 48,
                            height: 48,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) =>
                                const Icon(Icons.movie_outlined, size: 36),
                          ),
                        ),
                  title: Text(item.title),
                  subtitle: Text('${item.urls.length} 个播放源'),
                  trailing: IconButton(
                    tooltip: '删除',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => _deleteItem(item),
                  ),
                  onTap: () => _openPlayer(item),
                ),
              ),
        ],
      ),
    );
  }
}

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key, required this.item});

  final CatalogItem item;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  late final Player _player;
  late final VideoController _controller;
  StreamSubscription<String>? _errorSubscription;
  StreamSubscription<bool>? _bufferingSubscription;

  int _sourceIndex = 0;
  bool _buffering = true;
  bool _switching = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _player = Player();
    _controller = VideoController(_player);

    _bufferingSubscription = _player.stream.buffering.listen((buffering) {
      if (mounted) setState(() => _buffering = buffering);
    });
    _errorSubscription = _player.stream.error.listen(_handlePlaybackError);

    _openSource(0);
  }

  Future<void> _openSource(int index) async {
    if (index < 0 || index >= widget.item.urls.length) return;
    setState(() {
      _sourceIndex = index;
      _errorMessage = null;
      _buffering = true;
    });
    try {
      await _player.open(
        Media(
          widget.item.urls[index],
          httpHeaders: const {'User-Agent': 'JasonMovie/1.0'},
        ),
      );
    } catch (error) {
      await _handlePlaybackError(error.toString());
    }
  }

  Future<void> _handlePlaybackError(String error) async {
    if (!mounted || _switching) return;

    final nextIndex = _sourceIndex + 1;
    if (nextIndex < widget.item.urls.length) {
      _switching = true;
      _showMessage('当前播放源失败，正在切换到备用源 ${nextIndex + 1}。');
      await _openSource(nextIndex);
      _switching = false;
      return;
    }

    setState(() {
      _buffering = false;
      _errorMessage = error;
    });
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  void dispose() {
    _errorSubscription?.cancel();
    _bufferingSubscription?.cancel();
    _player.dispose();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.item.title),
        actions: [
          PopupMenuButton<double>(
            tooltip: '播放速度',
            icon: const Icon(Icons.speed),
            onSelected: (rate) => _player.setRate(rate),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 0.75, child: Text('0.75x')),
              PopupMenuItem(value: 1.0, child: Text('1.0x')),
              PopupMenuItem(value: 1.25, child: Text('1.25x')),
              PopupMenuItem(value: 1.5, child: Text('1.5x')),
              PopupMenuItem(value: 2.0, child: Text('2.0x')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Video(controller: _controller),
                if (_buffering && _errorMessage == null)
                  const Center(child: CircularProgressIndicator()),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '播放源 ${_sourceIndex + 1} / ${widget.item.urls.length}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                SelectableText(
                  widget.item.urls[_sourceIndex],
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (_errorMessage != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    '播放失败：$_errorMessage',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    FilledButton.icon(
                      onPressed: () => _openSource(_sourceIndex),
                      icon: const Icon(Icons.refresh),
                      label: const Text('重试当前源'),
                    ),
                    if (widget.item.urls.length > 1)
                      OutlinedButton.icon(
                        onPressed: () {
                          final next =
                              (_sourceIndex + 1) % widget.item.urls.length;
                          _openSource(next);
                        },
                        icon: const Icon(Icons.swap_horiz),
                        label: const Text('切换播放源'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
