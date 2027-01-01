package com.example.music_streaming_app;

final class MoveRules {
    static final String OLD = "com.example.music_streaming_app";
    static final String APP = "io.github.kespreme.minemusic";
    static final String AUTHORITY = OLD + ".move";
    static final String PERMISSION = OLD + ".permission.MOVE";
    static final long DAY = 86_400_000L;

    static boolean caller(String name, String[] owners, String ours, String theirs) {
        return APP.equals(name) && owners != null && owners.length == 1 && APP.equals(owners[0])
                && ours != null && ours.equals(theirs);
    }

    static boolean successor(String self, String name, long code, long expected, long installed,
                             String ours, String signer, String published) {
        return OLD.equals(self) && APP.equals(name) && code >= 110 && code >= installed
                && code == expected && ours != null && ours.equals(signer) && ours.equals(published);
    }

    static boolean readable(String mode, String path) {
        return "r".equals(mode) && path != null && path.matches("/(index|library|[0-9]{1,8})");
    }

    static boolean live(long now, long created, String receipt) {
        return receipt == null && created > 0 && now >= created && now - created < DAY;
    }
}
