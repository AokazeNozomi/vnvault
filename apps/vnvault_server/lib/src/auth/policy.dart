import 'dart:io';

Uri canonicalOrigin(String value, {bool allowPath = false}) {
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.authority.contains('@') ||
      value.contains('\\') ||
      uri.hasFragment ||
      uri.hasQuery ||
      uri.port < 1 ||
      uri.port > 65535 ||
      (!allowPath && uri.path.isNotEmpty && uri.path != '/') ||
      !(uri.scheme == 'https' ||
          (uri.scheme == 'http' &&
              const {'localhost', '127.0.0.1', '::1'}.contains(uri.host)))) {
    throw StateError('Invalid public origin or issuer');
  }
  return allowPath ? uri : Uri.parse(uri.origin);
}

InternetAddress _parseAddress(String input) {
  final address = InternetAddress.tryParse(input.trim());
  if (address == null || input.contains('%')) {
    throw const FormatException('Invalid IP');
  }
  final bytes = address.rawAddress;
  if (bytes.length == 16 &&
      bytes.take(10).every((b) => b == 0) &&
      bytes[10] == 255 &&
      bytes[11] == 255) {
    return InternetAddress.fromRawAddress(bytes.sublist(12));
  }
  return address;
}

final class _Network {
  _Network(this.network, this.prefix);
  final InternetAddress network;
  final int prefix;

  factory _Network.parse(String input) {
    final parts = input.trim().split('/');
    final address = _parseAddress(parts.first);
    final width = address.rawAddress.length * 8;
    final prefix = parts.length == 1 ? width : int.tryParse(parts.last);
    if (parts.length > 2 || prefix == null || prefix < 1 || prefix > width) {
      throw const FormatException('Invalid proxy range');
    }
    return _Network(address, prefix);
  }

  bool contains(InternetAddress address) {
    final bytes = address.rawAddress;
    final subnet = network.rawAddress;
    if (bytes.length != subnet.length) return false;
    for (var bit = 0; bit < prefix; bit++) {
      final mask = 0x80 >> (bit % 8);
      if ((bytes[bit ~/ 8] & mask) != (subnet[bit ~/ 8] & mask)) return false;
    }
    return true;
  }
}

String rateBucket(String address) {
  final ip = _parseAddress(address);
  final bytes = ip.rawAddress;
  if (bytes.length == 16) bytes.fillRange(8, 16, 0);
  return InternetAddress.fromRawAddress(bytes).address;
}

/// Identity headers refer to the immediate authenticated proxy.
/// Forwarded addresses only influence throttling.
class ProxyTrust {
  ProxyTrust(String? value) {
    if (value == null) return;
    try {
      _trusted = value.split(',').map(_Network.parse).toList();
    } on FormatException {
      throw StateError('Invalid TRUSTED_PROXIES. Refusing to start.');
    }
  }
  List<_Network> _trusted = const [];
  bool get configured => _trusted.isNotEmpty;
  bool trusts(String address) =>
      _trusted.any((network) => network.contains(_parseAddress(address)));

  String client(String peer, Iterable<String> lines) {
    var address = _parseAddress(peer);
    if (!trusts(peer)) return address.address;
    final hops = lines.expand((line) => line.split(',')).toList();
    if (hops.length > 32) throw const FormatException('Too many proxy hops');
    for (final hop in hops.reversed) {
      if (!trusts(address.address)) break;
      address = _parseAddress(hop);
    }
    return address.address;
  }
}

final class RequestLimits {
  RequestLimits({this.capacity = 4096});
  final int capacity;
  final _buckets = <String, ({int count, int minute})>{};

  bool take(
    String address, {
    bool login = false,
    bool files = false,
    bool saves = false,
    int? minute,
  }) {
    final now = minute ?? DateTime.now().millisecondsSinceEpoch ~/ 60000;
    final key = '$login/$files/$saves/${rateBucket(address)}';
    final last = _buckets.remove(key);
    final count = last != null && last.minute == now ? last.count + 1 : 1;
    if (_buckets.length >= capacity) _buckets.remove(_buckets.keys.first);
    _buckets[key] = (count: count, minute: now);
    // A single unpacked game can require thousands of small file requests.
    final limit = login
        ? 10
        : files
        ? 60000
        : saves
        ? 12000
        : 1800;
    return count <= limit;
  }
}

/// An authenticated host has its own capacity even behind shared NAT.
/// Polls are independent of transfers. A snapshot has up to 4096 blocks.
class AgentBudget {
  int _polls = 0;
  int _blocks = 0;
  int _window = -1;
  bool take({required bool transfer, int? minute}) {
    final now = minute ?? DateTime.now().millisecondsSinceEpoch ~/ 60000;
    if (now != _window) {
      _window = now;
      _polls = 0;
      _blocks = 0;
    }
    return transfer ? ++_blocks <= 12000 : ++_polls <= 360;
  }
}
