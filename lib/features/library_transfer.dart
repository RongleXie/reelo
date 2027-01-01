import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../data/library_repository.dart';
import '../data/library_transfer.dart';
import '../data/local_state_store.dart';

class LibraryTransferTile extends ConsumerStatefulWidget {
  const LibraryTransferTile({super.key});

  @override
  ConsumerState<LibraryTransferTile> createState() =>
      _LibraryTransferTileState();
}

class _LibraryTransferTileState extends ConsumerState<LibraryTransferTile> {
  bool _opening = false;

  Future<void> _open() async {
    if (_opening) return;
    final library = ref.read(libraryProvider.notifier);
    final container = ProviderScope.containerOf(context, listen: false);
    final recovering = library.needsHydrationRecovery;
    setState(() => _opening = true);
    try {
      await library.retryHydration();
    } catch (_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('片库读取失败，请重试')));
      }
      return;
    } finally {
      if (recovering) container.invalidate(libraryHydrationProvider);
      if (mounted) setState(() => _opening = false);
    }
    if (!mounted) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    await showDialog<void>(
      context: context,
      builder: (_) => const _TransferDialog(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      focusColor: colors.primary.withValues(alpha: .10),
      hoverColor: colors.primary.withValues(alpha: .06),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      leading: const Icon(Icons.sync_alt_rounded),
      title: const Text('手动同步片库'),
      subtitle: const Text('用同步码合并两台设备的收藏和观看进度'),
      trailing: _opening
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.chevron_right_rounded),
      onTap: _opening ? null : _open,
    );
  }
}

class _TransferDialog extends ConsumerStatefulWidget {
  const _TransferDialog();

  @override
  ConsumerState<_TransferDialog> createState() => _TransferDialogState();
}

class _TransferDialogState extends ConsumerState<_TransferDialog> {
  final _input = TextEditingController();
  LibraryTransfer? _preview;
  String? _message;
  bool _saving = false;
  bool _clipboardBusy = false;
  bool _needsReload = false;
  int _inputRevision = 0;
  MethodChannel? _transferChannel;
  int? _pendingPaste;
  int _lastRequest = 0;

  Future<void> _reload() async {
    if (_clipboardBusy || _saving) return;
    final library = ref.read(libraryProvider.notifier);
    final container = ProviderScope.containerOf(context, listen: false);
    _pendingPaste = null;
    setState(() => _clipboardBusy = true);
    try {
      await library.retryHydration();
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      setState(() {
        _needsReload = false;
        _message = '已重新读取本机片库，请重新确认合并或复制同步码';
      });
    } catch (_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        setState(() => _message = '片库读取失败，请重新读取后重试');
      }
    } finally {
      container.invalidate(libraryHydrationProvider);
      if (mounted) setState(() => _clipboardBusy = false);
    }
  }

  bool get _usesNativePaste =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.ohos;

  void _attachNativePaste(int viewId) {
    if (!mounted) return;
    _transferChannel?.setMethodCallHandler(null);
    _pendingPaste = null;
    _lastRequest = 0;
    _transferChannel = MethodChannel('reelo.transfer/$viewId')
      ..setMethodCallHandler(_handleNativePaste);
  }

  @override
  void dispose() {
    _transferChannel?.setMethodCallHandler(null);
    _input.dispose();
    super.dispose();
  }

  Future<void> _handleNativePaste(MethodCall call) async {
    if (!mounted || _saving || _clipboardBusy || _preview != null) return;
    final Object? value = call.arguments;
    if (call.method == 'pasteRequested') {
      if (value is int && value > _lastRequest) {
        _lastRequest = value;
        _pendingPaste = value;
      }
      return;
    }
    final pending = _pendingPaste;
    if (pending == null) return;
    if (call.method == 'pasteCode') {
      if (value case [int id, Object? code] when id == pending) {
        _pendingPaste = null;
        if (code is String) {
          _checkCode(code);
        } else {
          setState(() => _message = '同步码无效，请检查是否完整');
        }
      }
      return;
    }
    if (value != pending) return;
    final message = switch (call.method) {
      'pasteDenied' => '粘贴授权未通过，请手动输入同步码',
      'pasteEmpty' => '剪贴板为空，请先复制同步码或手动输入',
      'pasteOversized' => '同步码过长，无法粘贴',
      'pasteInvalid' => '剪贴板内容不是有效同步码，请手动输入',
      'pasteFailed' => '读取剪贴板失败，请手动输入同步码',
      _ => null,
    };
    if (message == null) return;
    _pendingPaste = null;
    setState(() => _message = message);
  }

  Future<void> _copy() async {
    if (_clipboardBusy || _saving || _needsReload) return;
    _pendingPaste = null;
    setState(() {
      _clipboardBusy = true;
      _message = null;
    });
    String message;
    var writingClipboard = false;
    try {
      final library = await ref.read(libraryProvider.notifier).savedSnapshot();
      if (!mounted) return;
      if (ModalRoute.of(context)?.isCurrent != true) {
        setState(() => _clipboardBusy = false);
        return;
      }
      if (!library.hasTransferData) {
        setState(() {
          _clipboardBusy = false;
          _message = '暂无已保存的收藏、追剧和观看进度';
        });
        return;
      }
      final code = LibraryTransfer.encode(library);
      writingClipboard = true;
      await Clipboard.setData(ClipboardData(text: code));
      message = '同步码已复制，请发送到自己的另一台设备';
    } on LocalStateConflict {
      _needsReload = true;
      message = '其他标签页已更新片库，请重新读取后重做操作。';
    } on LibraryWritePending {
      message = '片库仍在保存，请稍后重试';
    } on FormatException {
      message = '片库中有无法导出的记录，或同步码过长';
    } catch (_) {
      _needsReload = !writingClipboard;
      message = writingClipboard ? '复制失败，请检查剪贴板权限' : '片库读取失败，请重新读取后重试';
    }
    if (mounted) {
      setState(() {
        _clipboardBusy = false;
        if (ModalRoute.of(context)?.isCurrent == true) _message = message;
      });
    }
  }

  Future<void> _pasteAndPreview() async {
    if (_clipboardBusy || _saving) return;
    final inputRevision = _inputRevision;
    setState(() {
      _clipboardBusy = true;
      _message = null;
    });

    String? code;
    String? errorMessage;
    try {
      code = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } on PlatformException catch (error) {
      errorMessage = switch (error.code) {
        'paste_denied' => '粘贴授权未通过，请手动输入同步码',
        'paste_invalid' => '剪贴板内容不是有效同步码，请手动输入',
        'paste_failed' => '读取剪贴板失败，请手动输入同步码',
        _ => '读取剪贴板失败，请手动输入同步码',
      };
    } on MissingPluginException {
      errorMessage = '粘贴功能暂不可用，请手动输入同步码';
    } catch (_) {
      errorMessage = '读取剪贴板失败，请手动输入同步码';
    }

    if (!mounted) return;
    setState(() => _clipboardBusy = false);
    if (inputRevision != _inputRevision) return;
    if (errorMessage != null) {
      setState(() => _message = errorMessage);
    } else if (code == null || code.trim().isEmpty) {
      setState(() => _message = '剪贴板为空，请先复制同步码或手动输入');
    } else {
      _checkCode(code);
    }
  }

  void _check() {
    if (_clipboardBusy || _saving) return;
    _pendingPaste = null;
    _checkCode(_input.text);
  }

  void _checkCode(String code) {
    if (code.trim().length > LibraryTransfer.maxLength) {
      setState(() => _message = '同步码过长，无法导入');
      return;
    }
    try {
      final transfer = LibraryTransfer.decode(code);
      FocusScope.of(context).unfocus();
      setState(() {
        _message = null;
        _preview = transfer;
      });
    } on FormatException {
      setState(() => _message = '同步码无效，请检查是否完整');
    }
  }

  Future<void> _merge(LibraryTransfer transfer) async {
    if (_saving || _clipboardBusy || _needsReload) return;
    final route = ModalRoute.of(context)!;
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _saving = true;
      _message = null;
    });
    var message = '片库已合并';
    try {
      await ref.read(libraryProvider.notifier).mergeTransfer(transfer);
      if (mounted && route.isCurrent) Navigator.pop(context);
    } catch (error) {
      final conflict = error is LocalStateConflict;
      message = switch (error) {
        LocalStateConflict() => '其他标签页已更新片库，请重新读取后重做操作。',
        LibraryWritePending() => '片库仍在保存，请稍后重试',
        _ => '片库保存失败，请检查设备存储后重试',
      };
      if (mounted && route.isActive) {
        setState(() {
          _saving = false;
          _needsReload = conflict;
          _message = message;
        });
        return;
      }
    }
    if (messenger.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final local = ref.watch(libraryProvider);
    final preview = _preview;
    final merged = preview?.mergeInto(local) ?? local;
    final favorites =
        merged.favoriteWorkIds.length - local.favoriteWorkIds.length;
    final followed =
        merged.followedWorkIds.length - local.followedWorkIds.length;
    final counts = merged.followedEpisodeCounts.entries
        .where(
          (entry) =>
              local.followedWorkIds.contains(entry.key) &&
              local.followedEpisodeCounts[entry.key] != entry.value,
        )
        .length;
    final changed = merged.progressByWorkId.entries
        .where((entry) => entry.value != local.progressByWorkId[entry.key])
        .length;
    return AlertDialog(
      scrollable: true,
      title: Text(preview == null ? '手动同步片库' : '确认合并'),
      content: SizedBox(
        width: 360,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (preview == null) ...[
              Text(
                '本机有 ${local.favoriteWorkIds.length} 部收藏、${local.followedWorkIds.length} 部追剧、${local.progressByWorkId.length} 条观看进度。',
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed:
                    !local.hasTransferData || _clipboardBusy || _needsReload
                    ? null
                    : _copy,
                icon: const Icon(Icons.copy_rounded),
                label: Text(_clipboardBusy ? '处理中' : '复制本机同步码'),
              ),
              const SizedBox(height: 12),
              const Text('粘贴另一台设备的同步码，确认后合并。要同步回原设备，请将合并后的同步码复制回去。'),
              const SizedBox(height: 12),
              if (_usesNativePaste)
                SizedBox(
                  height: 48,
                  child: OhosView(
                    onPlatformViewCreated: _attachNativePaste,
                    viewType: 'reelo.secure_paste_button',
                  ),
                )
              else
                OutlinedButton.icon(
                  onPressed: _clipboardBusy ? null : _pasteAndPreview,
                  icon: const Icon(Icons.content_paste_rounded),
                  label: const Text('粘贴同步码并预览'),
                ),
              const SizedBox(height: 8),
              TextField(
                controller: _input,
                autocorrect: false,
                enableSuggestions: false,
                maxLines: 2,
                decoration: const InputDecoration(hintText: '也可以手动输入同步码'),
                onChanged: (_) {
                  _pendingPaste = null;
                  _inputRevision++;
                  if (_message != null) setState(() => _message = null);
                },
              ),
            ] else if (_saving) ...[
              const Text('正在合并片库，关闭窗口后会继续保存。'),
            ] else ...[
              Text(
                '新增 $favorites 部收藏、$followed 部追剧，更新 $counts 部追剧集数、$changed 条观看进度。',
              ),
              const SizedBox(height: 12),
              const Text('保留两台设备上的所有收藏和追剧，同一部剧采用较新的观看进度。本机设置和搜索记录会保留。'),
            ],
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_message!),
              ),
            if (_needsReload)
              TextButton(
                onPressed: _clipboardBusy || _saving ? null : _reload,
                child: Text(_clipboardBusy ? '正在读取' : '重新读取'),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_saving ? '关闭' : '取消'),
        ),
        if (preview == null)
          FilledButton(
            onPressed: _clipboardBusy ? null : _check,
            child: const Text('预览合并'),
          )
        else
          FilledButton(
            onPressed:
                _saving ||
                    _clipboardBusy ||
                    _needsReload ||
                    identical(merged, local)
                ? null
                : () => _merge(preview),
            child: Text(_saving ? '保存中' : '合并片库'),
          ),
      ],
    );
  }
}
