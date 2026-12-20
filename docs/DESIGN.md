# Heracles 设计语言

> 本文档是 Heracles 前端的视觉与交互唯一口径，由用户逐项拍板、前端逐项
> 落地（2026-10 定稿，随版本演进修订）。改任何界面先对这里：新样式要
> 先做 HTML 预览经用户拍板，再进代码；与本文冲突的旧写法一律以本文为准。

## 1. 总则

- **黑白简约**：默认主题只用黑、白、灰。靠**留白与明度分层**，不靠描边
  堆叠、不靠彩色装饰。语义色（绿/橙/红）只用于状态本身，不做装饰。
- **零 emoji**：界面里不出现 emoji。图标一律**填充式矢量图标**，不用
  线条（描边）图标；图标唯一来源是 `lib/theme/cupertino_kit.dart` 的
  `AppIcons` 对照表与 `lib/widgets/brand_icons.dart` 的品牌图标
  （GitHub 猫、git-branch），不要在界面代码里直接写 `Icons.*`。
- **主题只换颜色不换布局（简洁模式例外调整输入形态）**：外观五档（黑白/简洁/柔雾/极光/活力），黑白/柔雾/极光/活力只改变色板与背景（含光晕），布局、字阶、圆角、组件规格完全一致；简洁模式额外采用单行悬浮输入框聚焦展开与精简顶栏。
- **动效要有弹簧感**：切换、展开、抽屉一律弹簧/回弹曲线，不用线性
  硬切。标准弹簧参数见 §4.4。
- **深浅默认跟随系统**（2026-10-28 定）：未手动选过时
  `AppAppearance.system`；用户在外观页选过的以其选择为准。

## 2. 基础令牌

代码源：`lib/theme/app_theme.dart`（`Hue` / `HTxt` / `HRadius` / `HSpace`）。
界面取色一律经 `Hue.of(context)`，禁止硬编码颜色（语义色常量除外）。

### 2.1 色板（Hue，黑白档）

| 令牌 | 浅色 | 深色 | 用途 |
| --- | --- | --- | --- |
| bg | #F7F7F7 | #0A0A0B | 页面底 |
| surface | #FFFFFF | #141415 | 卡面 |
| surfaceAlt | #F0F0F0 | #1C1C1E | 次级面（托盘、胶囊底） |
| border | #E3E3E6 | #2A2A2C | 描边（克制使用） |
| text | #161616 | #F2F2F2 | 主文字 / 反色实心块 |
| textDim | #5C5C5C | #A3A3A3 | 次文字 |
| textFaint | #A3A3A3 | #6E6E73 | 弱文字、占位 |

深色下坐在 surfaceAlt 卡面上的小控件（胶囊、圆钮）要**再提亮一档**
用 `#2C2C2E`，否则与卡面同色消失。

### 2.2 字阶（现行铁律：仅两级字号）

代码源：`lib/theme/app_theme.dart`（`kTitleSize` / `kBodySize`）。守卫测试 `app/test/typography_no_small_text_test.dart` 覆盖全部页面。

| 令牌 | 规格 | 用途 |
| --- | --- | --- |
| `kTitleSize` | 21 / w600–w700 | 主题、页面标题、弹层标题 |
| `kBodySize` | 15 | 正文、副行、按钮、状态值 |

> **禁止**再使用 12/13/14 等“解释性小字”或旧的 `HTxt.sectionTitle` / `HTxt.secondary` / `HTxt.caption`；需要补充信息就换行继续用正文说，或者不写说明书式辅助文案。

### 2.3 圆角与间距

- 圆角 `HRadius`：sm 6、md 14、lg 20、**xl 24（大卡片与抽屉顶）**、
  pill 999（胶囊）。
- 间距 `HSpace`：xs 4、sm 8、md 12、lg 16、xl 24、xxl 32。

## 3. 主题与背景

- **主题与外观**：主题枚举 `AppThemeStyle` 涵盖 `bw` 黑白（默认）、`mist` 柔雾、`aurora` 极光、`vitality` 活力，外加「简洁模式」输入与顶栏开关。切换色板只换 `Hue` 与背景。
- **光晕背景**只属于极光/活力两档、且只出现在对话页：三处径向光斑
  从顶部透出（`ThemedBackground`），此时对话页 Scaffold 与顶栏透明；
  黑白/柔雾为纯色底，无光晕。
- 毛玻璃（背景模糊）是**悬浮层专属**质感：只用于输入卡、抽屉、
  轻提示等悬浮元素，不用于普通卡面。

## 4. 核心组件

以下四件是用户点名的「唯一形态」：开关只有弹性开关、离散选项只有
分段控件、按压反馈只有 Pressable、弹层只有上拉抽屉。系统自带的
`Switch`、`CupertinoSegmentedControl`、`PopupMenuButton`、
`CupertinoActionSheet`、居中 `Dialog`、`SnackBar` 在 `lib/` 里
应为**零出现**。

### 4.1 弹性开关 ElasticSwitch

`lib/theme/elastic_switch.dart`。轨道 50×30，滑块高 26；切换时滑块
先**拉伸变宽再回弹**落位（弹性由此而来），轨道色随开/关在
text 与 border 间过渡。关态不是灰掉禁用，只是状态色不同。

```dart
ElasticSwitch(
  value: config.reasonEnabled,
  onChanged: (v) => jev.updateConfig(config.copyWith(reasonEnabled: v)),
)
```

使用纪律：一切二值开关（设置项、权限项）都用它，包括权限页的
运行时权限开关；拨开需要系统授权的，拨动即走系统授权流程，
不要先弹自家确认框。

### 4.2 分段式按钮 StretchSegmented

`lib/theme/stretch_segmented.dart`。离散多档选项的唯一形态：
黑色滑块以**弹簧滑动 + 中途凸起（bulge）**移到目标档，轨道内层用
`ClipRRect(10)` **硬裁剪**——滑块拖到最左/最右档也绝不能溢出轨道
圆角（用户对图定案）。标签色随选中反色。

```dart
StretchSegmented(
  labels: const ['云端', '本地 0.8B', '本地 2B'],
  selected: config.source.index,
  onSelected: (i) => updateSource(JevSource.values[i]),
  trackColor: h.surface,
  blockColor: h.text,
  selectedLabelColor: h.bg,
  labelColor: h.textDim,
)
```

使用纪律：凡 2–5 档互斥选择（思考等级、权限档位、来源等）一律用它；
档位多到放不下或选项是长文本时，改用 §4.4 的单选抽屉，不要硬塞。

### 4.3 回弹式按钮 Pressable

`lib/theme/pressable.dart`。全 App 的按压反馈唯一来源：按下时
整体**缩放至 0.96 并压上一层内阴影**，松手弹簧回弹到 1.0。
它只是效果包装，**自身没有 onTap**——点击手势由子级自己的
GestureDetector/InkWell 承担（历史上在真机吃过 GestureDetector
点不动的教训，卡片类点按优先 Material + InkWell 结构）。

```dart
Pressable(
  borderRadius: BorderRadius.circular(999), // 与子级外形一致，阴影罩层才贴合
  child: Material(
    color: Colors.transparent,
    child: InkWell(
      onTap: onTap,
      customBorder: const CircleBorder(),
      child: /* 38×38 圆钮内容 */,
    ),
  ),
)
```

注意：带 `borderRadius` 时它会把子级放进 Stack 并放松紧约束，
在 Flexible/Row 里用它包裹的胶囊要自己算好宽度（Spacer + 定宽），
不要指望它收缩。

### 4.4 上拉抽屉 BwSheetShell

`lib/widgets/bw_approval.dart`。一切弹层的唯一外壳：

- **三档吸附（detents）**：内容自然高、66%、80% 屏高；拖动在档位间
  以弹簧吸附，弹簧参数 `SpringDescription(mass: 1, stiffness: 320,
  damping: 27)`。
- **壳与表面一体**：抽屉表面填满到屏幕底（下方不留空），拖动时
  **表面与内容要动一起动、不动都不动**（用户铁律，拆成两层跟随
  曾被真机抓出「上拉就字动」）。
- **关闭**：快速下滑甩动，或拖到低于自然高 −110 即关。
- **调用方规矩**：`showModalBottomSheet` 必须
  `backgroundColor: Colors.transparent` + `shape` 零圆角，
  圆角（顶 24）由壳自己负责。
- **抓手必备**：抽屉内容顶部必须有抓手（36×4 圆角条、
  `h.border` 色、居中）—— 漏了抓手的抽屉看着不像上拉抽屉
  （2026-10-29 用户实报附件抽屉缺抓手后定为铁律）。

```dart
await showModalBottomSheet<void>(
  context: context,
  backgroundColor: Colors.transparent,
  isScrollControlled: true,
  shape: const RoundedRectangleBorder(),
  builder: (sheetCtx) => BwSheetShell(
    onDismissRequest: () => Navigator.of(sheetCtx).pop(),
    child: SafeArea(child: /* 抽屉内容 */),
  ),
);
```

- **抽屉内选项 = 边框选项卡**（2026-10-29 用户定）：在抽屉里
  做单选（分组方式、审批模式、引擎来源等）一律用带边框的
  选项卡，不许用「纯文字行 + 右侧对勾」。规格（审批模式行 /
  `showBwRadioSheet` 为参考实现）：卡片圆角 18、边框 2、
  内边距 16×14，左侧单选圆圈（22，选中实心点）；未选中边框
  为常规边框色、卡面透明；**选中 = 边框换主文本色（浅色
  模式下即黑色边框，深色模式下为白色边框）+ 卡面转页面
  底色**。带说明文案的选项在标题下加一行小字说明（如审批
  模式三档）。实现收敛为 `BwOptionCard` 一个组件（模型、
  分支、分组/排序/筛选、通用单选抽屉共用），不许再各画各的。
- **抽屉内动作 = 边框动作卡**（2026-10-29 用户续定）：动作
  类行（附件来源、添加工作区、会话/工作区/批量菜单）不用
  单选圆圈，同样收进边框卡 `BwActionCard`：圆角 18、边框 2、
  平时灰边框（`h.border`），**按下时边框变主文本色**（浅色
  下黑边框），松开恢复；删除类仍可整体语义红。旧「图标 +
  文字裸行」退役。
- **抽屉底部并列动作 = 黑色实心按钮**：如分支抽屉的「新建
  分支 / 提交与推送」—— 并排（或单个占满整行）的高 48、
  圆角 14 黑按钮，不用上下两层无样式的文字行加分隔线。
- **侧边栏搜索 = 弹性展开**（抽屉外，2026-10-29 用户定）：
  点搜索图标后搜索框就地弹开占满整行（弹簧 320/27），旁边
  按钮随之消失、框外左侧出「取消」、光标自动定位，**不跳
  搜索页、不弹抽屉**；框内右侧为「搜索」按钮（点它才筛选），
  有内容时其左侧出小 × 清空；「取消」清词收起并恢复按钮。
- **视图选项必须真生效**（2026-10-29 用户点名）：分组/排序/
  筛选选了哪个就按哪个渲染，不许有假选项。排序「手动排序」
  时会话行尾出现拖拽手柄（≡），长按手柄拖动调序，顺序存
  ViewOptions.manualOrder 持久化；整行长按仍是会话菜单，
  手柄不抢。视图选项里其余规则：分组「最近更新」在分组与
  单列表都生效（单列表另有全局时间线混排）。
- **麦克风按钮状态**（2026-10-29 接真识别）：空闲 = 灰底麦克
  风；录音中 = 红底（#FF3B30）白色停止键；识别中 = 转圈且
  不可点。权限只在「设备权限」页管，功能页（如语音识别
  设置页）不放第二份权限开关。
- **顶栏标题钉死**（2026-10-29 用户对图定）：会话标题永远只
  占顶栏一行，位置不随任何浮层变化；灵动岛（收起胶囊与展开
  面板）一律住 body 悬浮层、顶栏下方正中，不许再进 AppBar
  标题列（曾因胶囊住标题列、列高变化把标题顶得上下移动）。
  收起胶囊最小宽度 168、纵向内边距 6 —— 长而扁，不靠增高
  占地方。
- **图片附件成图**（2026-10-29）：用户发出的图片在气泡里渲
  染成图片本身（156 方图），点开全屏看图（可缩放）；不许再
  拍扁成「📎 文件名」。输入框里待发送的图片缩略图同样点开
  看大图（× 仍是移除）。附件结构化落盘（记录 `attachments`
  字段），重开会话原样读回。
- **上下文总数单一口径**（2026-10-29）：窗口上限只走
  `ModelProviderConfig.effectiveContextWindow`（逐模型能力 →
  provider 单值 → 未知）；后端帧、顶栏环图、用量抽屉共用，
  不许各算各的（曾出现同一会话 128K ↔ 1M 来回跳）。
- **设置主页分组卡片**（2026-10-29 用户参照系统设置定）：
  一个分组 = 一张卡（`_GroupCard`），组内行间一条缩进细线；
  不许一项一卡。行内仍是标题 + 副行状态值 + 右箭头。
- **停止后的操作行**（2026-10-29）：用户主动停止时，半截正
  文搬成正式助手消息、带复制/点赞/点踩操作行；「已停止」
  这类系统提示用 bare 消息，只显示正文不带操作行。

抽屉的三种标准内容形态（都在 `bw_approval.dart`）：

```dart
// 单选：如切模型、切引擎来源、选 API 协议（点选即生效并收起）
final picked = await showBwRadioSheet<JevSource>(
  context,
  title: '引擎来源',
  subtitle: '点选即生效',
  options: JevSource.values,
  current: config.source,
  labelOf: (s) => s.label,
);

// 确认：破坏性动作用 destructive（红色确认键）
final ok = await showBwConfirmSheet(
  context,
  title: '清空决策历史？',
  message: '所有问答记录都会删掉，不可恢复。',
  confirmLabel: '清空',
  destructive: true,
);
```

### 4.5 轻提示 showIosToast（毛玻璃悬浮胶囊）

`lib/theme/cupertino_kit.dart`。2026-10-28 用户在四案预览中选定
D 案（毛玻璃），旧 iOS 风顶部深灰胶囊退役。

- 形态：底部居中悬浮胶囊（全圆角），半透填充 + `BackdropFilter`
  模糊 14 + 细描边。深色：`rgba(28,28,30,.72)` 底、白边 14%、白字；
  浅色：`rgba(250,250,252,.78)` 底、黑边 7%、黑字。带投影
  （黑 30%、blur 30、下移 12）。
- 动效：淡入 + 上浮（240ms easeOut），停留 2.2 秒淡出（200ms），
  点按立即关。
- 位置：无键盘时距底 = 安全区 + 170（让开聊天页输入单元）；
  键盘弹起时贴键盘上方 16。
- 可选前置图标（如麦克风未接入提示带麦克风图标）。

```dart
showIosToast(context, '已保存');
showIosToast(context, '语音识别还没接入，这个按钮先占位', icon: AppIcons.mic);
```

纪律：一切短反馈（保存成功、复制成功、未接入提示）都走它；
需要用户做决定的事**不许**用轻提示，必须用 §4.4 确认抽屉。

## 5. 输入单元（对话页 / 决策页共用）

底部输入区是**两层等宽卡片错位叠放**的托盘形态：后层托盘整卡
下错，仅在下方露出 44 高的信息条带；托盘填充浅色时在卡面上叠
12% 黑（深色用 surface）。前层为输入白卡（圆角 24）：附件区（卡内顶）+
文本区 + 底行控件。生成中白卡带彩虹流光描边。

底行控件规格（工作模式与决策模式**必须同规格**，2026-10-28
用户对图定案，两边不一致就是 bug）：

| 控件 | 规格 |
| --- | --- |
| ＋ 圆钮 | 38×38，填充 surfaceAlt（深色 #2C2C2E），图标 19、textDim |
| 模型/来源胶囊 | **高 38**、横边距 12、字号 14、无边框，填充同圆钮；点按开切换抽屉（§4.4 单选） |
| 权限盾 | 38×38 透明底，图标 22；完全访问档用警示橙 |
| 麦克风占位 | 38×38，同圆钮规格；在**盾与发送之间**（2026-10-28 预留，后续接语音识别；未接入时点按给轻提示） |
| 发送键 | 38 圆，`h.text` 实底 + 同色描边，图标 `AppIcons.send` 19 号；前景反色（深色 #0A0A0B / 浅色白）；忙态按语义换停止/等待图标 |

信息条（托盘下沿带，高 44）：工作区 · 连接 Github · 选择分支
（置灰项如实置灰，未接入的功能不假装）。

## 6. 卡片与页面

- **设置类页面**：小组 = 小字分组标签（sectionTitle）+ 圆角 xl
  卡片；行 = 标题（body）在上、当前值作副行（secondary/textFaint）、
  右侧箭头。进编辑走独立编辑页（如提供商编辑页：字段在上、
  右上「保存」），不在列表里摊开表单。
- **列表卡**（如提供商、决策结果）：surface 底 + border 描边 +
  圆角 lg/xl；状态用 7px 状态点（可用绿 / 不可用 textFaint），
  状态文案如实（未配置就写未配置，未接入就写未接入）。
- **工具/步骤行**：一律**无展开箭头**，整行点按展开收起（箭头
  2026-10-26 全面退役）；行头最小高 44，状态图标 15、间距 8。

## 7. 状态与语义色

语义色不随主题变化，深浅两底上都保证对比：成功绿 #22C55E、
警告橙、错误红 #EF4444（以 `app_theme.dart` 的 `HColors` 为准）。
只用于：状态点、权限警示、决策指示灯、置信度概率条、表单校验。
装饰性场合一律黑白灰。

## 8. 已退役清单（不要再引入）

`CupertinoSwitch`、系统分段控件、`PopupMenuButton`、
`CupertinoActionSheet`、居中弹窗（`showDialog` 类）、`SnackBar`、
iOS 顶部灰胶囊轻提示、描边（线条）图标、emoji 图标、工具行展开
箭头、静态写死的版本号（关于页版本必须运行时读真实值）。

## 9. 变更流程

1. 视觉大改先做 **HTML 预览**给用户拍板（选型类给 2–4 案并附
   推荐与理由），拍板后才写代码。
2. 实现后跑全量测试（新行为补测试钉住），`flutter analyze` 零问题。
3. 真机复核以用户截图为准：与原型/拍板稿逐屏对过才能说完成。

---

*本文放在 `.docs/` 下，与仓库根的 `INTERFACE.md`（前后端契约）
分工：一个管界面长什么样，一个管数据怎么走。*
