/// **内置技能**（S1/S2/S3 的 Skill 层，2026-10-24 接线）。
///
/// ## 这是什么
///
/// 重复性流程沉淀为**提示型技能**：名称 + 触发条件 + 工作流，平时只在
/// 系统提示里占一行目录（渐进披露），模型按任务用 `activate_skills`
/// 按需加载全文 —— 这是教材第 9 章的标准形态，也与 Claude Code 的
/// Skill 机制同构。
///
/// ## 为什么只有这三条
///
/// 只沉淀**跨任务复用、且模型经常自发做错**的流程。每条都对应
/// 对照表里的一个真实欠账：
///
/// · `verify-loop` ↔ H3/K2（自验证循环）：架构级管线没有，但"改完必验、
///   失败进修复循环"的**流程纪律**可以用技能承载 —— 模型激活后每一轮
///   都看得见全文，比散在 system prompt 里的一句话强得多；
/// · `root-cause-first` ↔ K1（代码理解先于修改）；
/// · `small-steps` ↔ K3（小步修改）。
///
/// ## 刻意不做的
///
/// · **不设 `forceActivate`**：三条都是"按需激活"——强塞全文等于回到
///   "教练式 system prompt"的老路（`system_prompt.dart` 文件头记过教训）；
/// · 不做代码型技能 / 目录模式（`skillDirectoryPaths`）：等有真实的
///   用户侧技能需求再说，现在只有内置三条。
library;

import 'package:dart_agent_core/dart_agent_core.dart';

import '../agent/v4_extensions.dart';
import '../contract/contract.dart';

/// 内置技能的**唯一清单**（组装层读这里；测试断言也钉这里）。
List<Skill> builtinSkills() => [
      _BuiltinSkill(
        name: 'verify-loop',
        description: '构建-验证-修复循环：改完代码/配置后自动验证，失败进修复循环',
        systemPrompt: '''
## 技能：verify-loop（构建-验证-修复循环）

**何时用**：你修改了代码、配置或补丁之后；用户要求"跑通/修好/验证"。

**工作流（每轮都按这个走）**：
1. **验证**：优先用项目里已有的验证手段（构建命令、测试、`run_shell_command`）；
   没有现成手段就用最轻的核对（读回改过的文件、跑一次最小复现）。
2. **判定**：验证输出里找**具体失败证据**（报错原文、失败的测试名），
   不要凭感觉判定"应该好了"。
3. **修复**：定位到根因再改 —— 一次只改一个可疑点，改完**立刻回到第 1 步**。
4. **收尾**：连续 3 次修复仍失败 ⇒ 停下，向用户如实报告：
   已试过什么、卡在哪个证据上、建议下一步。**不许宣称"修好了"而没有验证证据。**
''',
      ),
      _BuiltinSkill(
        name: 'root-cause-first',
        description: '先诊断再动手：bug 修复类任务先读代码定位根因，再改',
        systemPrompt: '''
## 技能：root-cause-first（先诊断再动手）

**何时用**：修 bug、修报错、"不对劲"类任务。

**工作流**：
1. **复现/观察**：先拿到完整证据（报错原文、相关日志、复现步骤）；
   拿不到就先问用户或用工具取。
2. **定位**：用 grep_files/read_file 读相关代码，找到**触发路径** ——
   从报错点往上追到"哪一行做出了错误决定"。
3. **假设**：用一句话写下"我认为根因是 X，证据是 Y"。
4. **改**：只改根因处；顺手修别的症状前先说明理由。
5. **验证**：确认原证据消失（接 verify-loop 技能）。

**红线**：没有证据支持的"修复"不许动手 —— 那是猜，猜错会把问题改没影。
''',
      ),
      _BuiltinSkill(
        name: 'small-steps',
        description: '小步修改：多文件/大改动拆成一次一件，改完即验',
        systemPrompt: '''
## 技能：small-steps（小步修改）

**何时用**：改动跨多个文件、或单处改动超过 ~50 行、或拿不准影响面。

**工作流**：
1. **拆步**：把改动列成 `write_todos`，每步 = 一个文件/一个关注点。
2. **一步一件**：每步用 `edit`/`apply_patch`（不整文件重写），
   保持原有代码风格与结构。
3. **步内即验**：每步完成立刻核对（读回 / 构建该文件），
   错了当场修 —— 不攒到最后一起验。
4. **顺序**：先改被依赖的，再改依赖方；每步之后影响面应当是收敛的。

**红线**：禁止为了"快"把三个文件的改动揉进一次 write_file ——
出了问题你分不清是哪一步引入的。
''',
      ),
      // ★ 2026-11-27（用户要求）：「内置 skill 再多加几个：xlsx、docx、pptx、
      //   find-skill、skill-creator」。
      //
      // 这五条与上面三条的分工：上面三条是**流程纪律**；这五条是
      // **能力入口** —— 告诉模型"手上有哪些家伙、按什么姿势用"，
      // 避免它在 xlsx/docx/pptx 任务里自己拼 CSV 或用 markdown 冒充文档。
      _BuiltinSkill(
        name: 'xlsx',
        description: 'Excel 表格：读/写/聚合 xlsx，用表格工具而不是拼 CSV',
        systemPrompt: '''
## 技能：xlsx（Excel 表格）

**何时用**：任务涉及 `.xlsx` / `.xls` / 电子表格 / 数据透视 / 汇总统计。

**可用的家伙**（后端已有，直接用，不要自己写解析器）：
- `analyze_table` —— 读表结构（sheet、列名、样例值）再动手；
- `write_table` —— 生成 xlsx（带表头、多 sheet）；
- `describe` / `aggregate` / `group_by` / `pivot` / `join_tables` —— 统计与透视；
- `read_document` —— 表格也能读（自动识别类型）。

**工作流**：
1. 先 `analyze_table` 看清 sheet 与列名（**别猜列名**）；
2. 统计/透视优先用 `aggregate`/`pivot`，不要先导 CSV 再自己算；
3. 写结果用 `write_table`（保留数值类型，别写成字符串）；
4. 写完 `read_document` 读回核对行列数与关键数字。

**红线**：不许用 `write_file` 手拼 CSV 冒充 xlsx。
''',
      ),
      _BuiltinSkill(
        name: 'docx',
        description: 'Word 文档：读写 docx，保留标题层级与格式',
        systemPrompt: '''
## 技能：docx（Word 文档）

**何时用**：任务涉及 `.docx` / 报告 / 公文 / 需要排版的交付文档。

**可用的家伙**：
- `read_document` —— 读 docx（段落 + 标题层级 + 表格）；
- `write_document` —— 生成 docx（标题、段落、列表、表格）；
- `write_data_report` —— 数据 + 结论直接成文档（表格型报告用它更快）。

**工作流**：
1. `read_document` 先读原文结构（用户要改，先保住既有层级与术语）；
2. 结构 = 标题（一/二/三级）→ 段落 → 表格；**别用一堆空行代替标题**；
3. `write_document` 写，路径用工作区相对路径；
4. 读回核对：标题数量、表格行列、关键数字。

**红线**：不许把 markdown 改个后缀当 docx 交付。
''',
      ),
      _BuiltinSkill(
        name: 'pptx',
        description: 'PPT：生成 pptx 幻灯片，一页一个论点',
        systemPrompt: '''
## 技能：pptx（PPT 幻灯片）

**何时用**：任务要求做汇报/方案/路演的 `.pptx`。

**可用的家伙**：
- `write_pptx` —— 生成 pptx（标题页 + 内容页 + 要点列表）；
- `write_document` —— 需要"逐页讲稿"时另出一份 docx 配套。

**工作流**：
1. 先定**页数与每页论点**（一页一个论点，标题即结论）；
2. 每页要点 ≤ 5 条、每条 ≤ 20 字（超了拆页，不要缩字号）；
3. 需要数据页时先 `analyze_table`/`aggregate` 拿到数字再写；
4. 生成后用 `read_document` 读回核对页数与标题顺序。

**红线**：不许一页塞三屏文字；不许把长文直接复制进幻灯片。
''',
      ),
      _BuiltinSkill(
        name: 'find-skill',
        description: '找技能：先查已有技能目录，找不到再去网上找可用的技能包',
        systemPrompt: '''
## 技能：find-skill（先查后找）

**何时用**：用户说"有没有做 X 的技能 / 装个 X 的能力"，或你不确定该用哪条技能。

**工作流**：
1. **先查本地**：技能是**全局**的（装一次所有工作区共用），用
   `install_skill` 装的技能在 App 的技能页里能看到；内置技能看系统提示里的技能目录。
2. **判断够不够**：现成技能描述与任务对得上就直接用（`activate_skills` 加载全文）。
3. **没有再找**：`web_search` 找该技能的标准做法（Claude Skills / Agent Skills 生态），
   拿到可复用的流程要点。
4. **落地**：把要点写成技能（见 `skill-creator` 技能），用 `install_skill` 安装。

**红线**：不要因为"没找到技能"就拒绝任务 —— 技能是加速器，不是前置条件。
''',
      ),
      _BuiltinSkill(
        name: 'skill-creator',
        description: '造技能：把一段可复用流程写成技能并全局安装',
        systemPrompt: '''
## 技能：skill-creator（把流程沉淀成技能）

**何时用**：用户说"把这个流程存成技能 / 让它以后都会这么做"，
或你发现某套步骤会被反复用到。

**技能是全局的**（2026-11-27 用户裁定）：装一次、所有工作区共用。
所以**用 `install_skill` 工具安装**（`name` / `description` / `body` 三个参数），
不要自己拿 `write_file` 往工作区里拼路径 —— 那样用户换工作区就看不到。

**正文写法（markdown）**：
```
## 技能：<名字>

**何时用**：…
**工作流**：1. … 2. …
**红线**：…
```

**工作流**：
1. **取名字**：小写 + 短横线（`weekly-report`），不要中文/空格；
2. **写正文**：只写"何时用 / 怎么做 / 不许做什么"，不写背景故事；
3. **安装**：调 `install_skill`（同名会覆盖 = 更新）；
4. **验证**：安装结果里带路径就当成功；想再确认可以 `read_file` 读回。
5. 告诉用户"已装上，下一轮任务生效"（技能在任务开始时加载）。

**红线**：
- 不许把密钥/密码写进技能；
- 技能只影响"模型看到什么说明"，**不绕过工具审批**。
''',
      ),
    ];

class _BuiltinSkill extends Skill {
  _BuiltinSkill({
    required super.name,
    required super.description,
    required super.systemPrompt,
  });
}

/// **导出内置技能清单**（V0.4 F1，2026-11-02；契约见 `docs/INTERFACE.md` §N16.1）。
///
/// ## 为什么要有这个函数
///
/// 前端 Skills 页需要列出**内置**技能才能做启停开关；此前内置三条只活在
/// 系统提示的"技能目录"一行里，App 侧完全看不见 ⇒ 页面只能列出用户技能，
/// 用户会以为"内置技能没了"。
///
/// ## 为什么从 [builtinSkills] 映射而不是再抄一份
///
/// 抄一份就有两个真相：改了正文忘了改清单 ⇒ 页面显示的描述和模型实际看到的
/// 不一致，而且**测试抓不到**（两边各自绿）。这里直接映射，源头永远一个。
///
/// `source` 固定 `builtin`；`enabled` 给 `true` 只表示**出厂默认值** ——
/// 用户改过的启停状态在宿主（见 `ContractSkills` 的说明），会覆盖这个默认。
List<SkillEntry> builtinSkillEntries() => [
      for (final s in builtinSkills())
        SkillEntry(
          name: s.name,
          description: s.description,
          body: s.systemPrompt,
          source: ContractSkills.sourceBuiltin,
        ),
    ];
