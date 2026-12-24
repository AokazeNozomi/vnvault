/// Shared policy for imported snapshots and player files carried into a build.
final _unsafeSaveExtension = RegExp(
  r'\.(exe|com|msi|bat|ps1|cmd|dll|lnk|vbs|sh|scr|url|desktop|so)$',
  caseSensitive: false,
);

bool isUnsafeSaveExtension(String name) => _unsafeSaveExtension.hasMatch(name);
