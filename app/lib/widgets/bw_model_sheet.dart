import 'package:flutter/material.dart';

import '../i18n/l10n.dart';
import '../models/settings.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../theme/stretch_segmented.dart';
import 'bw_approval.dart';

/// 模型与思考半抽屉（原型 09，2026-10-25 晚按用户对照图六再对齐）。
///
/// 结构（自上而下）：
/// - 抓手
/// - 标题行「模型」+ 右上 × 关闭；副标题「切换后对新消息生效」
/// - 模型行 = 全 App 统一的边框选项卡（BwOptionCard，2026-10-29
///   用户以审批模式图一为范式定版）：名称（主）+ 说明（副）；
///   当前项带「当前」徽标、端侧项带「端侧」徽标，配了模型目录的
///   带 ›（点进去选具体模型，沿用 2026-10-14 用户要求的两层结构）
/// - 分组「思考等级」+ 分段条（五档）；协议不区分档位时（后端 rLv
///   如实标注）只给开/关两段，不假装五档
///
/// **最大轮次不在这里改**（2026-10-25 用户明确定：「不要在这个模型
/// 抽屉里改」）—— 唯一入口在通用设置页的分段选择。选择语义不变：
/// 点选即生效并收起；选同一档不回调（不产生无意义写盘）；
/// 未配置（无 Key）的服务商不渲染。
Future<void> showModelSheet(
  BuildContext context, {
  required List<ModelProviderConfig> providers,
  required String? activeProviderId,
  String? currentProviderId,
  required ReasoningLevel reasoningLevel,
  ValueChanged<String>? onProviderSelected,
  ValueChanged<String>? onOpenModelCatalog,
  ValueChanged<ReasoningLevel>? onReasoningLevelChanged,
}) async {
  final h = Hue.of(context);
  // ★「当前」判据（2026-10-29 T2 第 6 条）：**不再只认用户显式点过的
  //   `activeProviderId`**。用户没点过时它是 null，而输入框胶囊显示的是
  //   `AppSettings.effectiveProvider`（models/settings.dart:733-749 会自动
  //   选中一个）⇒ 旧版胶囊上有模型名、抽屉里却没有任何「当前」。
  //   调用方把 `effectiveProvider?.id` 作为 [currentProviderId] 传进来
  //   （唯一口径，抽屉里**不重算**选择顺序）；只有旧调用没传时才退回
  //   `activeProviderId`（compat）。
  final currentId = currentProviderId ?? activeProviderId;
  // ★ 思考档位是否真生效（后端如实标注）：Anthropic / Responses 轨
  //   不读 reasoning_effort ⇒ 只给开/关两态。数据优先吃能力快照
  //   （rLv），没有快照时按 provider 协议推导。
  var levelsEffective = true;
  final currentProvider =
      providers.where((p) => p.id == currentId).firstOrNull;
  if (currentProvider != null) {
    levelsEffective =
        currentProvider.modelCapabilities[currentProvider.model]
                ?.reasoningLevelsEffective ??
            currentProvider.protocol.reasoningLevelsEffective;
  }
  final visible = providers
      .where((p) => p.isConfigured || AppSettings.isLocalConfig(p))
      .toList();

  await showModalBottomSheet<void>(
    enableDrag: false,
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: HSheet.defaultBarrierColor,
    isScrollControlled: true,
    sheetAnimationStyle: HSheet.routeAnimationStyle,
    shape: const RoundedRectangleBorder(),
    builder: (sheetCtx) => BwSheetShell(
      title: '模型',
      onDismissRequest: () => Navigator.of(sheetCtx).pop(),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            HSheet.horizontalPadding,
            0,
            HSheet.horizontalPadding,
            20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < visible.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                BwOptionCard(
                  h: h,
                  selected: visible[i].id == currentId,
                  title: visible[i].model.isNotEmpty
                      ? visible[i].model
                      : visible[i].name,
                  subtitle: [
                    if (visible[i].model.isNotEmpty) visible[i].name,
                    if (visible[i].modelCatalog.isNotEmpty)
                      '模型目录 · ${visible[i].modelCatalog.length} 个',
                    if (AppSettings.isLocalConfig(visible[i])) '端侧运行',
                  ].join(' · '),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (visible[i].id == currentId)
                        _Badge(h: h, label: '当前')
                      else if (AppSettings.isLocalConfig(visible[i]))
                        _Badge(h: h, label: '端侧'),
                      if (visible[i].modelCatalog.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Icon(AppIcons.chevronRight,
                            size: 17, color: h.textFaint),
                      ],
                    ],
                  ),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    // 配了模型目录 → 进目录选具体模型（选中即切
                    // provider + 换模型）；否则点选即切换。
                    if (visible[i].modelCatalog.isNotEmpty) {
                      onOpenModelCatalog?.call(visible[i].id);
                    } else {
                      onProviderSelected?.call(visible[i].id);
                    }
                  },
                ),
              ],
              const SizedBox(height: 14),
              Text(
                '思考等级',
                style: TextStyle(
                  fontSize: kBodySize,
                  fontWeight: FontWeight.w600,
                  color: h.text,
                ),
              ),
              const SizedBox(height: 10),
              // ★ 五档恒显（2026-10-26 用户令）：不管协议支不支持，
              // Auto/Off/Low/High/Max 五档都摆出来用同一条流体分段；
              // 不支持分档的协议把 Low/High/Max 禁用（变淡、点不动、
              // 拖不过去），只留 Auto 与 Off 可选 —— 旧版在不支持时
              // 换成「关/开」两档，用户问「不支持是前端还是后端」：
              // 是后端能力（rLv），前端如实禁用而不是藏起来。
              // 当前值若是被禁的档（从别的服务商带过来的），选中态
              // 按「开」处理落在 Auto 上。
              _SegBar(
                h: h,
                labels: [for (final v in ReasoningLevel.values) v.label],
                selected: levelsEffective
                    ? ReasoningLevel.values.indexOf(reasoningLevel)
                    : (reasoningLevel == ReasoningLevel.off
                        ? ReasoningLevel.values.indexOf(ReasoningLevel.off)
                        : ReasoningLevel.values.indexOf(ReasoningLevel.auto)),
                disabled: levelsEffective
                    ? const {}
                    : {
                        ReasoningLevel.values.indexOf(ReasoningLevel.low),
                        ReasoningLevel.values.indexOf(ReasoningLevel.high),
                        ReasoningLevel.values.indexOf(ReasoningLevel.max),
                      },
                onSelected: (i) {
                  final v = ReasoningLevel.values[i];
                  Navigator.of(sheetCtx).pop();
                  if (v != reasoningLevel) {
                    onReasoningLevelChanged?.call(v);
                  }
                },
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// 行尾徽标（当前 / 端侧）：浅底胶囊，两者同式（图六）。
class _Badge extends StatelessWidget {
  const _Badge({required this.h, required this.label});

  final Hue h;
  final String label;

  /// 构建行尾浅底胶囊徽标。
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: h.surface,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: kBodySize,
          fontWeight: FontWeight.w600,
          color: h.textDim,
        ),
      ),
    );
  }
}

/// 分段条（图六形态）：灰轨 + 选中白片（深色轨上则为浅灰片）。
class _SegBar extends StatelessWidget {
  const _SegBar({
    required this.h,
    required this.labels,
    required this.selected,
    required this.onSelected,
    this.disabled = const {},
  });

  final Hue h;
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;
  final Set<int> disabled;

  /// 构建弹性分段思考等级选择器。
  @override
  Widget build(BuildContext context) {
    // 与通用设置的分段控件同一套弹性拉伸动画（StretchSegmented），
    // 只换皮：白块＋轻投影（抽屉里是浅底托深字）。
    return StretchSegmented(
      labels: labels,
      selected: selected,
      onSelected: onSelected,
      disabled: disabled,
      trackColor: h.surface,
      blockColor: h.surfaceAlt,
      blockShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.08),
          blurRadius: 4,
          offset: const Offset(0, 1),
        ),
      ],
      selectedLabelColor: h.text,
      labelColor: h.textDim,
      fontSize: kBodySize,
    );
  }
}

/// 通用模型选择抽屉的返回结果（群聊角色、多智能体角色共用）。
class ProviderModelPick {
  const ProviderModelPick({
    required this.providerId,
    required this.modelId,
    this.followMain = false,
  });

  const ProviderModelPick.followMain()
      : providerId = null,
        modelId = null,
        followMain = true;

  final String? providerId;
  final String? modelId;
  final bool followMain;
}

class _ProviderSheetAction {
  const _ProviderSheetAction.followMain()
      : followMain = true,
        provider = null;

  const _ProviderSheetAction.select(this.provider) : followMain = false;

  final bool followMain;
  final ModelProviderConfig? provider;
}

class _CatalogPickResult {
  const _CatalogPickResult.back()
      : goBack = true,
        modelId = null;

  const _CatalogPickResult.model(this.modelId) : goBack = false;

  final bool goBack;
  final String? modelId;
}

/// 与主页 [showModelSheet] + 二级模型目录完全一致的通用模型选择抽屉。
///
/// 用于群聊角色模型分配、多智能体各角色模型配置等需要从已配置服务商里
/// 选出 `(providerId, modelId)` 的场景。点选带 `modelCatalog` 的服务商时
/// 自动下钻二级搜索目录，点返回可回到一级服务商列表。
Future<ProviderModelPick?> showProviderModelPickerSheet(
  BuildContext context, {
  required List<ModelProviderConfig> providers,
  String? selectedProviderId,
  String? selectedModelId,
  String title = '模型',
  bool allowFollowMain = false,
}) async {
  final visible = providers.where((p) => p.isConfigured).toList();
  final h = Hue.of(context);

  while (true) {
    if (!context.mounted) return null;
    final action = await showModalBottomSheet<_ProviderSheetAction>(
      enableDrag: false,
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: HSheet.defaultBarrierColor,
      isScrollControlled: true,
      sheetAnimationStyle: HSheet.routeAnimationStyle,
      shape: const RoundedRectangleBorder(),
      builder: (sheetCtx) {
        final followSelected =
            allowFollowMain && (selectedProviderId == null || selectedProviderId.isEmpty);
        return BwSheetShell(
          title: title,
          onDismissRequest: () => Navigator.of(sheetCtx).pop(),
          child: SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.65,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  HSheet.horizontalPadding,
                  0,
                  HSheet.horizontalPadding,
                  20,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (allowFollowMain) ...[
                      BwOptionCard(
                        h: h,
                        selected: followSelected,
                        title: tr('跟随主模型'),
                        trailing: followSelected
                            ? _Badge(h: h, label: tr('当前'))
                            : null,
                        onTap: () => Navigator.of(sheetCtx)
                            .pop(const _ProviderSheetAction.followMain()),
                      ),
                      if (visible.isNotEmpty) const SizedBox(height: 8),
                    ],
                    for (var i = 0; i < visible.length; i++) ...[
                      if (i > 0) const SizedBox(height: 8),
                      () {
                        final p = visible[i];
                        final isSelected =
                            !followSelected && p.id == selectedProviderId;
                        final displayModel = isSelected &&
                                selectedModelId != null &&
                                selectedModelId.isNotEmpty
                            ? selectedModelId
                            : p.model;
                        return BwOptionCard(
                          h: h,
                          selected: isSelected,
                          title: displayModel.isNotEmpty
                              ? displayModel
                              : p.name,
                          subtitle: [
                            if (displayModel.isNotEmpty) p.name,
                            if (p.modelCatalog.isNotEmpty)
                              '${tr('模型目录')} · ${p.modelCatalog.length} ${tr('个')}',
                          ].join(' · '),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isSelected)
                                _Badge(h: h, label: tr('当前')),
                              if (p.modelCatalog.isNotEmpty) ...[
                                const SizedBox(width: 6),
                                Icon(
                                  AppIcons.chevronRight,
                                  size: 17,
                                  color: h.textFaint,
                                ),
                              ],
                            ],
                          ),
                          onTap: () => Navigator.of(sheetCtx)
                              .pop(_ProviderSheetAction.select(p)),
                        );
                      }(),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );

    if (action == null) return null;
    if (action.followMain) return const ProviderModelPick.followMain();

    final p = action.provider!;
    if (p.modelCatalog.isEmpty) {
      return ProviderModelPick(providerId: p.id, modelId: p.model);
    }

    if (!context.mounted) return null;
    final catalogResult = await _showProviderCatalogSheet(
      context,
      provider: p,
      selectedProviderId: selectedProviderId,
      selectedModelId: selectedModelId,
    );
    if (catalogResult == null) return null;
    if (catalogResult.goBack) continue;
    return ProviderModelPick(
      providerId: p.id,
      modelId: catalogResult.modelId!,
    );
  }
}

/// 弹出指定服务商的二级模型搜索目录抽屉。
Future<_CatalogPickResult?> _showProviderCatalogSheet(
  BuildContext context, {
  required ModelProviderConfig provider,
  String? selectedProviderId,
  String? selectedModelId,
}) {
  final allModels = <String>{
    if (provider.model.trim().isNotEmpty) provider.model.trim(),
    for (final m in provider.modelCatalog)
      if (m.trim().isNotEmpty) m.trim(),
  }.toList(growable: false);

  return showModalBottomSheet<_CatalogPickResult>(
    enableDrag: false,
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: HSheet.defaultBarrierColor,
    isScrollControlled: true,
    sheetAnimationStyle: HSheet.routeAnimationStyle,
    shape: const RoundedRectangleBorder(),
    builder: (sheetCtx) => _ProviderCatalogSheetBody(
      providerName: provider.name,
      providerId: provider.id,
      defaultModel: provider.model,
      allModels: allModels,
      selectedProviderId: selectedProviderId,
      selectedModelId: selectedModelId,
      onBack: () => Navigator.of(sheetCtx).pop(const _CatalogPickResult.back()),
      onDismiss: () => Navigator.of(sheetCtx).pop(),
      onSelect: (id) =>
          Navigator.of(sheetCtx).pop(_CatalogPickResult.model(id)),
    ),
  );
}

/// 二级模型目录抽屉主体 —— `TextEditingController` 绑定到自身 [State.dispose]，
/// 确保抽屉退场动画完全结束后再销毁，绝不会在退场重建时触发
/// `TextEditingController was used after being disposed` → `_dependents.isEmpty` 崩溃。
class _ProviderCatalogSheetBody extends StatefulWidget {
  const _ProviderCatalogSheetBody({
    required this.providerName,
    required this.providerId,
    required this.defaultModel,
    required this.allModels,
    required this.selectedProviderId,
    required this.selectedModelId,
    required this.onBack,
    required this.onDismiss,
    required this.onSelect,
  });

  final String providerName;
  final String providerId;
  final String defaultModel;
  final List<String> allModels;
  final String? selectedProviderId;
  final String? selectedModelId;
  final VoidCallback onBack;
  final VoidCallback onDismiss;
  final ValueChanged<String> onSelect;

  /// 创建二级模型目录抽屉状态。
  @override
  State<_ProviderCatalogSheetBody> createState() =>
      _ProviderCatalogSheetBodyState();
}

class _ProviderCatalogSheetBodyState extends State<_ProviderCatalogSheetBody> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';

  /// 释放模型搜索输入控制器。
  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  /// 构建带搜索过滤的模型列表抽屉。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final filtered = _query.isEmpty
        ? widget.allModels
        : widget.allModels
            .where((m) => m.toLowerCase().contains(_query))
            .toList(growable: false);
    return BwSheetShell(
      title: '${widget.providerName} 的模型',
      onBack: widget.onBack,
      trailing: Text(
        '${filtered.length}',
        style: TextStyle(fontSize: kBodySize, color: h.textFaint),
      ),
      onDismissRequest: widget.onDismiss,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                HSheet.horizontalPadding,
                0,
                HSheet.horizontalPadding,
                12,
              ),
              child: HSheetSearchField(
                key: const Key('model-catalog-search'),
                controller: _searchCtrl,
                hint: tr('搜索模型'),
                onChanged: (v) =>
                    setState(() => _query = v.trim().toLowerCase()),
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.45,
              ),
              child: filtered.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Text(
                        tr('未找到匹配模型'),
                        style: TextStyle(
                          fontSize: kBodySize,
                          color: h.textDim,
                        ),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: filtered.length,
                      itemBuilder: (_, i) {
                        final id = filtered[i];
                        final isCurrent =
                            widget.providerId == widget.selectedProviderId &&
                                id ==
                                    (widget.selectedModelId ??
                                        widget.defaultModel);
                        return InkWell(
                          onTap: () => widget.onSelect(id),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: HSheet.horizontalPadding,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    id,
                                    style: TextStyle(
                                      fontSize: kBodySize,
                                      color: h.text,
                                    ),
                                  ),
                                ),
                                if (isCurrent)
                                  Icon(
                                    AppIcons.check,
                                    size: 18,
                                    color: h.accent,
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
            const SizedBox(height: HSpace.sm),
          ],
        ),
      ),
    );
  }
}

/// 供主页 [_pickFromCatalog] 复用的纯二级模型目录抽屉。
Future<String?> showModelCatalogSheet(
  BuildContext context, {
  required ModelProviderConfig provider,
  String? currentProviderId,
}) {
  return showModalBottomSheet<String>(
    enableDrag: false,
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: HSheet.defaultBarrierColor,
    isScrollControlled: true,
    sheetAnimationStyle: HSheet.routeAnimationStyle,
    shape: const RoundedRectangleBorder(),
    builder: (sheetCtx) => _ProviderCatalogSheetBody(
      providerName: provider.name,
      providerId: provider.id,
      defaultModel: provider.model,
      allModels: provider.modelCatalog,
      selectedProviderId: currentProviderId,
      selectedModelId: provider.model,
      onBack: () => Navigator.of(sheetCtx).pop(),
      onDismiss: () => Navigator.of(sheetCtx).pop(),
      onSelect: (id) => Navigator.of(sheetCtx).pop(id),
    ),
  );
}

