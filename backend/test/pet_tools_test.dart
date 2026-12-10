import 'dart:convert';

import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

void main() {
  test('create_pet_sprite validates and returns structured sprite payload', () async {
    final tool = buildPetTools().single;
    expect(tool.name, 'create_pet_sprite');

    final grid = List<String>.filled(16, '....kkkkkkkk....');
    final raw = await tool.executable!({
      'name': '赛博猫头鹰',
      'id': 'cyber-owl',
      'palette': {'k': '#111827', 'g': '#22c55e'},
      'idle': grid,
    }) as String;
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    expect(decoded['ok'], isTrue);
    expect(decoded['action'], 'pet_sprite_created');
    final sprite = decoded['sprite'] as Map<String, dynamic>;
    expect(sprite['id'], 'custom-cyber-owl');
    expect(sprite['name'], '赛博猫头鹰');
    expect((sprite['palette'] as Map)['g'], '#22C55E');
    expect((sprite['idle'] as List).length, 16);
    expect((sprite['walk1'] as List).length, 16);
    expect((sprite['drag'] as List).length, 16);
  });

  test('create_pet_sprite rejects invalid hex color and tiny grid', () async {
    final tool = buildPetTools().single;
    final badColor = jsonDecode(await tool.executable!({
      'name': '坏颜色',
      'palette': {'k': 'not-a-color'},
      'idle': List<String>.filled(16, '................'),
    }) as String) as Map<String, dynamic>;
    expect(badColor['ok'], isFalse);

    final badGrid = jsonDecode(await tool.executable!({
      'name': '太小',
      'palette': {'k': '#111827'},
      'idle': ['kk', 'kk'],
    }) as String) as Map<String, dynamic>;
    expect(badGrid['ok'], isFalse);
  });

  test('create_pet_sprite supports use_latest_image without manual ASCII grid', () async {
    final tool = buildPetTools().single;
    final decoded = jsonDecode(await tool.executable!({
      'name': '参考图宠物',
      'use_latest_image': true,
      'grid_size': 24,
    }) as String) as Map<String, dynamic>;
    expect(decoded['ok'], isTrue);
    expect(decoded['action'], 'pet_sprite_from_image');
    expect(decoded['name'], '参考图宠物');
    expect(decoded['grid_size'], 24);
  });
}
