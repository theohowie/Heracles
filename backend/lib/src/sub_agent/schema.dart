const databasePragmas = r'''
PRAGMA busy_timeout = 5000;
PRAGMA journal_mode = WAL;
PRAGMA foreign_keys = ON;

''';
const schemaV1 = r'''
CREATE TABLE agent_instances (
  id TEXT PRIMARY KEY,
  parent_agent_id TEXT,
  root_agent_id TEXT NOT NULL,
  session_id TEXT NOT NULL,
  task_id TEXT NOT NULL,
  depth INTEGER NOT NULL,
  profile_id TEXT NOT NULL,
  model_provider TEXT NOT NULL,
  model_id TEXT NOT NULL,
  status TEXT NOT NULL,
  can_delegate INTEGER NOT NULL,
  lease_owner TEXT,
  lease_expires_at TEXT,
  started_at TEXT,
  completed_at TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  FOREIGN KEY (task_id) REFERENCES agent_tasks(id)
);
CREATE INDEX idx_agents_session ON agent_instances(session_id);
CREATE INDEX idx_agents_root ON agent_instances(root_agent_id, status);

CREATE TABLE agent_tasks (
  id TEXT PRIMARY KEY,
  root_task_id TEXT NOT NULL,
  parent_task_id TEXT,
  assigned_agent_id TEXT, -- 允许为空，解除创建循环依赖
  objective TEXT NOT NULL,
  objective_hash TEXT NOT NULL,
  acceptance_criteria TEXT NOT NULL, -- JSON Array
  status TEXT NOT NULL,
  failure_policy TEXT NOT NULL DEFAULT 'SKIP_DOWNSTREAM',
  priority INTEGER NOT NULL DEFAULT 0,
  version INTEGER NOT NULL DEFAULT 1,
  rework_count INTEGER NOT NULL DEFAULT 0,
  max_rework_count INTEGER NOT NULL DEFAULT 2,
  result_summary TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX idx_tasks_root ON agent_tasks(root_task_id, status);
CREATE INDEX idx_tasks_hash ON agent_tasks(parent_task_id, objective_hash);

CREATE TABLE task_dependencies (
  task_id TEXT NOT NULL,
  depends_on_task_id TEXT NOT NULL,
  created_at TEXT NOT NULL,
  PRIMARY KEY (task_id, depends_on_task_id),
  FOREIGN KEY (task_id) REFERENCES agent_tasks(id),
  FOREIGN KEY (depends_on_task_id) REFERENCES agent_tasks(id)
);

CREATE TABLE task_versions (
  id TEXT PRIMARY KEY,
  task_id TEXT NOT NULL,
  version INTEGER NOT NULL,
  objective TEXT NOT NULL,
  reason TEXT NOT NULL,
  updated_by_agent_id TEXT NOT NULL,
  created_at TEXT NOT NULL,
  FOREIGN KEY (task_id) REFERENCES agent_tasks(id)
);

CREATE TABLE agent_steps (
  id TEXT PRIMARY KEY,
  agent_id TEXT NOT NULL,
  step_index INTEGER NOT NULL,
  role TEXT NOT NULL, -- system / user / assistant / tool
  content TEXT NOT NULL,
  tool_calls_json TEXT,
  token_input INTEGER DEFAULT 0,
  token_output INTEGER DEFAULT 0,
  created_at TEXT NOT NULL,
  FOREIGN KEY (agent_id) REFERENCES agent_instances(id)
);
CREATE UNIQUE INDEX idx_steps_agent_seq ON agent_steps(agent_id, step_index);

CREATE TABLE tool_executions (
  id TEXT PRIMARY KEY,
  idempotency_key TEXT UNIQUE NOT NULL,
  agent_id TEXT NOT NULL,
  step_index INTEGER NOT NULL,
  tool_name TEXT NOT NULL,
  is_side_effect INTEGER NOT NULL, -- 1 表示非幂等/有副作用
  arguments_json TEXT NOT NULL,
  status TEXT NOT NULL, -- PENDING / RUNNING / SUCCEEDED / FAILED / REJECTED
  output_text TEXT,
  error_message TEXT,
  started_at TEXT NOT NULL,
  completed_at TEXT,
  FOREIGN KEY (agent_id) REFERENCES agent_instances(id)
);

CREATE TABLE agent_messages (
  id TEXT PRIMARY KEY,
  root_task_id TEXT NOT NULL,
  from_agent_id TEXT NOT NULL,
  to_agent_id TEXT NOT NULL,
  sequence INTEGER NOT NULL,
  message_type TEXT NOT NULL,
  content TEXT NOT NULL,
  status TEXT NOT NULL, -- PENDING / DELIVERED / PROCESSED
  created_at TEXT NOT NULL,
  delivered_at TEXT
);

CREATE TABLE agent_events (
  id TEXT PRIMARY KEY,
  root_task_id TEXT NOT NULL,
  agent_id TEXT,
  task_id TEXT,
  event_type TEXT NOT NULL,
  sequence INTEGER NOT NULL,
  payload TEXT NOT NULL,
  created_at TEXT NOT NULL
);
CREATE UNIQUE INDEX idx_events_root_seq ON agent_events(root_task_id, sequence);

CREATE TABLE agent_budgets (
  id TEXT PRIMARY KEY,
  root_task_id TEXT NOT NULL,
  agent_id TEXT, -- NULL 表示根任务全局预算
  token_limit INTEGER,
  token_used INTEGER NOT NULL DEFAULT 0,
  model_call_limit INTEGER,
  model_call_used INTEGER NOT NULL DEFAULT 0,
  tool_call_limit INTEGER,
  tool_call_used INTEGER NOT NULL DEFAULT 0,
  time_limit_ms INTEGER,
  elapsed_time_ms INTEGER NOT NULL DEFAULT 0,
  cost_limit_usd REAL,
  cost_used_usd REAL NOT NULL DEFAULT 0.0,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE TABLE agent_context_snapshots (
  id TEXT PRIMARY KEY,
  agent_id TEXT NOT NULL,
  static_prefix_json TEXT NOT NULL,
  dynamic_context_json TEXT NOT NULL,
  created_at TEXT NOT NULL,
  FOREIGN KEY (agent_id) REFERENCES agent_instances(id)
);

CREATE TABLE agent_artifacts (
  id TEXT PRIMARY KEY,
  root_task_id TEXT NOT NULL,
  task_id TEXT NOT NULL,
  agent_id TEXT NOT NULL,
  artifact_type TEXT NOT NULL, -- file / markdown / json / diff
  title TEXT NOT NULL,
  uri_or_content TEXT NOT NULL,
  created_at TEXT NOT NULL
);
CREATE UNIQUE INDEX idx_message_sequence ON agent_messages(root_task_id, sequence);
CREATE INDEX idx_pending_tools ON tool_executions(agent_id, status);
CREATE TABLE agent_approvals (
  id TEXT PRIMARY KEY,
  agent_id TEXT NOT NULL REFERENCES agent_instances(id),
  task_version INTEGER NOT NULL,
  tool_name TEXT NOT NULL,
  arguments_json TEXT NOT NULL,
  reason TEXT NOT NULL,
  status TEXT NOT NULL CHECK(status IN ('PENDING','APPROVED','REJECTED','CONSUMED','EXPIRED')),
  created_at TEXT NOT NULL,
  expires_at TEXT NOT NULL
);
CREATE UNIQUE INDEX idx_pending_approval ON agent_approvals(agent_id) WHERE status='PENDING';
CREATE TABLE root_sessions (
 root_agent_id TEXT PRIMARY KEY REFERENCES agent_instances(id),
 workspace TEXT NOT NULL,
 provider_key TEXT NOT NULL
);
PRAGMA user_version = 1;
''';

// Ephemeral coordination shared by all engines using this application DB.
const schemaV2 = r'''
CREATE TABLE runtime_tickets (
  ticket TEXT PRIMARY KEY,
  resource TEXT NOT NULL,
  priority INTEGER NOT NULL,
  granted INTEGER NOT NULL DEFAULT 0,
  expires_ms INTEGER NOT NULL
);
CREATE INDEX idx_ticket_resource ON runtime_tickets(resource, granted, priority DESC);
CREATE TABLE provider_buckets (
  resource TEXT PRIMARY KEY,
  requests REAL NOT NULL,
  tokens REAL NOT NULL,
  updated_ms INTEGER NOT NULL
);
PRAGMA user_version = 2;
''';
