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
