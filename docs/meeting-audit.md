# 群聊 2.0 仓库审计与改造方案报告

基线为 master 0c39a1b。当前目录来自无 Git 元数据的源码副本，恢复索引时保留工作区，提交仅选取会议相关文件。

## 现状与边界

- app/lib/screens/group_chat_screen.dart 负责房间、成员编辑、聊天流和运行控制。backend/lib/src/group/group_chat_engine.dart 是纯 Dart 轮次引擎，race 模式允许并发公开输出，与会议要求不同。保留三种旧策略，在群聊顶栏另设会议入口。
- GroupChatStore 使用 SharedPreferences 分开保存房间与消息。GroupMember 含 id、昵称、人设、启用状态、providerId 与 modelId。会议保存参会快照，调用时从 AppSettings 查找当前配置，密钥不进快照。组织职位只影响提示词。
- app/lib/services/group_chat_store.dart 的 invokeGroupMemberModel 使用 Dio、GroupCancelToken 和 SSE，支持 Anthropic Messages、OpenAI Responses 与 Chat Completions。当前仅返回文本，无 JSON 模式、用量回传和统一输出限制。core 的 openai_client 支持 jsonOutput，但群聊未走该路径。扩展群聊适配器的可选参数，保持旧调用默认值。
- app/pubspec.yaml 未直接使用 SQLite。独立数据库按版本建表，用事务保存状态和已完成记录。异常退出恢复为暂停。旧群聊清空、删除不级联到会议。
- Android 已声明 dataSync 前台服务权限，MainActivity 有原生通道和 AgentChatService。会议需要独立通知和控制，避免占用普通聊天服务。

## 实施和验证

1. backend 新增纯 Dart 编排器和调度器，注入模型流、持久化回调。先实现四表、临时会议和五阶段闭环。用可重复模型流检查隔离、顺序、路由次数、弱模型和预算，再用已配置模型测量实际开销。
2. 加入打断、恢复、超时、通知操作及后台运行测试。流式增量只更新活跃气泡，提交时持久化。无厂商用量时明确标记估算。
3. 新迁移增加组织、部门、成员、事件及预留任务结构。接入多议程、审批、归档及查询。任务执行、附件存储、竞技和沙盘留待后续版本。
4. 回归旧群聊，分开记录模拟与真实模型的 3、5、10 人统计。真机锁屏两分钟、杀进程重启和通知操作需 Android 设备验证。
