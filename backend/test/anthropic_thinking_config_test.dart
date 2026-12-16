import 'dart:async';

import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

class _CapturingLLMClient extends LLMClient {
  ModelConfig? lastConfig;

  @override
  Future<ModelMessage> generate(
    List<LLMMessage> messages, {
    List<Tool>? tools,
    ToolChoice? toolChoice,
    required ModelConfig modelConfig,
    bool? jsonOutput,
    CancelToken? cancelToken,
  }) async {
    lastConfig = modelConfig;
    return ModelMessage(textOutput: 'ok', model: modelConfig.model);
  }

  @override
  Future<Stream<StreamingMessage>> stream(
    List<LLMMessage> messages, {
    List<Tool>? tools,
    ToolChoice? toolChoice,
    required ModelConfig modelConfig,
    bool? jsonOutput,
    CancelToken? cancelToken,
  }) async {
    lastConfig = modelConfig;
    return Stream.value(
      StreamingMessage(
        modelMessage: ModelMessage(textOutput: 'ok', model: modelConfig.model),
      ),
    );
  }
}

void main() {
  Future<ModelConfig> captureConfig({
    required String modelName,
    String? reasoningEffort,
  }) async {
    final client = _CapturingLLMClient();
    final agent = HeraclesAgent(
      config: BackendConfig(
        provider: BackendProvider.anthropic,
        apiKey: 'test-key',
        baseUrl: 'https://example.invalid/v1',
        modelName: modelName,
        reasoningEffort: reasoningEffort,
        maxOutputTokens: 4096,
        temperature: 0.2,
      ),
      capabilities: const Capabilities(),
      client: client,
    );
    await agent.run('ping').drain<void>();
    return client.lastConfig!;
  }

  test('Claude 5 / fable / 4.6+ uses adaptive thinking + output_config.effort', () async {
    final cfg = await captureConfig(
      modelName: 'claude-fable-5-2',
      reasoningEffort: 'high',
    );
    expect(cfg.temperature, isNull);
    expect(cfg.extra, {
      'thinking': {'type': 'adaptive'},
      'output_config': {'effort': 'high'},
    });

    final cfgMax = await captureConfig(
      modelName: 'claude-opus-4-7',
      reasoningEffort: 'xhigh',
    );
    expect(cfgMax.extra, {
      'thinking': {'type': 'adaptive'},
      'output_config': {'effort': 'max'},
    });
  });

  test('Legacy Claude 3.7 / 4.0 / 4.5 keeps enabled + budget_tokens', () async {
    final cfg = await captureConfig(
      modelName: 'claude-sonnet-4-5-20250929',
      reasoningEffort: 'low',
    );
    expect(cfg.temperature, isNull);
    expect(cfg.extra, {
      'thinking': {'type': 'enabled', 'budget_tokens': 2048},
    });
    expect(cfg.maxTokens, greaterThan(2048));
  });

  test('Anthropic thinking=off/none omits thinking and extra', () async {
    final cfg = await captureConfig(
      modelName: 'claude-fable-5-2',
      reasoningEffort: 'none',
    );
    expect(cfg.extra, isNull);
    expect(cfg.temperature, 0.2);
  });
}
