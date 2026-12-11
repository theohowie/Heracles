# Heracles 代码与贡献规范（Contributing & Coding Standards）

欢迎为 Heracles 提交 Issue 和 Pull Request。在提交代码前，请确保遵循以下工程规范，以保持代码库长期可维护、安全、稳定。

---

## 1. 模块边界与目录职责

| 目录 | 语言 | 职责 | 边界约束 |
|---|---|---|---|
| `backend/` | 纯 Dart | 智能体内核、工具定义、上下文压缩、权限/安全门禁、契约常量 | **禁止** `import 'package:flutter/*'`；必须可在 PC 端直接 `dart test` |
| `core/` | 纯 Dart | LLM 协议客户端（OpenAI / Anthropic / Responses / Gemini）与基础执行框架 | 保持通用，不得泄漏业务侧逻辑；日志与错误必须脱敏 |
| `app/lib/` | Flutter / Dart | UI 页面、组件、主题、本地桥接与持久化服务 | 遵循两级字号规范与零冗余说明文案原则（见 [DESIGN.md](DESIGN.md)） |
| `app/android/` | Kotlin | 设备桥（文件、Shell、沙箱、无障碍、灵动岛、前台服务、选择器） | 通道契约变更必须先同步 [INTERFACE.md](INTERFACE.md) 与 [接口.md](接口.md) |
| `sandbox/` | Kotlin / Gradle | PRoot + Alpine 非 Root Linux 沙箱运行时 | 修改后需重新构建并同步 AAR，保留 GPL-3.0 `LICENSE` 与 `NOTICE` |

---

## 2. 编码风格规范

### 2.1 Dart / Flutter（`backend/`、`app/`）
- 严格通过 `dart analyze` / `flutter analyze`（**零 error、零 warning**）。
- 所有跨模块魔法数字与阈值统一定义在 `backend/lib/src/contract/contract.dart` 的 `Contract*` 常量类中，禁止散落硬编码。
- 生产代码禁止裸用 `print()`，调试日志统一使用 `if (kDebugMode) debugPrint(...)`。
- 禁止静默吞掉关键路径异常；UI 层不得直接展示未脱敏的原始异常字符串。
- **UI 设计规范**：全 App 仅使用两级字号（主题 `kTitleSize` 21 / 正文 `kBodySize` 15），禁止使用 12/13/14 等解释性小字与说明书式辅助文案。

### 2.2 Kotlin（`app/android/`、`sandbox/`）
- 遵循官方 Kotlin 代码风格，通道方法调用与文件/Shell IO 必须在后台调度器执行，禁止阻塞主线程。
- **Kotlin 块注释陷阱**：Kotlin 的 `/* ... */` 支持嵌套，在 KDoc 中书写路径通配符（如 `files/**`）时必须避免误开嵌套注释。
- 文件写入优先使用「同目录临时文件 + 原子 rename」，防止进程被杀导致索引或日志损坏。

---

## 3. 中文注释与文档规范

- 所有新增或修改的**公开类、顶级函数、公开方法、关键私有辅助函数**均须编写简洁准确的中文文档注释：
  - Dart 使用 `/// 一句话说明职责。`
  - Kotlin 使用 `/** 一句话说明职责。 */`
- 涉及契约、通道方法、工具名称、事件字段或架构约束的改动，必须同步更新：
  - [docs/INTERFACE.md](INTERFACE.md) 与 [docs/接口.md](接口.md)
  - 后端工具快照测试 `backend/test/tool_wire_inventory_test.dart` 与预算门禁 `backend/test/tools_budget_test.dart`

---

## 4. 安全与隐私红线

1. **严禁 API Key 泄露**：用户密钥仅存 `FlutterSecureStorage`（Android Keystore），只允许出现在请求头；严禁写入日志、异常信息、会话 JSONL 或错误弹窗。
2. **禁止全局明文 HTTP**：网络配置必须保持全局禁止明文流量（仅允许本机回环 `127.0.0.1` / `localhost`）。
3. **禁止硬编码凭据与敏感路径**：提交前确认不含任何真实 Key、Token、签名密码或个人本地路径。
4. **设备安全底线**：禁止 `force-stop` 或杀掉用户设备上的第三方应用进程；审批门禁坚持 fail-closed（超时/取消一律按拒绝处理）。

---

## 5. Git Commit 规范

推荐使用 Conventional Commits 格式：

```text
<type>(<scope>): <简明摘要>
```

常用 `type`：
- `feat`：新功能
- `fix`：缺陷修复
- `security`：安全与隐私加固
- `docs`：文档与注释更新
- `refactor`：重构（不改变外部行为）
- `test`：测试补充与修复
- `chore`：构建、依赖与发版杂项

---

## 6. 提交 PR 前必跑验证清单

```bash
# 1. 后端静态分析与全量单测
cd backend
dart analyze
dart test

# 2. 前端静态分析
cd ../app
flutter analyze

# 3. 涉及 Kotlin / Android XML 改动时，必须真编一次 APK 验证
flutter build apk --debug --target-platform android-arm64
```

请在 PR 描述中说明改动动机、涉及模块以及上述命令的实测结果。
