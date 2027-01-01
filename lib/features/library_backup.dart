import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../data/library_backup.dart';
import '../data/library_repository.dart';
import '../data/local_state_store.dart';

class LibraryBackupTile extends ConsumerStatefulWidget {
  const LibraryBackupTile({super.key});

  @override
  ConsumerState<LibraryBackupTile> createState() => _LibraryBackupTileState();
}

class _LibraryBackupTileState extends ConsumerState<LibraryBackupTile> {
  bool _busy = false;

  Future<void> _open() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(libraryProvider.notifier).ensureReady();
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (_) => const _BackupDialog(),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('片库读取失败，请重试')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      focusColor: colors.primary.withValues(alpha: .10),
      hoverColor: colors.primary.withValues(alpha: .06),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      leading: const Icon(Icons.backup_outlined),
      title: const Text('完整备份与恢复'),
      subtitle: const Text('包含收藏、追剧、历史、搜索和播放偏好'),
      trailing: _busy
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.chevron_right_rounded),
      onTap: _busy ? null : _open,
    );
  }
}

class _BackupDialog extends ConsumerStatefulWidget {
  const _BackupDialog();

  @override
  ConsumerState<_BackupDialog> createState() => _BackupDialogState();
}

class _BackupDialogState extends ConsumerState<_BackupDialog> {
  final _input = TextEditingController();
  LibraryBackup? _preview;
  String? _message;
  bool _busy = false;
  bool _needsReload = false;

  Future<void> _reload() async {
    if (_busy) return;
    final library = ref.read(libraryProvider.notifier);
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() => _busy = true);
    try {
      await library.retryHydration();
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      setState(() {
        _needsReload = false;
        _message = '已重新读取本机片库，请重新确认恢复或复制备份';
      });
    } catch (_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        setState(() => _message = '片库读取失败，请重新读取后重试');
      }
    } finally {
      container.invalidate(libraryHydrationProvider);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _copy() async {
    if (_busy || _needsReload) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    var writingClipboard = false;
    try {
      final snapshot = await ref.read(libraryProvider.notifier).savedSnapshot();
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final code = LibraryBackup.encode(snapshot);
      writingClipboard = true;
      await Clipboard.setData(ClipboardData(text: code));
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        setState(() => _message = '完整备份已复制到剪贴板');
      }
    } on LocalStateConflict {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        setState(() {
          _needsReload = true;
          _message = '其他标签页已更新片库，请重新读取后重做操作；完整恢复需要重新确认。';
        });
      }
    } on LibraryWritePending {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        setState(() => _message = '片库仍在保存，请稍后重试');
      }
    } on FormatException catch (error) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        setState(() => _message = error.message);
      }
    } catch (_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        setState(() {
          _needsReload = !writingClipboard;
          _message = writingClipboard ? '备份复制失败，请检查剪贴板权限' : '片库读取失败，请重新读取后重试';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _readClipboard() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (text == null || text.trim().isEmpty) {
        setState(() => _message = '剪贴板为空，请先复制完整备份');
      } else {
        _input.text = text;
        _parse(text);
      }
    } on PlatformException {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        setState(() => _message = '读取剪贴板失败，请手动输入备份');
      }
    } on MissingPluginException {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        setState(() => _message = '读取剪贴板失败，请手动输入备份');
      }
    } catch (_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        setState(() => _message = '读取剪贴板失败，请手动输入备份');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _parse(String text) {
    try {
      setState(() {
        _preview = LibraryBackup.decode(text);
        _message = null;
      });
    } on FormatException catch (error) {
      setState(() {
        _preview = null;
        _message = error.message;
      });
    }
  }

  Future<void> _restore() async {
    final backup = _preview;
    if (_busy || _needsReload || backup == null) return;
    final route = ModalRoute.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('覆盖本机片库？'),
        content: const Text('完整恢复会替换本机收藏、追剧、观看进度、搜索历史和播放偏好。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('恢复'),
          ),
        ],
      ),
    );
    if (!mounted || !route.isCurrent || confirmed != true) return;
    setState(() => _busy = true);
    try {
      await ref.read(libraryProvider.notifier).replaceBackup(backup.snapshot);
      if (mounted && route.isCurrent) {
        Navigator.pop(context);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('完整备份已恢复')));
      }
    } on LocalStateConflict {
      if (mounted && route.isCurrent) {
        setState(() {
          _needsReload = true;
          _message = '其他标签页已更新片库，请重新读取后重做操作；完整恢复需要重新确认。';
        });
      }
    } on LibraryWritePending {
      if (mounted && route.isCurrent) {
        setState(() => _message = '片库仍在保存，请稍后重试');
      }
    } catch (_) {
      if (mounted && route.isCurrent) {
        setState(() => _message = '备份恢复失败，请检查设备存储');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _preview?.snapshot;
    return AlertDialog(
      scrollable: true,
      title: const Text('完整备份与恢复'),
      content: SizedBox(
        width: 380,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('备份包含收藏、追剧、观看进度、搜索历史、播放偏好和外观偏好。'),
            const SizedBox(height: 8),
            const Text('备份码未加密，请只保存到可信位置。'),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _busy || _needsReload ? null : _copy,
              icon: const Icon(Icons.copy_rounded),
              label: Text(_busy ? '处理中' : '复制完整备份'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : _readClipboard,
              icon: const Icon(Icons.content_paste_rounded),
              label: const Text('从剪贴板读取备份'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _input,
              maxLines: 3,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(hintText: '也可以手动输入完整备份'),
              onChanged: _parse,
            ),
            if (snapshot != null) ...[
              const SizedBox(height: 12),
              Text(
                '已解析 ${snapshot.favoriteWorkIds.length} 部收藏、'
                ' ${snapshot.followedWorkIds.length} 部追剧、'
                ' ${snapshot.progressByWorkId.length} 条观看进度。',
              ),
            ],
            if (_message != null) ...[
              const SizedBox(height: 12),
              Text(_message!),
            ],
            if (_needsReload)
              TextButton(
                onPressed: _busy ? null : _reload,
                child: Text(_busy ? '正在读取' : '重新读取'),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
        FilledButton(
          onPressed: _busy || _needsReload || snapshot == null
              ? null
              : _restore,
          child: const Text('恢复备份'),
        ),
      ],
    );
  }
}
