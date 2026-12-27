/// Pure JSON decoding and validation helpers for the administration console.
library;

import 'dart:convert';

typedef Json = Map<String, dynamic>;

/// Decodes a JSON object string, throwing [FormatException] for non-object payloads.
Json decodeJsonObject(String source) {
  final decoded = jsonDecode(source);
  if (decoded is Json) return decoded;
  throw const FormatException('Expected a JSON object');
}

extension JsonFields on Json {
  List<Json> rows(String name) {
    final value = this[name];
    if (value == null) return const [];
    if (value is! List<dynamic>) {
      throw FormatException('Expected a JSON array for "$name"');
    }
    return value.whereType<Json>().toList(growable: false);
  }

  String field(String name, [String fallback = '']) =>
      this[name]?.toString() ?? fallback;

  String requiredString(String name) {
    final value = this[name];
    if (value is String) return value;
    throw FormatException('Expected a string for "$name"');
  }

  int requiredInt(String name) {
    final value = this[name];
    if (value is int) return value;
    throw FormatException('Expected an integer for "$name"');
  }

  Json objectOrEmpty(String name) {
    final value = this[name];
    if (value == null) return const {};
    if (value is Json) return value;
    throw FormatException('Expected a JSON object for "$name"');
  }

  List<String> stringList(String name, {List<String> fallback = const []}) {
    final value = this[name];
    if (value == null) return fallback;
    if (value is! List<dynamic>) {
      throw FormatException('Expected a JSON array for "$name"');
    }
    final result = <String>[];
    for (final element in value) {
      if (element is! String) {
        throw FormatException('Expected string entries for "$name"');
      }
      result.add(element);
    }
    return result;
  }

  List<String> stringifiedList(String name) {
    final value = this[name];
    if (value == null) return const [];
    if (value is! List<dynamic>) {
      throw FormatException('Expected a JSON array for "$name"');
    }
    return value.map((element) => element.toString()).toList(growable: false);
  }
}
