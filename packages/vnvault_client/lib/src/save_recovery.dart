/// Recovery signals shared by the installer and save synchronization.
library;

/// An interrupted restore left local files that need review.
///
/// Stop play, sync and updates for this installation. Preserve the game
/// files, restore markers and backups together. Once you have reconciled
/// the local save slots and completed recovery, reload the history before
/// selecting a revision. An automatic retry could discard the only copy.
final class SaveRecoveryRequired implements Exception {
  const SaveRecoveryRequired();

  @override
  String toString() =>
      'Save restore interrupted. Recover the previous saves before syncing or updating.';
}
