// The words of Backup and restore, the same in both themes.

import '../../services/backup/backup_service.dart';

const String kBackupTitle = 'Backup and restore';
const String kBackupRowDetail = 'Your library and settings, in a file you keep';
const String kBackupIntro =
    'A backup is one file that you keep. It holds your playlists and their '
    'covers, liked songs, history, listening record and settings.';
const String kBackupNotInFile =
    'Your Google sign-in is not in the file. Downloaded songs and recent '
    'searches are not in it either.';
const String kBackupSave = 'Save a backup';
const String kBackupSaveDetail = 'Choose where to keep the file';
const String kBackupOpen = 'Restore from a file';
const String kBackupOpenDetail =
    'Add a backup to what is here, or put it in its place';
const String kBackupFound = 'In this backup';
const String kBackupAlsoSettings = 'Also use its settings';
const String kBackupAlsoSettingsDetail =
    'When you add. Replacing always uses them.';
const String kBackupAdd = 'Add to what is here';
const String kBackupAddDetail =
    'Nothing here is removed. History keeps its 20 latest songs.';
const String kBackupReplace = 'Replace what is here';
const String kBackupReplaceDetail =
    'What is here goes. A copy is kept, so you can undo.';
const String kBackupCancel = 'Cancel';
const String kBackupUndo = 'Undo the last restore';
const String kBackupSaving = 'Saving…';
const String kBackupOpening = 'Reading the file…';
const String kBackupRestoring = 'Restoring…';

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String backupDate(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

String undoDetail(DateTime since) =>
    'Puts back what was here on ${backupDate(since)}, before that restore. '
    'Changes made since then go.';

String _count(int n, String one, String many) => '$n ${n == 1 ? one : many}';

String madeOn(BackupData data) => data.appVersion.isEmpty
    ? 'Made on ${backupDate(data.createdAt)}'
    : 'Made on ${backupDate(data.createdAt)} with Mine Music ${data.appVersion}';

List<String> backupContents(BackupData data) {
  final s = data.summary;
  return [
    if (s.playlists > 0) _count(s.playlists, 'playlist', 'playlists'),
    if (s.liked > 0) _count(s.liked, 'liked song', 'liked songs'),
    if (s.history > 0) _count(s.history, 'song in history', 'songs in history'),
    if (s.plays > 0)
      _count(s.plays, 'play in the listening record',
        'plays in the listening record'),
    s.settings == 0 ? 'No settings' : 'Your settings',
  ];
}

const Map<String, String> _names = {
  'userPlaylists': 'playlists',
  'likedSongs': 'liked songs',
  'recentlyPlayed': 'history',
  'listening_log_v1': 'listening record',
};

String savedMessage(BackupData data) {
  final out = StringBuffer('Backup saved.');
  if (data.skippedCovers > 0) {
    out.write(' ${_count(data.skippedCovers, 'playlist cover was', 'playlist covers were')} '
        'too large to include.');
  }
  if (data.unreadable.isNotEmpty) {
    final what = {for (final k in data.unreadable) _names[k] ?? 'a setting'};
    out.write(' Not in the file, because it could not be read: '
        '${what.join(', ')}.');
  }
  return out.toString();
}
