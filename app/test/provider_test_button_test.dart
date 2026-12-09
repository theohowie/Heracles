import 'package:flutter_test/flutter_test.dart';

import 'package:heracles/models/settings.dart';
import 'package:heracles/widgets/provider_test_button.dart';

void main() {
  test('resolveProviderTestEndpoint handles all 3 protocols and URL variants', () {
    // OpenAI Chat Completions
    expect(
      resolveProviderTestEndpoint(
        'https://api.deepseek.com',
        ProviderProtocol.openaiChat,
      ),
      'https://api.deepseek.com/v1/chat/completions',
    );
    expect(
      resolveProviderTestEndpoint(
        'https://api.deepseek.com/v1/',
        ProviderProtocol.openaiChat,
      ),
      'https://api.deepseek.com/v1/chat/completions',
    );
    expect(
      resolveProviderTestEndpoint(
        'https://dashscope.aliyuncs.com/compatible-mode/v1',
        ProviderProtocol.openaiChat,
      ),
      'https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions',
    );
    expect(
      resolveProviderTestEndpoint(
        'https://open.bigmodel.cn/api/paas/v4',
        ProviderProtocol.openaiChat,
      ),
      'https://open.bigmodel.cn/api/paas/v4/chat/completions',
    );
    expect(
      resolveProviderTestEndpoint(
        'https://relay.example.com/v1/chat/completions',
        ProviderProtocol.openaiChat,
      ),
      'https://relay.example.com/v1/chat/completions',
    );

    // Anthropic
    expect(
      resolveProviderTestEndpoint(
        'https://api.anthropic.com',
        ProviderProtocol.anthropic,
      ),
      'https://api.anthropic.com/v1/messages',
    );
    expect(
      resolveProviderTestEndpoint(
        'https://api.anthropic.com/v1',
        ProviderProtocol.anthropic,
      ),
      'https://api.anthropic.com/v1/messages',
    );
    expect(
      resolveProviderTestEndpoint(
        'https://relay.example.com/v1/messages',
        ProviderProtocol.anthropic,
      ),
      'https://relay.example.com/v1/messages',
    );

    // OpenAI Responses
    expect(
      resolveProviderTestEndpoint(
        'https://api.openai.com',
        ProviderProtocol.openaiResponses,
      ),
      'https://api.openai.com/v1/responses',
    );
    expect(
      resolveProviderTestEndpoint(
        'https://api.openai.com/v1',
        ProviderProtocol.openaiResponses,
      ),
      'https://api.openai.com/v1/responses',
    );
    expect(
      resolveProviderTestEndpoint(
        'https://api.openai.com/v1/responses',
        ProviderProtocol.openaiResponses,
      ),
      'https://api.openai.com/v1/responses',
    );
  });
}
