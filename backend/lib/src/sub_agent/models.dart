import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dart_agent_core/dart_agent_core.dart';

import '../agent/heracles_agent.dart';

ModelConfig capOutput(ModelConfig config, int remaining) {
  final limit = config.maxTokens ?? 4096;
  if (limit <= remaining && config.maxTokens != null) return config;
  return ModelConfig(
    model: config.model,
    temperature: config.temperature,
    maxTokens: limit < remaining ? limit : remaining,
    topP: config.topP,
    topK: config.topK,
    extra: config.extra,
    generationConfig: config.generationConfig,
  );
}

/// Host-selected model. The runtime passes only the non-secret identity
/// and model name to the persistence isolate.
class RoleModel {
  RoleModel(this.providerKey, this.config);

  final String providerKey;
  final BackendConfig config;
  late final LLMClient client = HeraclesAgent.buildClientFor(
    config,
    maxRetries: 0,
  );
  late final ModelConfig model = ModelConfig(
    model: config.modelName,
    maxTokens: config.maxOutputTokens,
    temperature: config.temperature,
  );

  // Permit key rotation, but never resume against a different endpoint.
  late final String identity = sha256
      .convert(
        utf8.encode(
          jsonEncode([
            providerKey,
            config.provider.name,
            config.baseUrl,
            config.modelName,
          ]),
        ),
      )
      .toString();
}
