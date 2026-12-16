import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/settings.dart';
import 'package:heracles/services/group_chat_store.dart';
import 'package:heracles_backend/heracles_backend.dart';

void main() {
  for (final protocol in ProviderProtocol.values) {
    test(
      'meeting SSE, output cap and token usage for ${protocol.name}',
      () async {
        final dio = Dio();
        final settings = AppSettings(
          providers: [
            ModelProviderConfig(
              id: 'p',
              name: 'mock',
              baseUrl: 'https://example.invalid/v1',
              apiKey: 'secret',
              model: 'test',
              protocol: protocol,
            ),
          ],
        );
        const member = GroupMember(
          id: 'a',
          name: '主持',
          providerId: 'p',
          modelId: 'test',
        );
        final token = GroupCancelToken();
        final request = MeetingRequest(
          member,
          'system',
          'JSON',
          'private',
          128,
          token,
          true,
        );
        late Map body;
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              body = options.data as Map;
              final chunks = switch (protocol) {
                ProviderProtocol.openaiChat => [
                  {
                    'choices': [
                      {
                        'delta': {'content': '观点'},
                      },
                    ],
                  },
                  {
                    'usage': {'total_tokens': 22},
                  },
                ],
                ProviderProtocol.openaiResponses => [
                  {'type': 'response.output_text.delta', 'delta': '观点'},
                  {
                    'response': {
                      'usage': {'total_tokens': 22},
                    },
                  },
                ],
                ProviderProtocol.anthropic => [
                  {
                    'type': 'message_start',
                    'message': {
                      'usage': {
                        'input_tokens': 13,
                        'cache_read_input_tokens': 5,
                        'cache_creation_input_tokens': 2,
                        'output_tokens': 1,
                      },
                    },
                  },
                  {
                    'type': 'content_block_delta',
                    'delta': {'type': 'text_delta', 'text': '观点'},
                  },
                  {
                    'usage': {'output_tokens': 2},
                  },
                ],
              };
              final bytes = utf8.encode(
                chunks.map((c) => 'data: ${jsonEncode(c)}').join('\r\n\r\n'),
              );
              handler.resolve(
                Response<ResponseBody>(
                  requestOptions: options,
                  statusCode: 200,
                  data: ResponseBody(
                    Stream.fromIterable(
                      bytes.map((v) => Uint8List.fromList([v])),
                    ),
                    200,
                  ),
                ),
              );
            },
          ),
        );
        final output = await invokeGroupMemberModel(
          settings: settings,
          member: member,
          systemPrompt: 'system',
          messages: [
            const GroupTurnPromptMessage(role: 'user', content: 'JSON'),
          ],
          cancelToken: token,
          meeting: request,
          dioOverride: dio,
        ).join();
        expect(output, '观点');
        expect(request.usage, 22);
        if (protocol == ProviderProtocol.anthropic) {
          expect(request.cachedTokens, 5);
          expect(request.inputTokens, 20);
          expect(request.outputTokens, 2);
        }
        expect(body['stream'], true);
        expect(
          body[protocol == ProviderProtocol.openaiResponses
              ? 'max_output_tokens'
              : 'max_tokens'],
          128,
        );
        expect(jsonEncode(body), isNot(contains('secret')));
        if (protocol == ProviderProtocol.openaiChat) {
          expect(body['response_format']['type'], 'json_object');
          expect(body['stream_options']['include_usage'], true);
        }
        dio.close();
      },
    );
  }
}
