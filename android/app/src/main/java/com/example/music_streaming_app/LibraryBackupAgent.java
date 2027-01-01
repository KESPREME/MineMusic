package com.example.music_streaming_app;

import android.app.backup.BackupAgentHelper;
import android.app.backup.FullBackupDataOutput;
import android.content.SharedPreferences;
import java.io.IOException;

/** The XML allow-list includes one preferences file. Skip it while a legacy
 * sign-in is still waiting for migration to encrypted storage. */
public final class LibraryBackupAgent extends BackupAgentHelper {
    @Override public void onFullBackup(FullBackupDataOutput data) throws IOException {
        SharedPreferences prefs = getSharedPreferences("FlutterSharedPreferences", 0);
        if (prefs.contains("flutter.youtube_account_sessions_v2")
                || prefs.contains("flutter.youtube_cookies")) return;
        super.onFullBackup(data);
    }
}
