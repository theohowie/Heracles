import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../models/attachment.dart';
import '../models/message.dart';
import '../models/settings.dart';
import '../theme/app_theme.dart';
import '../services/agent_bridge.dart';
import '../services/goal_service.dart';
import '../theme/cupertino_kit.dart';
import 'input_mention_menu.dart';
import 'brand_icons.dart';
import 'bw_approval.dart';
import 'file_preview.dart';
import 'image_viewer.dart';
import 'stream_step.dart';
import 'bw_topbar.dart';
import 'tool_call_card.dart';

/// 消息行 —— 按类型分派到不同渲染。
class MessageRow extends StatelessWidget {
  const MessageRow({
    super.key,
    required this.message,
    this.metrics,
    this.stepDetail = StepDetail.standard,
    this.timestamp,
    this.feedback,
    this.onFeedback,
    this.onBranch,
    this.onEdit,
    this.onRevert,
  });

  final HMessage message;

  /// 该轮的缓存指标（仅助手消息显示）
  final TurnMetrics? metrics;

  /// 工作步骤展示档位 —— 决定工具卡片与原始输出的显示密度
  final StepDetail stepDetail;

  /// 这条回答的时间（2026-10-13，操作行右侧显示）
  final DateTime? timestamp;

  /// 用户对这条回答的反馈：null = 没投过
  final AnswerFeedback? feedback;

  /// 用户点了赞/踩
  final ValueChanged<AnswerFeedback>? onFeedback;

  /// 用户点了「新会话分支」—— 以这条回答为起点开一个新会话
  final VoidCallback? onBranch;

  /// 用户点了「编辑重发」—— 把这条**用户消息**的文本与附件放进输入框
  /// （2026-10-13，参考 DeepSeek 移动端：长按消息 → 编辑）
  final ValueChanged<String>? onEdit;

  /// 用户点了「撤销到此消息」—— 回滚此消息之后的工作区文件改动并回退对话
  final VoidCallback? onRevert;

  /// 按消息子类型分派并构建对应的对话行视图。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    // ⚠️ 这是对 sealed class 的**穷尽 switch** ——
    //    给 HMessage 新增子类时**必须**在这里补分支，否则编译不过。
    //    这是刻意的：新消息类型不可能被静默漏渲染。
    return switch (message) {
      // ★ 传 build context 给长按菜单（StatelessWidget 里
      //   `_showMessageMenu` 无法自取 —— 显式传，见该方法注释）
      HUserMessage(:final text, :final attachments) =>
        _user(h, text, attachments, message.id, context),
      HAssistantMessage(:final text, :final changes, :final bare) =>
          _assistant(context, h, text, changes, bare: bare),
      HToolCall() => _toolLine(context, message as HToolCall, stepDetail),
      HProgress(:final label) => _progress(h, label),
      HStepStream() => StreamStepView(
          step: message as HStepStream,
          // ★ 档位决定步骤的**默认**展开状态（精简=收起），
          //   用户点击后以用户为准（2026-10-13）
          detail: stepDetail,
        ),
      HBlocked() => _blocked(h, message as HBlocked),
      HRawOutput() => _rawOutput(h, message as HRawOutput),
      // 旧数据兼容：独立一条的变更报告（新数据已挂进助手消息内部）
      HChanges(:final files) => _changesCard(context, h, files),
    };
  }

  /// 工具调用 → **命令类工具用双层命令卡**，其它工具仍是纯文字行。
  ///
  /// ★ 2026-10-29（P1 第 2 条）：接线 —— `commandSurfaceOf(call) != null`
  /// ⇒ `ToolCallCard`。此前这里对**所有**工具都返回 `PlainToolLine`，
  /// 于是新双层命令卡成了只在测试里 `new` 的死代码：14 条 spec 测试全绿，
  /// 真机对话流里却永远看不到命令卡。
  ///
  /// 判据只用 `commandSurfaceOf`（后端结构化 surface 优先，判不出才回退到
  /// 工具名/参数标记）；**不按工具名猜执行面** —— 同一个 `run_shell_command`
  /// 既可能跑沙箱也可能跑手机，猜必错（见 `.docs/命令卡片要求-提示词.md`）。
  ///
  /// 非命令工具：摘要复用 `toolCallLabel`（动词表是唯一真相源）；明细按
  /// StepDetail 档位：精简档不显示参数，非完整档截断结果，完全展开档另附原始输出。
  Widget _toolLine(BuildContext context, HToolCall call, StepDetail detail) {
    if (commandSurfaceOf(call) != null) {
      return ToolCallCard(call: call, stepDetail: detail);
    }
    final running = call.status == ToolStatus.running;
    final failed = call.status == ToolStatus.failure;
    final lines = <String>[];
    if (detail.showArgs) {
      for (final e in call.args.entries) {
        lines.add('${e.key}: ${e.value}');
      }
    }
    final result = call.result;
    if (result != null && result.isNotEmpty) {
      lines.add(detail.fullResult
          ? result
          : (result.length > 120 ? '${result.substring(0, 120)}…' : result));
    }
    final raw = call.rawOutput;
    if (detail.showRawOutput && raw != null && raw.isNotEmpty) {
      lines.add(raw);
    }
    // ★ 2026-12-04（用户要求「输出流里点生成的文件名打开预览」）：
    //   文件类工具行尾给一个「查看」入口；路径缺失/失败不画（不制造假入口）。
    final previewPath = call.status == ToolStatus.failure
        ? null
        : _toolFilePath(call);
    // ★ 2026-12-08（用户参考图）：编辑/写文件行展示「编辑了 虚线文件名 +N -M」，
    //   点文件名打开统一预览抽屉，点「编辑了 / +N -M」弹出红绿 Diff 上拉抽屉。
    if (!failed && !running && isFileWritingTool(call.tool) && previewPath != null) {
      final fromRes = diffStatOf(call.result);
      final stat = fromRes.isDiff ? fromRes : estimatedDiffStatOf(call.args);
      return _FileEditToolRow(
        call: call,
        filePath: previewPath,
        stat: stat,
      );
    }
    if (!failed && !running && call.tool == 'create_pet_sprite') {
      final petPreview = _extractPetPreviewPath(call.result);
      final line = PlainToolLine(
        icon: AppIcons.image,
        summary: toolCallLabel(call.tool, call.args,
            running: running, failed: failed),
        detailLines: lines,
        initialExpanded: detail == StepDetail.fullyExpanded,
        openOnRowTap: petPreview != null,
        onOpen: petPreview == null
            ? null
            : () => showImageGalleryViewer(
                  context,
                  [ImageGalleryItem(src: petPreview, name: '像素宠物预览')],
                ),
      );
      if (petPreview == null) return line;
      final h = Hue.of(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          line,
          Padding(
            padding: const EdgeInsets.fromLTRB(HSpace.lg, 4, HSpace.lg, 8),
            child: GestureDetector(
              key: const Key('pet-tool-preview-card'),
              onTap: () => showImageGalleryViewer(
                context,
                [ImageGalleryItem(src: petPreview, name: '像素宠物预览')],
              ),
              child: Container(
                width: 140,
                height: 140,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: h.surfaceAlt,
                  borderRadius: BorderRadius.circular(HRadius.lg),
                  border: Border.all(color: h.border),
                ),
                child: Image.file(
                  File(petPreview),
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.none,
                ),
              ),
            ),
          ),
        ],
      );
    }
    return PlainToolLine(
      icon: call.tool == 'view_image'
          ? AppIcons.eye
          : (call.tool == 'render_html_to_image'
              ? AppIcons.image
              : (call.tool == 'run_shell_command'
                  ? AppIcons.terminal
                  : AppIcons.file)),
      summary: toolCallLabel(call.tool, call.args,
          running: running, failed: failed),
      detailLines: lines,
      initialExpanded: detail == StepDetail.fullyExpanded,
      openOnRowTap: (call.tool == 'view_image' ||
              call.tool == 'render_html_to_image') &&
          previewPath != null,
      onOpen: previewPath == null
          ? null
          : () => showFilePreview(context, previewPath, name: previewPath),
    );
  }

  /// 从 `create_pet_sprite` 工具结果 JSON 中提取 512×512 清晰预览 PNG 路径。
  String? _extractPetPreviewPath(String? rawResult) {
    if (rawResult == null || rawResult.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(rawResult);
      if (decoded is! Map) return null;
      final p = (decoded['preview_path'] ?? '').toString().trim();
      if (p.isNotEmpty && File(p).existsSync()) return p;
    } catch (_) {}
    return null;
  }

  /// 文件类工具的 `path`（没有就 null；只认会产出/读取真实文件的工具）。
  String? _toolFilePath(HToolCall call) {
    if (call.tool == 'render_html_to_image') {
      final out = (call.args['output_path'] ?? '').trim();
      if (out.isNotEmpty) return out;
      final html = (call.args['html_path'] ?? '').trim();
      if (html.isEmpty) return null;
      final dot = html.lastIndexOf('.');
      return '${dot > 0 ? html.substring(0, dot) : html}.png';
    }
    const fileTools = <String>{
      'read_file',
      'write_file',
      'edit',
      'read_document',
      'view_image',
    };
    if (!fileTools.contains(call.tool)) return null;
    final p = (call.args['path'] ?? call.args['file'] ?? '').trim();
    return p.isEmpty ? null : p;
  }

  static final RegExp _mdImgTagRe = RegExp(r'!\[[^\]]*\]\([^)\r\n]+\)');
  static final RegExp _mentionedImgRe = RegExp(
    r'(?<![A-Za-z0-9_./\\-])([A-Za-z0-9_./\\-]+\.(?:png|jpe?g|webp|gif))(?![A-Za-z0-9_./\\-])',
    caseSensitive: false,
  );

  /// 扫描正文中提到但未用 `![...](...)` 嵌入的本地图片文件名，若文件真实存在于工作区则自动内联展示。
  List<Widget> _autoInlineMentionedImages(BuildContext context, String text) {
    final baseDir = MarkdownImageScope.maybeOf(context);
    if ((baseDir ?? '').isEmpty && !text.contains('/')) return const [];
    final alreadyShown = <String>{};
    for (final m in _mdImgTagRe.allMatches(text)) {
      final inner = m.group(0) ?? '';
      final open = inner.indexOf('(');
      final close = inner.lastIndexOf(')');
      if (open > 0 && close > open) {
        final raw = inner.substring(open + 1, close);
        alreadyShown.add(resolveMarkdownImageSrc(raw, baseDir: baseDir));
      }
    }
    final stripped = text.replaceAll(_mdImgTagRe, ' ');
    final items = <({String alt, String rawSrc})>[];
    final seen = <String>{...alreadyShown};
    for (final m in _mentionedImgRe.allMatches(stripped)) {
      final raw = (m.group(1) ?? '').trim();
      if (raw.isEmpty || raw.startsWith('http://') || raw.startsWith('https://')) {
        continue;
      }
      final resolved = resolveMarkdownImageSrc(raw, baseDir: baseDir);
      if (resolved.isEmpty || !seen.add(resolved)) continue;
      if (!File(resolved).existsSync()) continue;
      items.add((alt: raw, rawSrc: raw));
    }
    if (items.isEmpty) return const [];
    return <Widget>[
      MarkdownImageGrid(images: items, baseDir: baseDir),
    ];
  }

  /// **变更报告卡片**（2026-10-22，用户点名要参考界面那个"已编辑 N 个文件"）。
  ///
  /// ```
  /// ┌────────────────────────────────────────┐
  /// │ </>  已编辑 4 个文件                      │
  /// │     +168 −31                            │
  /// │ ─────────────────────────────────────── │
  /// │    app/lib/services/local_agent.dart  +58 −1 │
  /// │    ...                                  │
  /// └────────────────────────────────────────┘
  /// ```
  ///
  /// ## 数字的可信性
  ///
  /// 来自**工具结果里的 diff**（`diffStatOf`），不是模型自报 ——
  /// 模型说"我改了 3 个文件"可能撒谎，diff 不会。所以这里可以直接当事实展示。
  Widget _changesCard(BuildContext context, Hue h, List<HChangeFile> files) {
    final totalAdded = files.fold<int>(0, (s, f) => s + f.added);
    final totalRemoved = files.fold<int>(0, (s, f) => s + f.removed);
    final green = HColors.successOn(h.dark);
    final red = HColors.errorOn(h.dark);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: HSpace.md),
      decoration: BoxDecoration(
        color: h.surfaceAlt,
        borderRadius: BorderRadius.circular(HRadius.md),
        border: Border.all(color: h.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
                HSpace.md, HSpace.sm + 2, HSpace.md, HSpace.sm),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: h.bg,
                    borderRadius: BorderRadius.circular(HRadius.sm),
                  ),
                  child: Icon(AppIcons.code, size: 16, color: h.accent),
                ),
                const SizedBox(width: HSpace.sm + 2),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '已编辑 ${files.length} 个文件',
                      style: TextStyle(
                        fontSize: kBodySize,
                        fontWeight: FontWeight.w700,
                        color: h.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Text('+$totalAdded',
                            style: TextStyle(
                                fontSize: kBodySize,
                                fontWeight: FontWeight.w600,
                                color: green)),
                        const SizedBox(width: 6),
                        Text('−$totalRemoved',
                            style: TextStyle(
                                fontSize: kBodySize,
                                fontWeight: FontWeight.w600,
                                color: red)),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
          Divider(height: 1, color: h.border),
          // ★ 最多同时展示 4 个文件；超出 4 个时在卡片内部上下滚动查看
          if (files.length <= 4)
            for (final f in files) _changeFileRow(context, h, f, green, red)
          else
            _ChangesFileScrollList(
              itemCount: files.length,
              itemBuilder: (ctx, idx) =>
                  _changeFileRow(ctx, h, files[idx], green, red),
            ),
        ],
      ),
    );
  }

  Widget _changeFileRow(
    BuildContext context,
    Hue h,
    HChangeFile f,
    Color green,
    Color red,
  ) {
    return InkWell(
      key: Key('changed-file-${f.path}'),
      onTap: () => showFilePreview(context, f.path, name: f.path),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: HSpace.md, vertical: 5),
        child: Row(
          children: [
            Expanded(
              child: Text(
                f.path,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: kMonoFontFamily,
                  fontFamilyFallback: kMonoFallback,
                  fontSize: kBodySize,
                  color: h.textDim,
                ),
              ),
            ),
            const SizedBox(width: HSpace.sm),
            Text(
              '+${f.added}',
              style: TextStyle(
                fontSize: kBodySize,
                fontWeight: FontWeight.w600,
                color: green,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '−${f.removed}',
              style: TextStyle(
                fontSize: kBodySize,
                fontWeight: FontWeight.w600,
                color: red,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 用户消息：**右侧**强调色竖边 + 文字右对齐（2026-10-23，iMessage 形态）
  ///
  /// 用户原话：「我自己说的话，那个蓝色的小竖条放在右边」。
  /// 改前是 `Border(left: …)` + 左内边距 —— 和助手的左对齐正文挤在同一列，
  /// 读者要在大脑中做一次"换边"。现在像 iMessage 的用户气泡：贴右、右对齐，
  /// 谁的发言在左/右一眼分开。
  ///
  /// ★ 长按交互（2026-10-13，参考 DeepSeek 移动端）：
  ///   · **所有消息**长按 = 复制（+ iOS 吐司回执）
  ///   · **用户消息**长按额外有「编辑重发」—— 文本放回输入框，
  ///     用户改完自己点发送。**不做历史改写**：会话 append-only
  ///     （铁律 1），编辑重发 = 以这段内容为基础发一条新消息。
  Widget _user(
    Hue h,
    String text,
    List<HAttachment> attachments,
    String id,
    BuildContext context,
  ) {
    // ★ 2026-12-01（用户纠正）：「不是改气泡样式，是让 /goal 这几个指令**着色显示**」。
    //
    // 所以：气泡保持普通样式（白底细灰边，与其它用户消息一致），
    // **只有开头那个命令词**（`/goal` `/plan` `/技能名` …）用强调色 + 等宽 + 加粗，
    // 后面的参数仍是正常文字。这样一眼能看出"这条是命令"，又不把整条消息变成色块。
    // 历史脏数据：落盘的是**带注入块的 wire 文本**（目标 / 技能 / plan）。
    // ★ 2026-12-01（用户报「目标完成后用户气泡没了」）：**先还原成用户原话**再渲染；
    //   还原不出才隐藏（老脏数据），绝不把整条用户消息丢掉。
    final recovered = recoverUserText(text);
    // ★ 2026-12-04（用户要求「发送出去的图片、文件可以点击打开预览」）：
    //   纯附件消息（没有文字）也要渲染 —— 以前 `recovered == null` 就把整条
    //   用户消息丢掉，图片/文件根本没上屏，更谈不上点开预览。
    if (recovered == null && attachments.isEmpty) {
      return const SizedBox.shrink();
    }
    final shownText = recovered ?? '';
    final isCommand = isSlashCommandText(shownText);
    final trimmedLeft = shownText.trimLeft();
    String commandToken = '';
    String commandRest = '';
    if (isCommand) {
      final firstBreak = trimmedLeft.indexOf(RegExp(r'\s'));
      if (firstBreak < 0) {
        commandToken = trimmedLeft;
      } else {
        commandToken = trimmedLeft.substring(0, firstBreak);
        commandRest = trimmedLeft.substring(firstBreak);
      }
    }
    return GestureDetector(
      onLongPress: () => _showMessageMenu(context, h, shownText, id),
      child: Container(
        margin: const EdgeInsets.only(bottom: HSpace.lg),
        child: Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.82,
            ),
            child: Container(
              padding: const EdgeInsets.fromLTRB(
                  HSpace.md, HSpace.sm, HSpace.md, HSpace.sm + 2),
              decoration: BoxDecoration(
                color: h.surface,
                borderRadius: BorderRadius.circular(HRadius.md + 6),
                border: Border.all(color: h.border, width: 1),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (shownText.trim().isNotEmpty)
                    isCommand
                        ? Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: commandToken,
                                  style: TextStyle(
                                    // 用户要「着色」：主题强调色在浅色下是黑、与正文分不清
                                    color: HColors.infoOn(h.dark),
                                    fontWeight: FontWeight.w700,
                                    fontFamily: kMonoFontFamily,
                                    fontFamilyFallback: kMonoFallback,
                                  ),
                                ),
                                TextSpan(text: commandRest),
                              ],
                            ),
                            key: const Key('user-command-text'),
                            textAlign: TextAlign.left,
                            style: TextStyle(
                              fontSize: 15,
                              height: 1.55,
                              color: h.text,
                            ),
                          )
                        : Text(
                            shownText,
                            textAlign: TextAlign.left,
                            style: TextStyle(
                              fontSize: 15,
                              height: 1.55,
                              color: h.text,
                            ),
                          ),

                  // ★ 附件（2026-10-29）：图片渲染成图（点开看大图），
                  //   不再是「📎 文件名」一行字；文件给一行名片。
                  //   排在文字下方，与发送时图3 的版式一致。
                  if (attachments.isNotEmpty) ...[
                    const SizedBox(height: HSpace.sm),
                    Wrap(
                      alignment: WrapAlignment.start,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                    for (final a in attachments)
                      if (a.isImage)
                        GestureDetector(
                          onTap: () =>
                              showImageViewer(context, a.path, name: a.name),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.file(
                              File(a.path),
                              width: 156,
                              height: 156,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => _sentImageMissing(h, a),
                            ),
                          ),
                        )
                      else
                        _sentFileChip(context, h, a),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
      ),
      ),
    );
  }

  /// 已发送图片但本地文件已不在（缓存被清等）：占位砖 + 名。
  Widget _sentImageMissing(Hue h, HAttachment a) {
    return Container(
      width: 156,
      height: 156,
      color: h.surfaceAlt,
      padding: const EdgeInsets.all(10),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(AppIcons.image, size: 26, color: h.textDim),
          const SizedBox(height: 6),
          Text(
            a.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: kBodySize, color: h.textDim),
          ),
        ],
      ),
    );
  }

  /// 已发送的非图片附件：一行名片（图标 + 名）。
  ///
  /// ★ 2026-12-04（用户要求「发送出去的文件可以点击打开预览」）：
  ///   整张名片可点，打开 App 内文件预览（文本看内容、二进制看大小）。
  Widget _sentFileChip(BuildContext context, Hue h, HAttachment a) {
    return InkWell(
      key: Key('sent-file-${a.id}'),
      onTap: () => showFilePreview(context, a.path, name: a.name),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: h.surfaceAlt,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.file, size: 15, color: h.textDim),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 200),
              child: Text(
                a.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: kBodySize, color: h.text),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// **长按消息的菜单**（2026-10-13，参考 DeepSeek 移动端）。
  ///
  /// · 所有用户消息：复制 + 编辑重发
  /// · 「编辑重发」= 文本放回输入框，用户改完自己点发送 ——
  ///   **不做历史改写**（会话 append-only，铁律 1），
  ///   与 DeepSeek 的"编辑后重新生成分支"相比少了自动回卷，
  ///   但语义诚实：发了什么就是什么，历史不被偷偷改掉。
  Future<void> _showMessageMenu(
      BuildContext context, Hue h, String text, String id) async {
    final action = await showModalBottomSheet<String>(
      enableDrag: false,
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(),
      builder: (sheetCtx) => BwSheetShell(
        onDismissRequest: () => Navigator.of(sheetCtx).pop(),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                BwActionCard(
                  h: h,
                  icon: AppIcons.copy,
                  label: '复制',
                  onTap: () => Navigator.of(sheetCtx).pop('copy'),
                ),
                if (onEdit != null) ...[
                  const SizedBox(height: 8),
                  BwActionCard(
                    h: h,
                    icon: AppIcons.edit,
                    label: '编辑重发',
                    onTap: () => Navigator.of(sheetCtx).pop('edit'),
                  ),
                ],
                if (onRevert != null) ...[
                  const SizedBox(height: 8),
                  BwActionCard(
                    key: const Key('msg-menu-revert'),
                    h: h,
                    icon: Icons.undo_rounded,
                    label: '撤销到此消息',
                    onTap: () => Navigator.of(sheetCtx).pop('revert'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    if (action == null || !context.mounted) return;
    if (action == 'copy') {
      // ★ 不 await 剪贴板 —— 测试环境（无平台通道实现）里
      //   `Clipboard.setData` 的 Future 可能不完成，await 它会把
      //   回执一起吞掉。复制是本地操作，发后不管即可。
      unawaited(Clipboard.setData(ClipboardData(text: text)));
      if (!context.mounted) return;
      showIosToast(context, '已复制');
    } else if (action == 'edit') {
      onEdit?.call(text);
    } else if (action == 'revert') {
      onRevert?.call();
    }
  }

  /// 抽屉菜单行已统一迁到 [BwActionCard]（2026-10-31 T2-4），不再保留裸 InkWell 行。

/// 助手消息：无边框，靠间距与字体区分
  Widget _assistant(
    BuildContext context,
    Hue h,
    String rawText,
    List<HChangeFile>? changes, {
    bool bare = false,
  }) {
    // ★ 2026-12-01：目标模式的 GOAL_* 是给状态机读的控制行，**渲染时统一剥掉**
    //   （历史消息落盘的是原始文本，只在实时路径剥会漏 —— 真机上就看到过
    //   气泡里残留 GOAL_CRITERIA: …）。
    final text = stripGoalDirective(rawText);
    return Padding(
      padding: const EdgeInsets.only(bottom: HSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(CupertinoIcons.sparkles, size: 14, color: h.textFaint),
              const SizedBox(width: HSpace.xs + 2),
              Text(
                'Heracles',
                style: TextStyle(
                  fontSize: kBodySize,
                  fontWeight: FontWeight.w600,
                  color: h.textFaint,
                  letterSpacing: 0.6,
                ),
              ),
              // ★ 单轮的「命中 xx%」胶囊已移除（2026-10-13 用户要求）：
              //   「每次跑完一个任务，后面就不用显示命中缓存率了，
              //     右上角的命中缓存率是针对这个会话的平均命中缓存率」
              //   单轮数字是噪音；会话平均看右上角指示器即可。
              //   （`metrics` 仍保留 —— 答案末尾的「本次对话用量统计」
              //     要展示**整次运行**的 token/耗时/命中率明细。）
            ],
          ),
          const SizedBox(height: HSpace.sm),
          // ★ Markdown 轻量渲染（2026-10-13，用户截图暴露）：
          //   回答里的 `## 标题`、`**粗体**`、`- 列表` 此前原样显示
          //   星号与井号 —— 那是给渲染器的标记，不是给人读的。
          //
          // ## 为什么是自写轻量渲染器，而不是 flutter_markdown
          //
          // `AGENTS.md`：新依赖必须先进 `11-复用调研.md` 并写 ADR。
          // 而回答里实际出现的语法就几种（标题/粗体/列表/行内码），
          // 一个 ~百行的受控渲染器覆盖它们，不引依赖、样式完全跟
          // 主题走（`flutter_markdown` 的样式定制反而繁琐）。
          // 若将来语法需求超出覆盖面，再走依赖调研流程。
          //
          // ★ 2026-10-23：渲染器迁到 `tool_call_card.dart` 的 `MarkdownLite`
          //   （步骤正文汇报复用同一套 ⇒ 见该类注释里的依赖方向说明）。
          //   基准字号 **15**（2026-10-25 晚用户定：全对话字号统一，
          //   与步骤正文汇报、HTxt.body 同一号，层级靠字重/颜色区分）。
          MarkdownLite(text: text),
          ..._autoInlineMentionedImages(context, text),
          // ★ 变更报告卡片（2026-10-22 用户指正位置）：
          //   总结正文**下面**、复制/点赞操作行**上面**。
          if (changes != null && changes.isNotEmpty) ...[
            const SizedBox(height: HSpace.sm),
            _changesCard(context, h, changes),
          ],
          // ★ 回答末尾的操作行（2026-10-13 用户要求）：
          //   复制 · 点赞 · 点踩 · 新会话分支 · 用量统计 · 时间
          //   bare（系统提示，如「已停止」）不带这一行。
          if (!bare) ...[
            const SizedBox(height: HSpace.sm),
            _AnswerActions(
              h: h,
              text: text,
              metrics: metrics,
              onFeedback: onFeedback,
              onBranch: onBranch,
              feedback: feedback,
              timestamp: timestamp,
            ),
          ],
        ],
      ),
    );
  }

  /// **正在生成** —— 消除"发送后一片空白"的那一行。
  ///
  /// 用 [h.textDim] 而不是 [h.text]：它是**临时状态**，不该和最终回答
  /// 抢视觉重量。左侧竖线用 `h.border` 而非强调色 —— 强调色留给
  /// 用户自己的消息（见 [_user]），否则用户会分不清谁在说话。
  Widget _progress(Hue h, String label) {
    return Container(
      margin: const EdgeInsets.only(bottom: HSpace.md),
      padding: const EdgeInsets.only(left: HSpace.md),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: h.border, width: 2.5)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 12,
            height: 12,
            child: CupertinoActivityIndicator(
              radius: 6,
              color: h.textFaint,
            ),
          ),
          const SizedBox(width: HSpace.sm),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: kBodySize,
                height: 1.5,
                color: h.textDim,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// **被拦截** —— 刻意**不用**错误色。
  ///
  /// 用 [HColors.warnOn]（琥珀）而不是 error（红）：
  /// 红字会让用户以为"出错了/文件坏了"，但实际上
  /// **什么都没执行**，agent 只是自己纠偏后继续跑。
  /// 这是架构层的保护动作，不是故障。
  Widget _blocked(Hue h, HBlocked b) {
    final color = HColors.warnOn(h.dark);
    return Container(
      margin: const EdgeInsets.only(bottom: HSpace.md),
      padding: const EdgeInsets.all(HSpace.md),
      decoration: BoxDecoration(
        color: color.withValues(alpha: h.dark ? 0.10 : 0.12),
        borderRadius: BorderRadius.circular(HRadius.md),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                // ★ 两种语义不同的"没执行"，图标与文案都要分开
                //（2026-10-13 用户报：「总是显示已拦截，未执行，不是合法JSON」）
                b.tool == null
                    ? AppIcons.warning
                    : AppIcons.shield,
                size: 16,
                color: color,
              ),
              const SizedBox(width: HSpace.sm),
              Text(
                // ★ 「已拦截，未执行」只适用于**真的被拦下**的调用
                //   （重复调用 / 校验不过 / 死循环）。
                //
                //   `tool == null` 时根本不是拦截 —— 是模型输出的
                //   **JSON 不合法**，系统什么都没执行、只是让它重试。
                //   把这种情况也叫"已拦截"，用户会以为有个工具
                //   被安全机制挡了（语义错误，不是措辞问题）。
                b.tool == null ? '输出无法解析' : '已拦截，未执行',
                style: TextStyle(
                  fontSize: kBodySize,
                  fontWeight: FontWeight.w600,
                  color: color,
                  letterSpacing: 0.3,
                ),
              ),
              if (b.index != null) ...[
                const Spacer(),
                Text(
                  '第 ${b.index} 轮',
                  style: TextStyle(fontSize: kBodySize, color: h.textFaint),
                ),
              ],
            ],
          ),
          const SizedBox(height: HSpace.xs + 2),
          // tool 可能为 null（Unparseable：连调用都没解析出来）——
          // 不能画成空工具卡片，那会让人以为有个工具被拦了
          if (b.tool != null) ...[
            Text(
              // ★ 人话工具名（2026-10-13 与工具卡片统一）：真拦截时
              //   写「修改文件代码」而不是 schema 名 `write_file`
              friendlyToolName(b.tool!),
              style: TextStyle(
                fontSize: kBodySize,
                fontWeight: FontWeight.w600,
                color: h.text,
              ),
            ),
            const SizedBox(height: HSpace.xs),
          ],
          Text(
            // ★ 解析失败时给**人话**解释（2026-10-13）：
            //   原始 reason 是解析器的技术细节（如
            //   "Expecting value: line 1 column 1"），直接摆给用户
            //   等于没解释。这里先说清"发生了什么 + 系统会怎么做"，
            //   技术细节降级到下一行（灰色小字）供排查。
            b.tool == null
                ? '模型这一步输出的格式不对，系统没有执行任何操作，'
                    '已让它按格式重试。'
                : b.reason,
            style: TextStyle(fontSize: kBodySize, height: 1.5, color: h.textDim),
          ),
          if (b.tool == null) ...[
            const SizedBox(height: HSpace.xs),
            Text(
              b.reason,
              style: TextStyle(fontSize: kBodySize, height: 1.4, color: h.textFaint),
            ),
          ],
        ],
      ),
    );
  }

  /// **模型原始输出**（「详细」档位专用）。
  ///
  /// 不等宽字体 + 等宽容器：模型原话是 JSON，等宽更易读。
  /// 用 [h.textFaint] 做标题、[h.textDim] 做正文 —— 它是**诊断信息**，
  /// 视觉层级必须低于最终回答。
  Widget _rawOutput(Hue h, HRawOutput o) {
    return Container(
      margin: const EdgeInsets.only(bottom: HSpace.md),
      decoration: BoxDecoration(
        color: h.surfaceAlt,
        borderRadius: BorderRadius.circular(HRadius.md),
        border: Border.all(color: h.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: HSpace.md,
              vertical: HSpace.sm,
            ),
            child: Row(
              children: [
                Icon(CupertinoIcons.doc_plaintext,
                    size: 14, color: h.textFaint),
                const SizedBox(width: HSpace.sm),
                Text(
                  '模型原始输出',
                  style: TextStyle(
                    fontSize: kBodySize,
                    color: h.textFaint,
                    letterSpacing: 0.4,
                  ),
                ),
                const Spacer(),
                Text(
                  '第 ${o.index} 轮'
                  '${o.wallMs != null && o.wallMs! > 0 ? ' · ${o.wallMs}ms' : ''}',
                  style: TextStyle(fontSize: kBodySize, color: h.textFaint),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: h.border),
          Padding(
            padding: const EdgeInsets.all(HSpace.md),
            child: Text(
              o.raw,
              style: TextStyle(
                fontFamily: kMonoFontFamily,
                fontFamilyFallback: kMonoFallback,
                fontSize: kBodySize,
                height: 1.5,
                color: h.textDim,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// **用户对一条回答的反馈**（2026-10-13）。
///
/// 只存本地（不落盘、不上报）—— 发行版若要接云端评价体系，
/// 在 `ChatScreen` 的回调里加即可，UI 层不用改。
enum AnswerFeedback { up, down }

/// **回答末尾的操作行**（2026-10-13，用户要求）。
///
/// 用户原话：
/// > 「每次对话结束后，在回答问题的最后实现复制，点赞，点踩，
/// >   在新会话分支，本次对话用量统计，时间」
///
/// ## 布局
///
/// ```
/// ⧉ 复制   👍   👎   ⑂ 分支   ▦ 用量   · 14:32
/// ```
///
/// · 全部是**小尺寸图标按钮**（32×32 命中区，靠外边距补足）
/// · 「用量」点击展开本轮的 token / 耗时明细
/// · 时间在最右（`h.textFaint`，不抢视觉）
///
/// ## 为什么复制不用 Clipboard 直接调
///
/// 用了 —— `Clipboard.setData`。但要**给回执**（iOS 吐司）：
/// 复制是"看不见结果"的操作，没有反馈用户不知道成没成。
class _AnswerActions extends StatefulWidget {
  const _AnswerActions({
    required this.h,
    required this.text,
    required this.metrics,
    required this.feedback,
    required this.onFeedback,
    required this.onBranch,
    required this.timestamp,
  });

  final Hue h;
  final String text;
  final TurnMetrics? metrics;
  final AnswerFeedback? feedback;
  final ValueChanged<AnswerFeedback>? onFeedback;
  final VoidCallback? onBranch;
  final DateTime? timestamp;

  /// 创建回答操作栏的状态对象。
  @override
  State<_AnswerActions> createState() => _AnswerActionsState();
}

class _AnswerActionsState extends State<_AnswerActions> {
  bool _showUsage = false;

  /// 复制成功的就地回执：按钮图标临时变成勾（1.6s 后复原）。
  bool _copied = false;
  Timer? _copiedTimer;

  /// 释放复制回执定时器并销毁状态。
  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  /// 将回答正文写入剪贴板并展示临时对勾与吐司回执。
  Future<void> _copy() async {
    // ★ 2026-12-02（用户要求）：点过复制后，**复制按钮本身变成一个勾**
    //   （1.6 秒后复原）—— 气泡 toast 会飘走，勾是"就在按钮上"的回执。
    //
    //   先出回执、再写剪贴板：`Clipboard.setData` 在个别机型/测试环境里
    //   可能迟迟不返回（老注释踩过同款坑），等它会把回执一起吞掉。
    //   剪贴板是本地操作，发后不管即可。
    setState(() => _copied = true);
    _copiedTimer?.cancel();
    _copiedTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _copied = false);
    });
    unawaited(Clipboard.setData(ClipboardData(text: widget.text)));
    showIosToast(context, '已复制');
  }

  /// P12：去除常见 Markdown 标记，便于直接粘贴进 Word / 飞书 / 微信。
  static String stripMarkdownToPlainText(String md) {
    var s = md;
    // 代码块围栏
    s = s.replaceAll(RegExp(r'```[^\n]*\n?'), '');
    // 图片与链接：[text](url) -> text
    s = s.replaceAllMapped(RegExp(r'!\[([^\]]*)\]\([^)]+\)'), (m) => m[1] ?? '');
    s = s.replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]+\)'), (m) => m[1] ?? '');
    // 标题符与引用符
    s = s.replaceAll(RegExp(r'^\s{0,3}#{1,6}\s+', multiLine: true), '');
    s = s.replaceAll(RegExp(r'^\s{0,3}>\s?', multiLine: true), '');
    // 行内粗体 / 斜体 / 删除线 / 行内代码
    s = s.replaceAll(RegExp(r'\*\*(.+?)\*\*'), r'$1');
    s = s.replaceAll(RegExp(r'__(.+?)__'), r'$1');
    s = s.replaceAll(RegExp(r'~~(.+?)~~'), r'$1');
    s = s.replaceAll(RegExp(r'`([^`]+)`'), r'$1');
    // 压缩连续空行
    s = s.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return s.trim();
  }

  /// P12：打开「导出与分享」统一底部抽屉。
  Future<void> _openExportSheet() async {
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      enableDrag: false,
      shape: const RoundedRectangleBorder(),
      builder: (sheetCtx) => BwSheetShell(
        title: '导出与分享',
        onDismissRequest: () => Navigator.of(sheetCtx).pop(),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, HSpace.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                BwActionCard(
                  h: widget.h,
                  icon: AppIcons.copy,
                  label: '复制纯文本',
                  onTap: () => Navigator.of(sheetCtx).pop('plain'),
                ),
                const SizedBox(height: 10),
                BwActionCard(
                  h: widget.h,
                  icon: AppIcons.file,
                  label: '导出为 Markdown 文件并分享',
                  onTap: () => Navigator.of(sheetCtx).pop('md'),
                ),
                const SizedBox(height: 10),
                BwActionCard(
                  h: widget.h,
                  icon: Icons.ios_share_rounded,
                  label: '系统分享正文',
                  onTap: () => Navigator.of(sheetCtx).pop('share'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'plain') {
      final plain = stripMarkdownToPlainText(widget.text);
      unawaited(Clipboard.setData(ClipboardData(text: plain)));
      showIosToast(context, '已复制纯文本');
    } else if (action == 'md') {
      try {
        final dir = Directory('${Directory.systemTemp.path}/heracles_exports');
        if (!dir.existsSync()) dir.createSync(recursive: true);
        final file = File(
          '${dir.path}/Heracles_${DateTime.now().millisecondsSinceEpoch}.md',
        );
        await file.writeAsString(widget.text);
        final res = await AgentBridge.shareFile(file.path);
        if (!res.ok && mounted) {
          showIosToast(context, res.error ?? '导出分享失败');
        }
      } catch (e) {
        if (mounted) showIosToast(context, '导出失败：$e');
      }
    } else if (action == 'share') {
      final res = await AgentBridge.shareText(widget.text);
      if (!res.ok && mounted) {
        showIosToast(context, res.error ?? '分享失败');
      }
    }
  }

  /// 将回答时间戳格式化为 `HH:mm` 文本，无时间戳时返回空串。
  String _time() {
    final t = widget.timestamp;
    if (t == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}';
  }

  /// 构建回答末尾的操作图标行与可展开的用量统计面板。
  @override
  Widget build(BuildContext context) {
    final h = widget.h;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _act(
                Icon(_copied ? AppIcons.check : AppIcons.copy,
                    size: 16,
                    color: _copied ? HColors.successOn(h.dark) : h.textFaint),
                _copied ? '已复制' : '复制',
                _copy,
                h),
            _act(
                Icon(Icons.ios_share_rounded, size: 16, color: h.textFaint),
                '导出与分享',
                _openExportSheet,
                h),
            _feedbackBtn(AppIcons.thumbUpOutline,
                AppIcons.thumbUp, '有帮助', AnswerFeedback.up, h),
            _feedbackBtn(AppIcons.thumbDownOutline,
                AppIcons.thumbDown, '没帮助', AnswerFeedback.down, h),
            _act(GitBranchIcon(size: 17, color: h.textFaint), '新会话分支',
                widget.onBranch == null ? null : () => widget.onBranch!(), h),
            if (widget.metrics != null)
              _act(
                  Icon(AppIcons.usage,
                      size: 16, color: _showUsage ? h.accent : h.textFaint),
                  '本次用量', () {
                setState(() => _showUsage = !_showUsage);
              }, h),
            const Spacer(),
            if (_time().isNotEmpty)
              Text(
                _time(),
                style: TextStyle(fontSize: kBodySize, color: h.textFaint),
              ),
          ],
        ),
        // ---- 本次对话用量统计（就地展开）----
        if (_showUsage && widget.metrics != null) ...[
          const SizedBox(height: HSpace.sm),
          _usagePanel(h, widget.metrics!),
        ],
      ],
    );
  }

  /// 一个小图标按钮。`onTap == null` 时不显示（上层没给回调就别画）。
  /// 操作行小按钮。图标收 Widget 而不是 IconData —— 「新会话分支」
  /// 用的是自绘 git-branch 象形图标（brand_icons），不是字库字形
  /// （2026-10-27 用户报：原 arrowshape_turn_up_right 与分享箭头
  /// 分不清）。颜色由调用方在图标上给全。
  Widget _act(Widget icon, String tip, VoidCallback? onTap, Hue h) {
    if (onTap == null) return const SizedBox.shrink();
    return Tooltip(
      message: tip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(HRadius.sm),
        child: SizedBox(
          width: 32,
          height: 32,
          child: Center(child: icon),
        ),
      ),
    );
  }

  /// 构建点赞或点踩反馈按钮，并在选中时高亮对应语义色。
  Widget _feedbackBtn(IconData off, IconData on, String tip,
      AnswerFeedback value, Hue h) {
    final selected = widget.feedback == value;
    if (widget.onFeedback == null) return const SizedBox.shrink();
    return Tooltip(
      message: tip,
      child: InkWell(
        onTap: () => widget.onFeedback!(value),
        borderRadius: BorderRadius.circular(HRadius.sm),
        child: SizedBox(
          width: 32,
          height: 32,
          child: Icon(
            selected ? on : off,
            size: 16,
            // 点赞用成功色、点踩用错误色 —— 选中态必须一眼看出
            color: selected
                ? (value == AnswerFeedback.up
                    ? HColors.successOn(h.dark)
                    : HColors.errorOn(h.dark))
                : h.textFaint,
          ),
        ),
      ),
    );
  }

  /// 本轮用量明细 —— 数据来自 [TurnMetrics]（**整次运行**的合计；与右上角
  /// 会话累计不同口径）。
  ///
  /// ## 三处口径必须写在标签里（2026-10-21 BUG-5 / 2026-12-03 用户再报）
  ///
  /// 1. **耗时 = 模型用时**，不是"这一轮花了多久"。`TurnMetrics.wallMs` 只包住
  ///    模型往返（`provider.generate` / 流式收流），**不含工具执行、审批等待、压缩**。
  ///    用户曾拿这里的数当任务耗时质疑「才 5172ms 怎么可能」—— 那是口径被隐藏的错。
  ///    现在标签写「模型」并**改成秒**（毫秒对任务级耗时既不准读也没意义）。
  /// 2. **本次用量 = 整次运行的总 token**（`Σprompt + Σoutput`，真实计费口径）。
  /// 3. **命中率 = 整次运行的 Σcached / Σprompt**（只统计已上报轮次）。
  ///    它**不是**右上角的会话累计命中率 —— 所以标签写「运行合计」，
  ///    与顶栏的「累计」明确区分（2026-10-27 曾因两个口径同名被用户质疑）。
  Widget _usagePanel(Hue h, TurnMetrics m) {
    final total = m.promptTokens + m.outputTokens;
    final rate = m.hitRate;
    String row(String k, String v) => '$k：$v';
    final lines = <String>[
      // 2026-12-02：这是**整次运行**的合计（旧版只显示最后一轮 ⇒ 数字偏小）
      if (total > 0) row('本次用量', '${formatTokenCount(total)} tokens'),
      // ⚠️ 未上报时**不写 0** —— 没数就是没数，不编造（契约 §3.4 同纪律）
      if (total == 0) '本次用量：本次未上报',
      // 2026-12-03：命中率按**本次运行**标注口径；未上报时不写 0%
      if (rate != null)
        row('本次命中（运行合计）', '${(rate * 100).round()}%'),
      // ★ 秒级（用户要求）+ 标注「模型」+ 写明不含工具。
      //   `wallMs == 0` = 旧历史行没有这个数（`ms` 是含工具的墙钟，不能冒充）。
      if (m.wallMs > 0)
        row('模型耗时（不含工具）',
            '${(m.wallMs / 1000).toStringAsFixed(1)} 秒'),
      if (m.outputTokens > 0) row('输出', '${m.outputTokens} tokens'),
    ];
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: HSpace.md, vertical: HSpace.sm),
      decoration: BoxDecoration(
        color: h.surfaceAlt,
        borderRadius: BorderRadius.circular(HRadius.sm),
        border: Border.all(color: h.border),
      ),
      child: Text(
        lines.join('   ·   '),
        style: TextStyle(fontSize: kBodySize, height: 1.4, color: h.textDim),
      ),
    );
  }
}

/// 文件编辑工具行（对齐参考图 1）：
/// `[编辑图标] 编辑了 <虚线下划线文件名> +N -M`
/// · 点击文件名 ⇒ 打开统一文件预览抽屉；
/// · 点击「编辑了」或 `+N -M` ⇒ 打开红绿 Diff 上拉抽屉（对齐参考图 2）。
class _FileEditToolRow extends StatelessWidget {
  const _FileEditToolRow({
    required this.call,
    required this.filePath,
    required this.stat,
  });

  final HToolCall call;
  final String filePath;
  final DiffStat stat;

  /// 构建文件编辑工具行，支持点击文件名预览或点击变更统计查看 Diff。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final green = HColors.successOn(h.dark);
    final red = HColors.errorOn(h.dark);

    void openDiff() => showFileDiffSheet(
          context,
          call: call,
          filePath: filePath,
          stat: stat,
        );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: openDiff,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kMinTapTarget),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: HSpace.xs),
          child: Row(
            children: [
              Icon(AppIcons.edit, size: 15, color: h.text),
              const SizedBox(width: 8),
              Text(
                '编辑了 ',
                style: TextStyle(
                  fontSize: kBodySize,
                  fontWeight: FontWeight.w600,
                  color: h.text,
                ),
              ),
              Flexible(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () =>
                      showFilePreview(context, filePath, name: filePath),
                  child: Text(
                    filePath,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: kBodySize,
                      fontWeight: FontWeight.w500,
                      color: h.text,
                      decoration: TextDecoration.underline,
                      decorationStyle: TextDecorationStyle.dotted,
                      decorationColor: h.textDim,
                    ),
                  ),
                ),
              ),
              if (stat.isDiff && stat.hasChanges) ...[
                if (stat.added > 0) ...[
                  const SizedBox(width: 8),
                  Text(
                    '+${stat.added}',
                    style: TextStyle(
                      fontSize: kBodySize,
                      fontWeight: FontWeight.w600,
                      fontFamily: kMonoFontFamily,
                      fontFamilyFallback: kMonoFallback,
                      color: green,
                    ),
                  ),
                ],
                if (stat.removed > 0) ...[
                  const SizedBox(width: 6),
                  Text(
                    '-${stat.removed}',
                    style: TextStyle(
                      fontSize: kBodySize,
                      fontWeight: FontWeight.w600,
                      fontFamily: kMonoFontFamily,
                      fontFamilyFallback: kMonoFallback,
                      color: red,
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 弹出红绿 Diff 上拉抽屉（对齐参考图 2，复用统一 `BwSheetShell`）。
Future<void> showFileDiffSheet(
  BuildContext context, {
  required HToolCall call,
  required String filePath,
  required DiffStat stat,
}) {
  final baseName = fileBasename(filePath);
  final diffLines = _extractDiffLines(call);
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: HSheet.defaultBarrierColor,
    isScrollControlled: true,
    enableDrag: false,
    sheetAnimationStyle: HSheet.routeAnimationStyle,
    shape: const RoundedRectangleBorder(),
    builder: (sheetCtx) {
      final h = Hue.of(sheetCtx);
      final green = HColors.successOn(h.dark);
      final red = HColors.errorOn(h.dark);
      final greenBg = green.withValues(alpha: h.dark ? 0.18 : 0.12);
      final redBg = red.withValues(alpha: h.dark ? 0.18 : 0.12);
      return BwSheetShell(
        title: baseName.isEmpty ? filePath : baseName,
        trailing: (stat.isDiff && stat.hasChanges)
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (stat.added > 0)
                    Text(
                      '+${stat.added}',
                      style: TextStyle(
                        fontSize: kBodySize,
                        fontWeight: FontWeight.w600,
                        fontFamily: kMonoFontFamily,
                        fontFamilyFallback: kMonoFallback,
                        color: green,
                      ),
                    ),
                  if (stat.removed > 0) ...[
                    const SizedBox(width: 6),
                    Text(
                      '-${stat.removed}',
                      style: TextStyle(
                        fontSize: kBodySize,
                        fontWeight: FontWeight.w600,
                        fontFamily: kMonoFontFamily,
                        fontFamilyFallback: kMonoFallback,
                        color: red,
                      ),
                    ),
                  ],
                ],
              )
            : null,
        onDismissRequest: () => Navigator.of(sheetCtx).pop(),
        child: SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.62,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: h.surface,
                  borderRadius: BorderRadius.circular(HRadius.md),
                  border: Border.all(color: h.border, width: 0.75),
                ),
                clipBehavior: Clip.antiAlias,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: IntrinsicWidth(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                          child: Text(
                            filePath,
                            style: TextStyle(
                              fontSize: kBodySize,
                              fontFamily: kMonoFontFamily,
                              fontFamilyFallback: kMonoFallback,
                              color: h.textDim,
                            ),
                          ),
                        ),
                        Divider(height: 1, thickness: 0.5, color: h.border),
                        if (diffLines.isEmpty)
                          Padding(
                            padding: const EdgeInsets.all(14),
                            child: Text(
                              '无详细变更内容',
                              style: TextStyle(
                                fontSize: kBodySize,
                                color: h.textDim,
                              ),
                            ),
                          )
                        else
                          for (final line in diffLines)
                            Container(
                              color: line.kind == _DiffLineKind.added
                                  ? greenBg
                                  : (line.kind == _DiffLineKind.removed
                                      ? redBg
                                      : Colors.transparent),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 3,
                              ),
                              child: Text(
                                line.text,
                                style: TextStyle(
                                  fontSize: kBodySize,
                                  height: 1.45,
                                  fontFamily: kMonoFontFamily,
                                  fontFamilyFallback: kMonoFallback,
                                  color: line.kind == _DiffLineKind.added
                                      ? green
                                      : (line.kind == _DiffLineKind.removed
                                          ? red
                                          : h.text),
                                ),
                              ),
                            ),
                        const SizedBox(height: 8),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

enum _DiffLineKind { context, added, removed }

class _DiffLine {
  const _DiffLine(this.kind, this.text);
  final _DiffLineKind kind;
  final String text;
}

/// 从工具调用结果或参数中提取带增删标记的逐行 Diff 内容。
List<_DiffLine> _extractDiffLines(HToolCall call) {
  final out = <_DiffLine>[];
  void parseUnified(String raw) {
    for (final line in raw.split('\n')) {
      if (line.startsWith('+++') || line.startsWith('---')) continue;
      if (line.startsWith('+')) {
        out.add(_DiffLine(_DiffLineKind.added, '+ ${line.substring(1)}'));
      } else if (line.startsWith('-')) {
        out.add(_DiffLine(_DiffLineKind.removed, '- ${line.substring(1)}'));
      } else if (line.startsWith('@@')) {
        out.add(_DiffLine(_DiffLineKind.context, line));
      } else {
        out.add(_DiffLine(_DiffLineKind.context, '  $line'));
      }
    }
  }

  final res = call.result;
  if (res != null && diffStatOf(res).isDiff) {
    parseUnified(res);
    return out;
  }
  final patch = call.args['patch'] ?? call.args['diff'];
  if (patch != null && patch.trim().isNotEmpty) {
    parseUnified(patch);
    return out;
  }
  final oldStr = call.args['old_string'] ?? call.args['old_text'] ?? '';
  final newStr = call.args['new_string'] ?? call.args['new_text'] ?? '';
  if (oldStr.isNotEmpty || newStr.isNotEmpty) {
    if (oldStr.isNotEmpty) {
      for (final l in oldStr.split('\n')) {
        out.add(_DiffLine(_DiffLineKind.removed, '- $l'));
      }
    }
    if (newStr.isNotEmpty) {
      for (final l in newStr.split('\n')) {
        out.add(_DiffLine(_DiffLineKind.added, '+ $l'));
      }
    }
    return out;
  }
  final content = call.args['content'] ?? '';
  if (content.isNotEmpty) {
    for (final l in content.split('\n').take(200)) {
      out.add(_DiffLine(_DiffLineKind.added, '+ $l'));
    }
  }
  return out;
}

/// 「已编辑 N 个文件」卡片内部的独立滚动列表（超出 4 项时启用）。
///
/// 拥有独立 [ScrollController] 并显式关闭 [primary]，同时拦截内部滚动通知，
/// 防止冒泡到外层聊天列表导致误滚动回前面的会话。
class _ChangesFileScrollList extends StatefulWidget {
  const _ChangesFileScrollList({
    required this.itemCount,
    required this.itemBuilder,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  @override
  State<_ChangesFileScrollList> createState() => _ChangesFileScrollListState();
}

class _ChangesFileScrollListState extends State<_ChangesFileScrollList> {
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      key: const Key('changes-card-scroll-box'),
      constraints: const BoxConstraints(maxHeight: 136),
      child: NotificationListener<ScrollNotification>(
        onNotification: (_) => true,
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: (_) => true,
          child: Scrollbar(
            controller: _controller,
            thumbVisibility: true,
            child: ListView.builder(
              controller: _controller,
              primary: false,
              shrinkWrap: true,
              physics: const ClampingScrollPhysics(),
              padding: EdgeInsets.zero,
              itemCount: widget.itemCount,
              itemBuilder: widget.itemBuilder,
            ),
          ),
        ),
      ),
    );
  }
}

