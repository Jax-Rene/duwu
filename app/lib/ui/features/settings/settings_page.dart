import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../data/repositories/duwu_repository.dart';
import '../../../data/services/api_client.dart';
import '../../../data/services/file_export.dart';
import '../../../data/services/native_bridge.dart';
import '../../../data/services/update_service.dart';
import '../../core/clipboard.dart';
import '../../core/formatters.dart';
import '../../core/sheet_resource_scope.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import '../items/hidden_items_page.dart';
import '../items/order_import_page.dart';
import '../share/share_poster_page.dart';
import 'update_sheet.dart';
import 'widget_studio_page.dart';

enum _LocalClearRisk {
  safeCacheOnly,
  syncingBlocked,
  unboundLocalOnly,
  credentialsLocked,
  unsyncedLocalData,
  publicHttpSyncDisabled,
  lanHttpSyncDisabled,
  invalidServerSyncDisabled,
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.vm});

  final AppViewModel vm;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final TextEditingController _urlCtrl;
  late final TextEditingController _tokenCtrl;
  final _geminiKeyCtrl = TextEditingController();
  final _updateService = UpdateService();

  String? _statusMsg;
  bool _isError = false;
  bool _testing = false;
  bool _pastingServerConfig = false;
  String? _tokenBelongsToOrigin;
  bool _updatingFields = false;

  AiConfigStatus _aiStatus = const AiConfigStatus();
  String _selectedImageModel = 'gemini-nano-banana-3';
  bool _savingAi = false;
  bool _pastingGeminiKey = false;
  String? _aiMsg;
  bool _aiError = false;

  bool _checkingUpdate = false;
  bool _sendingTestNotification = false;
  bool _exportingBackup = false;
  bool _importingBackup = false;
  bool _cleaningUploads = false;
  bool _clearingLocal = false;
  String _currentVersion = kFallbackAppVersion;
  late String _savedUrlSnapshot;
  late String _savedTokenSnapshot;
  bool _routePopped = false;
  bool _watchedRoutePop = false;
  VoidCallback? _unregisterShortcutBlocker;

  static const _kClearConfirmPhrase = '清空';

  static const _imageModelOptions = [
    ('gemini-nano-banana-3', 'Nano Banana 3（推荐 · 最高精度）'),
    ('gemini-nano-banana-2.1', 'Nano Banana 2.1（高效通用）'),
    ('gemini-3.1-flash-lite-image', 'Nano Banana 2 Lite（极速轻量）'),
  ];

  @override
  void initState() {
    super.initState();
    final initialUrl = widget.vm.serverConfig.baseUrl.isEmpty
        ? kDefaultUpdateServer
        : widget.vm.serverConfig.baseUrl;
    _urlCtrl = TextEditingController(text: initialUrl);
    _tokenCtrl = TextEditingController(text: widget.vm.serverConfig.apiToken);
    _savedUrlSnapshot = initialUrl;
    _savedTokenSnapshot = widget.vm.serverConfig.apiToken;
    _unregisterShortcutBlocker = ShortcutNavigationGuard.registerBlocker(
      _hasActiveDraftOrWork,
    );
    if (widget.vm.serverConfig.isConfigured) {
      _tokenBelongsToOrigin = canonicalServerKey(
        widget.vm.serverConfig.baseUrl,
      );
    }
    _urlCtrl.addListener(_onUrlChanged);
    _tokenCtrl.addListener(_onTokenChanged);
    _loadMetaAndAi();
  }

  void _onUrlChanged() {
    if (_updatingFields) return;
    if (_tokenBelongsToOrigin == null || _tokenCtrl.text.isEmpty) return;
    final currentKey = canonicalServerKey(_urlCtrl.text);
    if (currentKey != _tokenBelongsToOrigin) {
      _updatingFields = true;
      try {
        _tokenCtrl.clear();
        _tokenBelongsToOrigin = null;
      } finally {
        _updatingFields = false;
      }
      if (mounted) {
        final isHttpsUpgrade =
            widget.vm.serverConfig.isConfigured &&
            isLegacyPublicHttpToHttpsUpgrade(
              widget.vm.serverConfig.baseUrl,
              _urlCtrl.text,
            );
        setState(() {
          _isError = false;
          _statusMsg = isHttpsUpgrade
              ? '检测到同一主机升级 HTTPS，请重新填写该服务器的 API Token 后再保存'
              : '服务器地址已变更，请填写新服务器的 API Token 后再保存';
        });
      }
    }
  }

  void _onTokenChanged() {
    if (_updatingFields) return;
    if (_tokenCtrl.text.trim().isNotEmpty) {
      _tokenBelongsToOrigin = canonicalServerKey(_urlCtrl.text);
    } else {
      _tokenBelongsToOrigin = null;
    }
  }

  Future<void> _loadMetaAndAi() async {
    final meta = await _updateService.getAppMeta();
    if (mounted) {
      setState(() => _currentVersion = meta.version);
    }
    if (widget.vm.serverConfig.isConfigured) {
      try {
        final ai = await widget.vm.getAiConfig();
        if (mounted) {
          setState(() {
            _aiStatus = ai;
            if (_imageModelOptions.any((e) => e.$1 == ai.imageModel)) {
              _selectedImageModel = ai.imageModel;
            }
          });
        }
      } catch (_) {}
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_watchedRoutePop) {
      final route = ModalRoute.of(context);
      if (route != null) {
        ShortcutNavigationGuard.markPoppableRoute(route);
        _watchedRoutePop = true;
        route.popped.whenComplete(() => _routePopped = true);
      }
    }
  }

  bool _hasActiveDraftOrWork() {
    if (!mounted || _routePopped) return false;
    return _testing ||
        _savingAi ||
        _checkingUpdate ||
        _sendingTestNotification ||
        _exportingBackup ||
        _importingBackup ||
        _cleaningUploads ||
        _clearingLocal ||
        _pastingServerConfig ||
        _pastingGeminiKey ||
        _geminiKeyCtrl.text.trim().isNotEmpty ||
        _urlCtrl.text != _savedUrlSnapshot ||
        _tokenCtrl.text != _savedTokenSnapshot;
  }

  @override
  void dispose() {
    _unregisterShortcutBlocker?.call();
    _urlCtrl.removeListener(_onUrlChanged);
    _tokenCtrl.removeListener(_onTokenChanged);
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    _geminiKeyCtrl.dispose();
    super.dispose();
  }

  Future<bool> _confirmInsecureLanHttpDialog(String normalizedUrl) async {
    final c = context.g;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surface,
        title: const Text('确认使用局域网明文 HTTP？', style: TextStyle(fontSize: 16)),
        content: Text(
          '地址 $normalizedUrl 未启用 HTTPS 加密，API Token 与物品数据将以明文在局域网内传输。\n\n仅建议在受信任的家庭或个人局域网自托管环境中使用；公网部署请务必启用 HTTPS。',
          style: TextStyle(fontSize: 13.5, height: 1.5, color: c.inkSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('取消', style: TextStyle(color: c.inkSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              '我已知晓，继续连接',
              style: TextStyle(color: c.ochre, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    return ok == true;
  }

  String _recordCounts(int items, int wishes, int archived) {
    final counts = [
      if (items > 0) '$items 件物品',
      if (wishes > 0) '$wishes 个心愿',
      if (archived > 0) '$archived 条已归档心愿',
    ];
    return counts.isEmpty ? '暂无记录' : counts.join('、');
  }

  Future<bool> _confirmInitialMergeDialog(ServerBindPlan plan) async {
    final c = context.g;
    final remote = plan.remoteSnapshot;
    final localParts = <String>[];
    if (plan.localItemsToUpload.isNotEmpty) {
      localParts.add('${plan.localItemsToUpload.length} 件物品');
    }
    if (plan.localWishesToUpload.isNotEmpty) {
      localParts.add('${plan.localWishesToUpload.length} 个心愿');
    }
    if (plan.localArchivedWishesToUpload.isNotEmpty) {
      localParts.add('${plan.localArchivedWishesToUpload.length} 条归档心愿');
    }
    final mediaNote = plan.localMediaToUploadCount > 0
        ? '，含 ${plan.localMediaToUploadCount} 张图片或凭证'
        : '';
    final dedupNote = plan.identicalLocalCount > 0
        ? '\n另有 ${plan.identicalLocalCount} 条记录相同，无需重复上传。'
        : '';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surface,
        scrollable: true,
        title: const Text('合并两边的记录？', style: TextStyle(fontSize: 16)),
        content: Text(
          '${plan.targetConfig.normalizedBaseUrl}\n\n'
          '服务器上已有 ${_recordCounts(remote.items.length, remote.wishes.length, remote.archivedWishes.length)}\n'
          '将从手机上传 ${localParts.join('、')}$mediaNote$dedupNote\n\n'
          '合并后，两边都能看到全部记录。',
          style: TextStyle(fontSize: 13.5, height: 1.5, color: c.inkSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('取消', style: TextStyle(color: c.inkSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              '合并并同步',
              style: TextStyle(color: c.ink, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<bool> _confirmSameServerHttpsUpgradeDialog(ServerBindPlan plan) async {
    final c = context.g;
    final remote = plan.remoteSnapshot;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surface,
        scrollable: true,
        title: const Text('确认升级为 HTTPS 连接？', style: TextStyle(fontSize: 16)),
        content: Text(
          '原地址：${plan.previousConfig.normalizedBaseUrl}\n'
          '新地址：${plan.targetConfig.normalizedBaseUrl}\n\n'
          '本机待同步变更：${plan.pendingSyncCount} 条\n'
          '待上传的照片和凭证：${plan.localMediaToUploadCount} 张\n'
          '本机现有记录：${_recordCounts(plan.localCachedItemCount, plan.localCachedWishCount, plan.localCachedArchivedWishCount)}\n'
          '目标服务器现有：${_recordCounts(remote.items.length, remote.wishes.length, remote.archivedWishes.length)}\n\n'
          '请确认两个地址都使用同一数据目录，包含原来的数据库和图片。\n\n'
          '同步风险提示：升级后会上传待同步的内容，再用服务器记录刷新本机。选错目录可能覆盖原记录。拿不准请先取消。',
          style: TextStyle(fontSize: 13.5, height: 1.5, color: c.inkSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('取消', style: TextStyle(color: c.inkSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              '确认同一服务器并升级',
              style: TextStyle(color: c.ochre, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<bool> _confirmServerSwitchDialog(ServerBindPlan plan) async {
    final c = context.g;
    final remote = plan.remoteSnapshot;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surface,
        scrollable: true,
        title: const Text('切换服务器？', style: TextStyle(fontSize: 16)),
        content: Text(
          '原服务器：${plan.previousConfig.normalizedBaseUrl}\n'
          '新服务器：${plan.targetConfig.normalizedBaseUrl}\n\n'
          '当前手机上有 ${_recordCounts(plan.localCachedItemCount, plan.localCachedWishCount, plan.localCachedArchivedWishCount)}\n'
          '切换后显示 ${_recordCounts(remote.items.length, remote.wishes.length, remote.archivedWishes.length)}\n\n'
          '原服务器的记录会保留。手机上的缓存将被替换，不会上传到新服务器。',
          style: TextStyle(fontSize: 13.5, height: 1.5, color: c.inkSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('取消', style: TextStyle(color: c.inkSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              '确认切换并替换缓存',
              style: TextStyle(color: c.crimson, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<bool> _confirmRecoverOriginalServerDialog(String normalizedUrl) async {
    final c = context.g;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surface,
        title: const Text('恢复原服务器连接', style: TextStyle(fontSize: 16)),
        content: Text(
          '$normalizedUrl\n\n保留本机清单和待同步记录。请确认这是原服务器，恢复后可继续同步。',
          style: TextStyle(fontSize: 13.5, height: 1.5, color: c.inkSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('取消', style: TextStyle(color: c.inkSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              '确认恢复',
              style: TextStyle(color: c.ink, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _saveAndTest() async {
    final url = _urlCtrl.text.trim();
    final token = _tokenCtrl.text.trim();
    if (url.isEmpty || token.isEmpty) {
      setState(() {
        _isError = true;
        _statusMsg = '请同时填写服务器地址与 API Token';
      });
      return;
    }

    final validation = validateServerUrl(url, allowInsecureLanHttp: false);
    var allowLanHttp = false;
    if (validation.status == ServerUrlStatus.requiresLanHttpConfirmation) {
      final alreadyAllowedSameOrigin =
          widget.vm.serverConfig.isConfigured &&
          widget.vm.serverConfig.allowInsecureLanHttp &&
          isSameServerUrl(widget.vm.serverConfig.baseUrl, url);
      if (alreadyAllowedSameOrigin) {
        allowLanHttp = true;
      } else {
        final confirmedLan = await _confirmInsecureLanHttpDialog(
          validation.normalizedBaseUrl,
        );
        if (!mounted) return;
        if (!confirmedLan) {
          setState(() {
            _isError = false;
            _statusMsg = '已取消局域网明文 HTTP 连接，本地配置未改动';
          });
          return;
        }
        allowLanHttp = true;
      }
    } else if (!validation.isAllowed) {
      setState(() {
        _isError = true;
        _statusMsg = validation.errorMessage;
      });
      return;
    }

    // Defensive cross-origin credential guard: require explicit token entry for
    // any server origin different from the currently bound server.
    if (widget.vm.serverConfig.isConfigured &&
        !isSameServerUrl(
          widget.vm.serverConfig.baseUrl,
          validation.normalizedBaseUrl,
        ) &&
        _tokenBelongsToOrigin != validation.canonicalKey) {
      _updatingFields = true;
      try {
        _tokenCtrl.clear();
        _tokenBelongsToOrigin = null;
      } finally {
        _updatingFields = false;
      }
      final isHttpsUpgrade = isLegacyPublicHttpToHttpsUpgrade(
        widget.vm.serverConfig.baseUrl,
        validation.normalizedBaseUrl,
      );
      setState(() {
        _isError = true;
        _statusMsg = isHttpsUpgrade
            ? '升级到 HTTPS 时，请重新填写该服务器的 API Token'
            : '切换到新服务器时，请重新填写该服务器的 API Token';
      });
      return;
    }

    final isLocked = widget.vm.isServerCredentialsLocked;
    if (isLocked) {
      final confirmed = await _confirmRecoverOriginalServerDialog(
        validation.normalizedBaseUrl,
      );
      if (!mounted) return;
      if (!confirmed) {
        setState(() {
          _isError = false;
          _statusMsg = '已取消恢复，本机记录保持不变';
        });
        return;
      }
    }

    setState(() {
      _testing = true;
      _statusMsg = null;
      _isError = false;
    });

    final cfg = ServerConfig(
      baseUrl: validation.normalizedBaseUrl,
      apiToken: token,
      allowInsecureLanHttp: allowLanHttp,
    );

    try {
      if (isLocked) {
        await widget.vm.recoverOriginalServerCredentials(cfg, confirmed: true);
        if (!mounted) return;
        _updatingFields = true;
        try {
          _urlCtrl.text = widget.vm.serverConfig.normalizedBaseUrl;
          _tokenBelongsToOrigin = widget.vm.serverConfig.canonicalKey;
          _savedUrlSnapshot = _urlCtrl.text;
          _savedTokenSnapshot = _tokenCtrl.text;
        } finally {
          _updatingFields = false;
        }
        await _loadMetaAndAi();
        if (mounted) {
          setState(() {
            _isError = false;
            _statusMsg = '已恢复原服务器连接，本机清单与待同步记录已保留，可继续同步';
          });
        }
        return;
      }

      final plan = await widget.vm.prepareServerBind(cfg);
      if (!mounted) return;

      if (plan.hasConflicts) {
        setState(() {
          _isError = true;
          _statusMsg = plan.buildConflictSummary();
        });
        return;
      }

      if (plan.needsUserConfirmation) {
        final confirmed = switch (plan.mode) {
          ServerBindMode.initialMerge => await _confirmInitialMergeDialog(plan),
          ServerBindMode.sameServerHttpsUpgrade =>
            await _confirmSameServerHttpsUpgradeDialog(plan),
          ServerBindMode.serverSwitch => await _confirmServerSwitchDialog(plan),
          ServerBindMode.initialAdoptRemote ||
          ServerBindMode.sameServerRenewal => true,
        };
        if (!mounted) return;
        if (!confirmed) {
          setState(() {
            _isError = false;
            _statusMsg = plan.mode == ServerBindMode.sameServerHttpsUpgrade
                ? '已取消 HTTPS 升级，本机数据、待同步队列与原配置保持不变'
                : '已取消绑定，本地数据与当前配置保持不变';
          });
          return;
        }
      }

      final bindResult = await widget.vm.commitServerBind(
        plan,
        confirmSameServerHttpsUpgrade:
            plan.mode == ServerBindMode.sameServerHttpsUpgrade,
      );
      if (!mounted) return;

      _updatingFields = true;
      try {
        _urlCtrl.text = widget.vm.serverConfig.normalizedBaseUrl;
        _tokenBelongsToOrigin = widget.vm.serverConfig.canonicalKey;
        _savedUrlSnapshot = _urlCtrl.text;
        _savedTokenSnapshot = _tokenCtrl.text;
      } finally {
        _updatingFields = false;
      }

      if (plan.mode == ServerBindMode.serverSwitch) {
        setState(() {
          _aiStatus = const AiConfigStatus();
          _aiMsg = null;
          _aiError = false;
        });
      }
      await _loadMetaAndAi();

      if (mounted) {
        final count = widget.vm.allItems.length;
        final hasRemainingUnsynced =
            widget.vm.pendingSyncCount > 0 || widget.vm.hasUnuploadedLocalMedia;
        final isSyncIncomplete =
            !bindResult.followUpSyncSucceeded ||
            widget.vm.lastSyncError != null ||
            hasRemainingUnsynced;
        final statusText = switch (plan.mode) {
          ServerBindMode.initialMerge =>
            isSyncIncomplete
                ? '已完成合并并绑定服务器，但后续同步未完成，请稍后重试同步'
                : '已完成合并并绑定服务器（当前库内 $count 件物品）',
          ServerBindMode.serverSwitch =>
            isSyncIncomplete
                ? '已切换至新服务器，但后续同步未完成，请稍后重试同步'
                : '已切换至新服务器并更新本地缓存（当前库内 $count 件物品）',
          ServerBindMode.sameServerRenewal =>
            isSyncIncomplete
                ? '已更新服务器凭证，但后续同步未完成，请稍后重试同步'
                : '已更新服务器凭证并完成同步（当前库内 $count 件物品）',
          ServerBindMode.sameServerHttpsUpgrade =>
            isSyncIncomplete
                ? (hasRemainingUnsynced
                      ? '已升级至 HTTPS 并保留本机离线队列与图片，但本次同步未完成，请稍后重试同步'
                      : '已升级至 HTTPS，但本次同步未完成，请稍后重试同步')
                : '已升级至 HTTPS 并完成同步（当前库内 $count 件物品）',
          ServerBindMode.initialAdoptRemote =>
            isSyncIncomplete
                ? '已绑定个人服务器，但后续同步未完成，请稍后重试同步'
                : '已连上个人服务器并完成同步（当前库内 $count 件物品）',
        };
        setState(() {
          _isError = isSyncIncomplete;
          _statusMsg = statusText;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isError = true;
          _statusMsg = formatUserFriendlyError(
            e,
            fallback: '连接失败，请检查服务器地址、Token 与网络连接',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _pasteServerConfig() async {
    if (_testing || _pastingServerConfig) return;
    _pastingServerConfig = true;
    final urlBefore = _urlCtrl.text;
    final tokenBefore = _tokenCtrl.text;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted ||
          _testing ||
          _urlCtrl.text != urlBefore ||
          _tokenCtrl.text != tokenBefore) {
        return;
      }
      final parsed = parsePastedServerConfig(
        data?.text ?? '',
        currentUrl: _urlCtrl.text,
        currentToken: _tokenCtrl.text,
        boundConfig: widget.vm.serverConfig,
      );
      if (!parsed.isError) {
        _updatingFields = true;
        try {
          if (_urlCtrl.text != parsed.url) {
            _urlCtrl.text = parsed.url;
          }
          if (_tokenCtrl.text != parsed.token) {
            _tokenCtrl.text = parsed.token;
          }
          _tokenBelongsToOrigin = parsed.token.trim().isNotEmpty
              ? canonicalServerKey(parsed.url)
              : null;
        } finally {
          _updatingFields = false;
        }
      }
      setState(() {
        _isError = parsed.isError;
        _statusMsg = parsed.message;
      });
    } catch (_) {
      // Never surface raw platform errors or clipboard contents in status text.
      if (!mounted || _testing) return;
      setState(() {
        _isError = true;
        _statusMsg = '无法读取剪贴板，请检查系统权限或在输入框中手动粘贴';
      });
    } finally {
      _pastingServerConfig = false;
    }
  }

  Future<void> _pasteGeminiKey() async {
    if (_savingAi || _pastingGeminiKey) return;
    _pastingGeminiKey = true;
    final before = _geminiKeyCtrl.text;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted || _savingAi || _geminiKeyCtrl.text != before) return;
      final raw = data?.text?.trim() ?? '';
      if (raw.isEmpty) {
        setState(() {
          _aiError = true;
          _aiMsg = '剪贴板为空，请先复制 Gemini API Key';
        });
        return;
      }
      _geminiKeyCtrl.value = TextEditingValue(
        text: raw,
        selection: TextSelection.collapsed(offset: raw.length),
      );
      setState(() {
        _aiError = false;
        _aiMsg = '已粘贴 Gemini API Key，请点击「保存 AI 配置到服务器」';
      });
    } catch (_) {
      // Never surface raw platform errors or clipboard contents in status text.
      if (!mounted || _savingAi) return;
      setState(() {
        _aiError = true;
        _aiMsg = '无法读取剪贴板，请检查系统权限或在输入框中手动粘贴';
      });
    } finally {
      _pastingGeminiKey = false;
    }
  }

  Future<void> _saveAiConfig() async {
    setState(() {
      _savingAi = true;
      _aiMsg = null;
      _aiError = false;
    });
    try {
      final updated = await widget.vm.saveAiConfig(
        apiKey: _geminiKeyCtrl.text.trim().isEmpty
            ? null
            : _geminiKeyCtrl.text.trim(),
        imageModel: _selectedImageModel,
      );
      if (mounted) {
        _geminiKeyCtrl.clear();
        setState(() {
          _aiStatus = updated;
          _aiError = false;
          _aiMsg = updated.configured
              ? '已保存至个人服务器（${updated.maskedKey}），拍照识物与手绘已就绪'
              : '模型偏好已保存，请填入 Gemini API Key 启用';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _aiError = true;
          _aiMsg = formatUserFriendlyError(e, fallback: 'AI 配置保存失败，请检查网络连接后重试');
        });
      }
    } finally {
      if (mounted) setState(() => _savingAi = false);
    }
  }

  Future<void> _manualCheckUpdate() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    try {
      final update = await _updateService.checkForUpdate(
        configuredServerUrl: widget.vm.serverConfig.baseUrl,
        allowInsecureLanHttp: widget.vm.serverConfig.allowInsecureLanHttp,
        ignoreSkipped: true,
      );
      if (!mounted) return;
      if (update == null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('当前已是最新版本 v$_currentVersion')));
      } else {
        await showAppUpdateSheet(
          context,
          info: update,
          updateService: _updateService,
        );
      }
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  Future<void> _sendTestNotification() async {
    if (_sendingTestNotification) return;
    final bridge = NativeBridgeService.instance;
    setState(() => _sendingTestNotification = true);
    try {
      final String message;
      if (!bridge.supportsLocalNotifications) {
        message = '测试提醒仅支持 Android';
      } else if (!await bridge.requestNotificationPermission()) {
        message = '未获得通知权限，请在系统设置中允许渡物发送通知';
      } else {
        if (!mounted) return;
        message = await bridge.showTestNotification()
            ? '已发送测试通知'
            : '通知未发出，请检查系统通知和「渡物轻提醒」开关';
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _sendingTestNotification = false);
    }
  }

  Future<bool> _confirmImportBackupDialog(
    int items,
    int wishes,
    int archived,
  ) async {
    final c = context.g;
    final note = widget.vm.serverConfig.isConfigured
        ? '已绑定服务器：将先提交至服务器，服务器写入成功后才会更新本地。'
        : '当前为本地模式：确认后将合并写入本地数据。';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surface,
        scrollable: true,
        title: const Text('确认导入并合并备份？', style: TextStyle(fontSize: 16)),
        content: Text(
          '本次备份包含 ${_recordCounts(items, wishes, archived)}。\n\n同 ID 的记录将被备份内容更新，其余现有本地记录会保留。\n$note',
          style: TextStyle(fontSize: 13.5, height: 1.5, color: c.inkSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('取消', style: TextStyle(color: c.inkSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              '确认导入',
              style: TextStyle(color: c.ink, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _openImportJsonDialog() async {
    if (_importingBackup) return;
    _importingBackup = true;
    final ctrl = TextEditingController();
    var ownedBySheet = false;
    try {
      final c = context.g;
      var submitting = false;
      String? errorMsg;

      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: c.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (ctx) {
          ownedBySheet = true;
          return SheetResourceScope(
            disposables: [ctrl],
            child: StatefulBuilder(
              builder: (ctx, setSheetState) => Padding(
                padding: EdgeInsets.fromLTRB(
                  20,
                  0,
                  20,
                  MediaQuery.of(ctx).viewInsets.bottom + 20,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SheetHandle(),
                      Text(
                        '导入 JSON 备份',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: c.ink,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '粘贴完整的 JSON 备份。同 ID 的记录会更新，其他本机记录会保留。',
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.45,
                          color: c.inkTertiary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: ctrl,
                        enabled: !submitting,
                        maxLines: 6,
                        onChanged: (_) {
                          if (errorMsg != null) {
                            setSheetState(() => errorMsg = null);
                          }
                        },
                        style: TextStyle(fontSize: 12.5, color: c.ink),
                        decoration: InputDecoration(
                          hintText: '{"items": [...], "wishes": [...]}',
                          suffixIcon: IconButton(
                            tooltip: '粘贴备份',
                            icon: const Icon(Icons.content_paste_rounded),
                            onPressed: submitting
                                ? null
                                : () async {
                                    final before = ctrl.value;
                                    try {
                                      final clip = await Clipboard.getData(
                                        Clipboard.kTextPlain,
                                      );
                                      if (!ctx.mounted ||
                                          submitting ||
                                          ctrl.value != before) {
                                        return;
                                      }
                                      final text = clip?.text?.trim() ?? '';
                                      if (text.isEmpty ||
                                          !text.startsWith('{')) {
                                        setSheetState(
                                          () => errorMsg =
                                              '剪贴板里没有 JSON 备份，请复制后重试',
                                        );
                                        return;
                                      }
                                      ctrl.value = TextEditingValue(
                                        text: text,
                                        selection: TextSelection.collapsed(
                                          offset: text.length,
                                        ),
                                      );
                                      setSheetState(() => errorMsg = null);
                                    } catch (_) {
                                      if (!ctx.mounted || submitting) return;
                                      setSheetState(
                                        () => errorMsg = '无法读取剪贴板，请在输入框内长按粘贴',
                                      );
                                    }
                                  },
                          ),
                          filled: true,
                          fillColor: c.surfaceSubtle,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      if (errorMsg != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          errorMsg!,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.4,
                            color: c.crimson,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 44,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: c.actionBg,
                            foregroundColor: c.actionFg,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: submitting
                              ? null
                              : () async {
                                  if (submitting) return;
                                  final raw = ctrl.text.trim();
                                  if (raw.isEmpty) {
                                    setSheetState(
                                      () => errorMsg = '请先粘贴 JSON 备份内容',
                                    );
                                    return;
                                  }
                                  setSheetState(() {
                                    submitting = true;
                                    errorMsg = null;
                                  });
                                  try {
                                    final preview = parseAndValidateBackupJson(
                                      raw,
                                    );
                                    if (!mounted) return;
                                    final confirmed =
                                        await _confirmImportBackupDialog(
                                          preview.items.length,
                                          preview.wishes.length,
                                          preview.archivedWishes.length,
                                        );
                                    if (!ctx.mounted) return;
                                    if (!confirmed) {
                                      setSheetState(() => submitting = false);
                                      return;
                                    }
                                    await widget.vm.importBackupJson(raw);
                                    if (ctx.mounted) Navigator.pop(ctx);
                                    if (mounted) {
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            '导入成功（当前库内 ${widget.vm.allItems.length} 件物品）',
                                          ),
                                        ),
                                      );
                                    }
                                  } catch (e) {
                                    if (ctx.mounted) {
                                      setSheetState(() {
                                        submitting = false;
                                        errorMsg = formatUserFriendlyError(
                                          e,
                                          fallback:
                                              'JSON 格式不正确或导入失败，请检查备份内容后重试',
                                        );
                                      });
                                    }
                                  }
                                },
                          child: Text(submitting ? '正在导入...' : '导入并合并'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
    } finally {
      if (!ownedBySheet) ctrl.dispose();
      _importingBackup = false;
    }
  }

  Future<void> _downloadZipBackup() async {
    if (_exportingBackup) return;
    setState(() => _exportingBackup = true);
    try {
      final bytes = await widget.vm.downloadBackupZip();
      final name = 'duwu-backup-${formatTodayIso()}.zip';
      final loc = await NativeBridgeService.instance.saveFileToDownloads(
        bytes: bytes,
        fileName: name,
        mimeType: 'application/zip',
      );
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('完整备份已保存到$loc')));
      }
    } on ExportCancelled {
      return;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              formatUserFriendlyError(e, fallback: '导出 ZIP 备份失败，请稍后重试'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exportingBackup = false);
    }
  }

  Future<void> _downloadCsvExport() async {
    if (_exportingBackup) return;
    setState(() => _exportingBackup = true);
    try {
      final bytes = await widget.vm.downloadExportCsv();
      final name = 'duwu-items-${formatTodayIso()}.csv';
      final loc = await NativeBridgeService.instance.saveFileToDownloads(
        bytes: bytes,
        fileName: name,
        mimeType: 'text/csv',
      );
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('CSV 表格已保存到$loc')));
      }
    } on ExportCancelled {
      return;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              formatUserFriendlyError(e, fallback: '导出 CSV 表格失败，请稍后重试'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exportingBackup = false);
    }
  }

  Future<void> _cleanupOrphanUploads() async {
    if (_cleaningUploads) return;
    final c = context.g;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surface,
        title: const Text('清理服务器孤儿图片', style: TextStyle(fontSize: 16)),
        content: Text(
          '将扫描服务器 uploads/ 目录，删除未被任何物品封面、凭证或心愿单引用的冗余图片。',
          style: TextStyle(fontSize: 13.5, color: c.inkSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('取消', style: TextStyle(color: c.inkSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              '开始清理',
              style: TextStyle(color: c.ink, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _cleaningUploads = true);
    try {
      final res = await widget.vm.cleanupOrphanUploads();
      final kb = (res.freedBytes / 1024).round();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '已清理 ${res.deletedCount} 个孤儿图片（释放 ${kb}KB，保留 ${res.remainingCount} 张）',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              formatUserFriendlyError(e, fallback: '清理孤儿图片失败，请稍后重试'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _cleaningUploads = false);
    }
  }

  ServerUrlValidation? _validateConfiguredServer(AppViewModel vm) =>
      vm.serverConfig.isConfigured
      ? validateServerUrl(
          vm.serverConfig.baseUrl,
          allowInsecureLanHttp: vm.serverConfig.allowInsecureLanHttp,
        )
      : null;

  bool _isCacheOnlyLocalState(AppViewModel vm) =>
      vm.serverConfig.isConfigured &&
      !vm.isServerCredentialsLocked &&
      (_validateConfiguredServer(vm)?.isAllowed ?? false) &&
      vm.pendingSyncCount == 0 &&
      vm.unuploadedLocalMediaCount == 0;

  _LocalClearRisk _resolveLocalClearRisk(AppViewModel vm) {
    if (vm.syncing || _testing || _importingBackup || _clearingLocal) {
      return _LocalClearRisk.syncingBlocked;
    }
    if (vm.isServerCredentialsLocked) {
      return _LocalClearRisk.credentialsLocked;
    }
    if (!vm.serverConfig.isConfigured) {
      return _LocalClearRisk.unboundLocalOnly;
    }
    if (vm.pendingSyncCount > 0 || vm.unuploadedLocalMediaCount > 0) {
      return _LocalClearRisk.unsyncedLocalData;
    }
    final validation = _validateConfiguredServer(vm);
    if (validation != null && !validation.isAllowed) {
      return switch (validation.status) {
        ServerUrlStatus.publicHttpRejected =>
          _LocalClearRisk.publicHttpSyncDisabled,
        ServerUrlStatus.requiresLanHttpConfirmation =>
          _LocalClearRisk.lanHttpSyncDisabled,
        _ => _LocalClearRisk.invalidServerSyncDisabled,
      };
    }
    return _LocalClearRisk.safeCacheOnly;
  }

  String _localDataSummary(AppViewModel vm) {
    final items = vm.rawAllItems.where((i) => !i.id.startsWith('seed_')).length;
    final wishes = vm.wishes.where((w) => !w.id.startsWith('seed_')).length;
    final archived = vm.archivedWishes
        .where((w) => !w.id.startsWith('seed_'))
        .length;
    final base = _recordCounts(items, wishes, archived);
    final hidden = vm.rawAllItems
        .where((i) => i.hidden && !i.id.startsWith('seed_'))
        .length;
    if (hidden > 0 && items > 0) {
      return '$base（含 $hidden 件隐藏物品）';
    }
    return base;
  }

  Future<void> _confirmClearLocalData() async {
    final vm = widget.vm;
    final c = context.g;
    void notify(String text) => ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(text)));
    final risk = _resolveLocalClearRisk(vm);
    if (risk == _LocalClearRisk.syncingBlocked) {
      notify('正在处理数据，请完成后再清空');
      return;
    }
    final cacheOnly = risk == _LocalClearRisk.safeCacheOnly;
    final isLockedClear = risk == _LocalClearRisk.credentialsLocked;
    final summary = _localDataSummary(vm);
    final pending = vm.pendingSyncCount;
    final media = vm.unuploadedLocalMediaCount;
    final origin = vm.serverConfig.canonicalKey;
    final warning = switch (risk) {
      _LocalClearRisk.safeCacheOnly => '服务器中的记录会保留。清空后可下拉刷新，重新获取服务器数据。',
      _LocalClearRisk.unboundLocalOnly => '尚未绑定服务器，本机可能是唯一副本。',
      _LocalClearRisk.credentialsLocked =>
        '凭证受限，无法确认服务器上的副本。继续永久清空将同时解除已失效的服务器绑定，之后可重新绑定服务器或导入备份；建议先备份或尝试恢复原连接。',
      _LocalClearRisk.unsyncedLocalData => '还有 $pending 条变更和 $media 张本地图片未同步。',
      _LocalClearRisk.publicHttpSyncDisabled =>
        '当前公网 HTTP 已暂停同步，清空后无法下拉刷新恢复。请先改用 HTTPS 并确认服务端数据，或先导出备份。',
      _LocalClearRisk.lanHttpSyncDisabled =>
        '局域网明文 HTTP 尚未确认，当前已暂停同步，清空后无法直接下拉刷新恢复。请先确认连接或改用 HTTPS，或先导出备份。',
      _LocalClearRisk.invalidServerSyncDisabled =>
        '当前服务器地址无效，已暂停同步，清空后无法下拉刷新恢复。请先修正地址并同步，或先导出备份。',
      _LocalClearRisk.syncingBlocked => '',
    };
    var confirmed = cacheOnly;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          backgroundColor: c.surface,
          scrollable: true,
          title: Text(
            cacheOnly ? '清空本地缓存？' : '永久清空本机记录？',
            style: const TextStyle(fontSize: 16),
          ),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '本机有 $summary。\n\n$warning',
                style: TextStyle(
                  fontSize: 14,
                  height: 1.5,
                  color: c.inkSecondary,
                ),
              ),
              if (!cacheOnly) ...[
                const SizedBox(height: 10),
                Text(
                  '未同步的内容将无法恢复。请先备份记录并单独保存照片和凭证。',
                  style: TextStyle(color: c.crimson, fontSize: 14),
                ),
                const SizedBox(height: 10),
                TextField(
                  decoration: const InputDecoration(labelText: '输入「清空」以确认'),
                  onChanged: (text) => update(
                    () => confirmed = text.trim() == _kClearConfirmPhrase,
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: confirmed ? () => Navigator.pop(ctx, true) : null,
              style: TextButton.styleFrom(foregroundColor: c.crimson),
              child: Text(cacheOnly ? '确认清空' : '永久清空'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || ok != true) return;
    if (risk != _resolveLocalClearRisk(vm) ||
        summary != _localDataSummary(vm) ||
        pending != vm.pendingSyncCount ||
        media != vm.unuploadedLocalMediaCount ||
        origin != vm.serverConfig.canonicalKey) {
      notify('数据状态已变化，请重新核对后再清空');
      return;
    }
    setState(() => _clearingLocal = true);
    try {
      await vm.clearLocalData();
      if (mounted) {
        if (isLockedClear) {
          setState(() {
            _statusMsg = null;
            _isError = false;
          });
        }
        notify(
          cacheOnly
              ? '已清空本地缓存'
              : (isLockedClear ? '已清空本机记录并解除失效绑定' : '已清空本机记录'),
        );
      }
    } catch (error) {
      if (mounted) {
        notify(formatUserFriendlyError(error, fallback: '未能清空本机记录，请稍后重试'));
      }
    } finally {
      if (mounted) setState(() => _clearingLocal = false);
    }
  }

  Future<void> _addCustomCategoryDialog() async {
    final c = context.g;
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surface,
        title: const Text('新增自定义分类', style: TextStyle(fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: '如：乐器 / 运动 / 书籍 / 厨具',
            filled: true,
            fillColor: c.surfaceSubtle,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('取消', style: TextStyle(color: c.inkSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: Text(
              '添加',
              style: TextStyle(color: c.ink, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    if (name != null && name.isNotEmpty) {
      await widget.vm.addCustomCategory(name);
    }
  }

  ({String label, Color color}) _resolveServerHeaderStatus(
    AppViewModel vm,
    ServerUrlValidation? serverValidation,
    DuwuColors c,
  ) {
    if (vm.isServerCredentialsLocked) {
      return (label: '凭证受限', color: c.crimson);
    }
    if (!vm.serverConfig.isConfigured) {
      return (label: '未绑定', color: c.ochre);
    }
    if (serverValidation != null && !serverValidation.isAllowed) {
      return switch (serverValidation.status) {
        ServerUrlStatus.requiresLanHttpConfirmation => (
          label: '需确认风险',
          color: c.ochre,
        ),
        ServerUrlStatus.publicHttpRejected => (
          label: '需改用 HTTPS',
          color: c.crimson,
        ),
        _ => (label: '配置需更新', color: c.crimson),
      };
    }
    if (vm.pendingSyncCount > 0) {
      return (label: '待同步 ${vm.pendingSyncCount} 条', color: c.ochre);
    }
    if (vm.unuploadedLocalMediaCount > 0) {
      return (label: '待上传图片 ${vm.unuploadedLocalMediaCount} 张', color: c.ochre);
    }
    return (label: '已绑定', color: c.sage);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final vm = widget.vm;

    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final reminders = vm.reminderSettings;
        final serverValidation = _validateConfiguredServer(vm);
        final serverHeaderStatus = _resolveServerHeaderStatus(
          vm,
          serverValidation,
          c,
        );
        return Scaffold(
          backgroundColor: c.canvas,
          appBar: AppBar(
            backgroundColor: c.canvas,
            title: const Text(
              '自托管与数据',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
            ),
            centerTitle: true,
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 44),
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '个人服务器',
                    style: TextStyle(fontSize: 12.5, color: c.inkTertiary),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      serverHeaderStatus.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: serverHeaderStatus.color,
                      ),
                    ),
                  ),
                ],
              ),
              if (vm.serverConfigWarning case final warning?) ...[
                const SizedBox(height: 8),
                Text(warning, style: TextStyle(fontSize: 13, color: c.crimson)),
              ],
              const SizedBox(height: 8),
              HairlineCard(
                radius: 18,
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _urlCtrl,
                      decoration: InputDecoration(
                        labelText: '服务器地址',
                        hintText: 'https://duwu.jaxrene.dev',
                        filled: true,
                        fillColor: c.surfaceSubtle,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _tokenCtrl,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: 'API Token (DUWU_API_TOKEN)',
                        filled: true,
                        fillColor: c.surfaceSubtle,
                        suffixIcon: IconButton(
                          icon: Icon(
                            Icons.content_paste_rounded,
                            size: 18,
                            color: c.inkSecondary,
                          ),
                          tooltip: '从剪贴板粘贴配置',
                          onPressed: _testing ? null : _pasteServerConfig,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 44,
                            child: FilledButton.tonal(
                              style: FilledButton.styleFrom(
                                backgroundColor: c.surfaceSubtle,
                                foregroundColor: c.ink,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: _testing ? null : _pasteServerConfig,
                              child: const Text(
                                '粘贴配置',
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: SizedBox(
                            height: 44,
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: c.actionBg,
                                foregroundColor: c.actionFg,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: _testing ? null : _saveAndTest,
                              child: Text(
                                _testing
                                    ? '校验中...'
                                    : (vm.isServerCredentialsLocked
                                          ? '恢复原服务器连接'
                                          : '保存并同步'),
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '可以粘贴「地址#Token」。点保存后才会连接服务器。',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.45,
                        color: c.inkTertiary,
                      ),
                    ),
                    if (serverValidation?.status ==
                        ServerUrlStatus.validLanHttp) ...[
                      const SizedBox(height: 6),
                      Text(
                        '当前通过局域网明文 HTTP 连接，请仅在受信任的局域网环境中使用。',
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.4,
                          color: c.ochre,
                        ),
                      ),
                    ],
                    if (serverValidation?.status ==
                        ServerUrlStatus.requiresLanHttpConfirmation) ...[
                      const SizedBox(height: 6),
                      Text(
                        vm.pendingSyncCount > 0
                            ? '局域网明文 HTTP 已暂停同步（${vm.pendingSyncCount} 条待同步），请点击「保存并同步」确认风险，或改用 HTTPS。'
                            : '局域网明文 HTTP 已暂停同步，请点击「保存并同步」确认风险，或改用 HTTPS。',
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.4,
                          color: c.ochre,
                        ),
                      ),
                    ],
                    if (serverValidation?.status ==
                        ServerUrlStatus.publicHttpRejected) ...[
                      const SizedBox(height: 6),
                      Text(
                        '公网 HTTP 已暂停同步。如果原服务器已支持 HTTPS，请把开头改为 https:// 并重新填写 API Token，再点击「保存并同步」。',
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.4,
                          color: c.crimson,
                        ),
                      ),
                    ],
                    if (serverValidation?.status ==
                        ServerUrlStatus.invalidUrl) ...[
                      const SizedBox(height: 6),
                      Text(
                        '服务器地址无效，已暂停同步。请修正为有效的 https:// 地址后点击「保存并同步」。',
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.4,
                          color: c.crimson,
                        ),
                      ),
                    ],
                    if (vm.serverConfig.isConfigured) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '电脑端可直接访问 ${vm.serverConfig.normalizedBaseUrl} 打开内置 Web 控制台',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: c.inkTertiary,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () async {
                              await copyTextWithFeedback(
                                context,
                                text: vm.serverConfig.normalizedBaseUrl,
                                successMessage: '已复制 Web 控制台地址',
                                failureMessage: '未能复制 Web 控制台地址，请重试',
                                sensitive: true,
                              );
                            },
                            child: Text(
                              '复制地址',
                              style: TextStyle(
                                fontSize: 12,
                                color: c.inkSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (_statusMsg != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _statusMsg!,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: _isError ? c.crimson : c.sage,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Gemini + Nano Banana AI Config Section
              Wrap(
                spacing: 12,
                runSpacing: 4,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'AI 识物与手绘贴图（Gemini / Nano Banana）',
                    style: TextStyle(fontSize: 12.5, color: c.inkTertiary),
                  ),
                  Text(
                    _aiStatus.configured
                        ? '已就绪 (${_aiStatus.maskedKey})'
                        : '未配置',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: _aiStatus.configured ? c.sage : c.ochre,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              HairlineCard(
                radius: 18,
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _geminiKeyCtrl,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: _aiStatus.configured
                            ? '更换 Gemini API Key（留空保持当前 Key）'
                            : 'Gemini API Key（AIza...）',
                        filled: true,
                        fillColor: c.surfaceSubtle,
                        suffixIcon: IconButton(
                          icon: Icon(
                            Icons.content_paste_rounded,
                            size: 18,
                            color: c.inkSecondary,
                          ),
                          tooltip: '粘贴剪贴板 Key',
                          onPressed: _savingAi ? null : _pasteGeminiKey,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: c.surfaceSubtle,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _selectedImageModel,
                          isExpanded: true,
                          dropdownColor: c.surface,
                          style: TextStyle(fontSize: 13.5, color: c.ink),
                          items: _imageModelOptions
                              .map(
                                (opt) => DropdownMenuItem(
                                  value: opt.$1,
                                  child: Text(opt.$2),
                                ),
                              )
                              .toList(),
                          onChanged: (v) {
                            if (v != null) {
                              setState(() => _selectedImageModel = v);
                            }
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 44,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: c.actionBg,
                          foregroundColor: c.actionFg,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: _savingAi ? null : _saveAiConfig,
                        child: Text(_savingAi ? '正在保存...' : '保存 AI 配置到服务器'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '支持拍照识物、订单批量导入、电商口令解析、手绘贴图与闲置出物文案；Key 仅保存在你的个人服务器。',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.45,
                        color: c.inkTertiary,
                      ),
                    ),
                    if (_aiMsg != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _aiMsg!,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: _aiError ? c.crimson : c.sage,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Custom Categories
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '自定义物品分类',
                    style: TextStyle(fontSize: 12.5, color: c.inkTertiary),
                  ),
                  GestureDetector(
                    onTap: _addCustomCategoryDialog,
                    child: Text(
                      '+ 新增分类',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: c.inkSecondary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              HairlineCard(
                radius: 18,
                padding: const EdgeInsets.all(14),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final builtIn in kItemCategories)
                      Chip(
                        label: Text(
                          builtIn,
                          style: const TextStyle(fontSize: 12.5),
                        ),
                        backgroundColor: c.surfaceSubtle,
                        side: BorderSide.none,
                        visualDensity: VisualDensity.compact,
                      ),
                    for (final custom in vm.customCategories)
                      InputChip(
                        label: Text(
                          custom,
                          style: const TextStyle(fontSize: 12.5),
                        ),
                        backgroundColor: c.surfaceSubtle,
                        side: BorderSide(color: c.hairline, width: 0.6),
                        visualDensity: VisualDensity.compact,
                        onDeleted: () => vm.removeCustomCategory(custom),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Local Reminder Notifications
              Text(
                '本地轻提醒（不打扰，仅关键节点）',
                style: TextStyle(fontSize: 12.5, color: c.inkTertiary),
              ),
              const SizedBox(height: 8),
              HairlineCard(
                radius: 18,
                child: Material(
                  type: MaterialType.transparency,
                  child: Column(
                    children: [
                      SwitchListTile.adaptive(
                        title: Text(
                          '开启本地通知提醒',
                          style: TextStyle(fontSize: 14, color: c.ink),
                        ),
                        subtitle: Text(
                          '保修到期前 30/7 天、冷静期满、保养周期到期',
                          style: TextStyle(fontSize: 12, color: c.inkTertiary),
                        ),
                        value: reminders.enabled,
                        activeTrackColor: c.actionBg,
                        onChanged: (v) => vm.updateReminderSettings(
                          reminders.copyWith(enabled: v),
                        ),
                      ),
                      if (reminders.enabled) ...[
                        Divider(height: 1, color: c.hairline),
                        SwitchListTile.adaptive(
                          dense: true,
                          title: Text(
                            '保修临期提醒',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: c.inkSecondary,
                            ),
                          ),
                          value: reminders.warrantyAlerts,
                          activeTrackColor: c.actionBg,
                          onChanged: (v) => vm.updateReminderSettings(
                            reminders.copyWith(warrantyAlerts: v),
                          ),
                        ),
                        SwitchListTile.adaptive(
                          dense: true,
                          title: Text(
                            '心愿冷静期满提醒',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: c.inkSecondary,
                            ),
                          ),
                          value: reminders.wishAlerts,
                          activeTrackColor: c.actionBg,
                          onChanged: (v) => vm.updateReminderSettings(
                            reminders.copyWith(wishAlerts: v),
                          ),
                        ),
                        SwitchListTile.adaptive(
                          dense: true,
                          title: Text(
                            '耗材 / 保养周期提醒',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: c.inkSecondary,
                            ),
                          ),
                          value: reminders.maintenanceAlerts,
                          activeTrackColor: c.actionBg,
                          onChanged: (v) => vm.updateReminderSettings(
                            reminders.copyWith(maintenanceAlerts: v),
                          ),
                        ),
                        SpecRow(
                          label: '测试提醒',
                          value: _sendingTestNotification ? '发送中...' : '发送',
                          onTap: _sendTestNotification,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),

              Text(
                '版本与更新',
                style: TextStyle(fontSize: 12.5, color: c.inkTertiary),
              ),
              const SizedBox(height: 8),
              HairlineCard(
                radius: 18,
                child: Column(
                  children: [
                    SpecRow(
                      label: '当前版本',
                      value: 'v$_currentVersion',
                      showDivider: false,
                    ),
                    SpecRow(
                      label: '应用更新',
                      value: _checkingUpdate ? '正在检查...' : '立即检查',
                      onTap: _manualCheckUpdate,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              Text(
                '数据与外观',
                style: TextStyle(fontSize: 12.5, color: c.inkTertiary),
              ),
              const SizedBox(height: 8),
              HairlineCard(
                radius: 18,
                child: Column(
                  children: [
                    SpecRow(
                      label: '电商链接导入',
                      value: '去导入',
                      showDivider: false,
                      onTap: () {
                        Navigator.of(context).push(
                          CupertinoPageRoute(
                            builder: (_) => OrderImportPage(vm: vm),
                          ),
                        );
                      },
                    ),
                    SpecRow(
                      label: '桌面小组件',
                      value: '配置',
                      onTap: () {
                        Navigator.of(context).push(
                          CupertinoPageRoute(
                            settings: const RouteSettings(
                              name:
                                  ShortcutNavigationGuard.widgetStudioRouteName,
                            ),
                            builder: (_) => WidgetStudioPage(vm: vm),
                          ),
                        );
                      },
                    ),
                    SpecRow(
                      label: '藏品与年度长图',
                      value: '制作',
                      onTap: () {
                        Navigator.of(context).push(
                          CupertinoPageRoute(
                            builder: (_) => SharePosterPage(vm: vm),
                          ),
                        );
                      },
                    ),
                    SpecRow(
                      label: '复制全量 JSON 备份',
                      value: '导出',
                      onTap: () async {
                        await copyTextWithFeedback(
                          context,
                          buildText: vm.exportBackupJson,
                          successMessage: '已复制全量 JSON 备份，需粘贴到安全位置保存，不含图片文件',
                          failureMessage: '未能复制全量 JSON 备份，请勿清空数据',
                          successDuration: const Duration(seconds: 6),
                          sensitive: true,
                          avoidBottomSystemOverlay: true,
                        );
                      },
                    ),
                    SpecRow(
                      label: '从 JSON 备份恢复数据',
                      value: '导入',
                      onTap: _openImportJsonDialog,
                    ),
                    if (vm.serverConfig.isConfigured) ...[
                      SpecRow(
                        label: '下载完整备份包（.zip 含全部图片）',
                        value: _exportingBackup ? '打包中...' : '下载',
                        onTap: _downloadZipBackup,
                      ),
                      SpecRow(
                        label: '导出物品清单表格（.csv）',
                        value: _exportingBackup ? '导出中...' : '下载',
                        onTap: _downloadCsvExport,
                      ),
                      SpecRow(
                        label: '清理服务器未引用孤儿图片',
                        value: _cleaningUploads ? '扫描中...' : '清理',
                        onTap: _cleanupOrphanUploads,
                      ),
                    ],
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                      decoration: BoxDecoration(
                        border: Border(
                          top: BorderSide(color: c.hairline, width: 0.6),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '外观模式',
                            style: TextStyle(fontSize: 14, color: c.ink),
                          ),
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: c.surfaceSubtle,
                              borderRadius: BorderRadius.circular(11),
                            ),
                            child: Row(
                              children: [
                                for (final opt in [
                                  (ThemeMode.system, '跟随系统'),
                                  (ThemeMode.light, '浅色纸感'),
                                  (ThemeMode.dark, '深色墨黑'),
                                ])
                                  Expanded(
                                    child: GestureDetector(
                                      onTap: () async {
                                        await vm.setThemeMode(opt.$1);
                                        if (mounted) setState(() {});
                                      },
                                      child: AnimatedContainer(
                                        duration: const Duration(
                                          milliseconds: 160,
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 7,
                                        ),
                                        decoration: BoxDecoration(
                                          color: vm.themeMode == opt.$1
                                              ? c.surface
                                              : Colors.transparent,
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        alignment: Alignment.center,
                                        child: Text(
                                          opt.$2,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: vm.themeMode == opt.$1
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                            color: vm.themeMode == opt.$1
                                                ? c.ink
                                                : c.inkSecondary,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    SpecRow(
                      label: '隐藏物件管理（也可长按首页「渡物」进入）',
                      value: '查看',
                      onTap: () {
                        Navigator.of(context).push(
                          CupertinoPageRoute(
                            builder: (_) => HiddenItemsPage(vm: vm),
                          ),
                        );
                      },
                    ),
                    SpecRow(
                      label: _isCacheOnlyLocalState(vm) ? '清空本地缓存' : '清空本地数据',
                      value: _clearingLocal
                          ? '清空中...'
                          : (vm.syncing || _testing || _importingBackup
                                ? '同步中...'
                                : '清空'),
                      valueColor:
                          (_clearingLocal ||
                              vm.syncing ||
                              _testing ||
                              _importingBackup)
                          ? c.inkTertiary
                          : c.crimson,
                      onTap: _confirmClearLocalData,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
