import 'package:material_ui/material_ui.dart';

import '../../i18n/strings.g.dart';
import 'runtime.dart';

/// Discovery is opt-in. Never cache other Steam accounts' titles locally.
class SteamLibrary extends StatefulWidget {
  const SteamLibrary({required this.runtime, super.key});
  final GameRuntime runtime;
  @override
  State<SteamLibrary> createState() => _SteamLibraryState();
}

class _SteamLibraryState extends State<SteamLibrary> {
  late final _games = widget.runtime.discoverSteam();
  String _filter = '';
  Future<void> _play(SteamGame game) async {
    try {
      await widget.runtime.launchSteam(game);
    } on Object {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.t.error)));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Steam')),
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              autofocus: true,
              onChanged: (value) =>
                  setState(() => _filter = value.toLowerCase()),
              decoration: const InputDecoration(
                hintText: 'Search installed Steam games',
                prefixIcon: Icon(Icons.search_rounded),
              ),
            ),
          ),
          Expanded(
            child: FutureBuilder(
              future: _games,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(child: Text(context.t.error));
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final matches = snapshot.requireData
                    .where((g) => g.name.toLowerCase().contains(_filter))
                    .toList();
                if (matches.isEmpty) {
                  return const Center(
                    child: Text('No installed Steam games found.'),
                  );
                }
                return ListView.builder(
                  itemCount: matches.length,
                  itemBuilder: (context, index) {
                    final game = matches[index];
                    return ListTile(
                      title: Text(game.name),
                      subtitle: Text('Steam · ${game.appId}'),
                      trailing: const Icon(Icons.open_in_new_rounded),
                      onTap: () => _play(game),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}
