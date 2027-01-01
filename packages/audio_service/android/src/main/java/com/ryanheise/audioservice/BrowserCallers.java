package com.ryanheise.audioservice;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.os.Build;

import java.security.MessageDigest;
import java.util.Arrays;
import java.util.HashSet;
import java.util.Set;

/**
 * Mine Music: who may browse the library (Android Auto, the system, ourselves).
 *
 * The service has to be exported, so any app can connect to it. Without this any
 * of them could read what the listener plays. MediaBrowserService has already
 * checked that the package name belongs to the calling uid.
 */
final class BrowserCallers {
    private static final String ANDROID_AUTO = "com.google.android.projection.gearhead";

    /** SHA-256 of Android Auto's release certificates, as listed in Google's UAMP sample. */
    private static final Set<String> AUTO_CERTS = new HashSet<>(Arrays.asList(
            "fdb00c43dbde8b51cb312aa81d3b5fa17713adb94b28f598d77f8eb89daceedf",
            "1ca8dcc0bed3cbd872d2cb791200c0292ca9975768a82d676b8b424fb65b5295"));

    private BrowserCallers() {}

    static boolean trusted(Context context, String caller) {
        if (caller == null) return false;
        if (caller.equals(context.getPackageName())) return true;
        PackageManager pm = context.getPackageManager();
        try {
            ApplicationInfo app = pm.getApplicationInfo(caller, 0);
            // Part of the phone: the system's own media card, the assistant,
            // Bluetooth, and Android Auto where it comes with the phone.
            if ((app.flags & ApplicationInfo.FLAG_SYSTEM) != 0) return true;
            if (pm.checkSignatures(context.getPackageName(), caller) == PackageManager.SIGNATURE_MATCH) {
                return true;
            }
            return ANDROID_AUTO.equals(caller) && signedByAndroidAuto(pm);
        } catch (Exception e) {
            return false;
        }
    }

    @SuppressWarnings("deprecation")
    private static boolean signedByAndroidAuto(PackageManager pm) throws Exception {
        Signature[] signers;
        if (Build.VERSION.SDK_INT >= 28) {
            PackageInfo info = pm.getPackageInfo(ANDROID_AUTO, PackageManager.GET_SIGNING_CERTIFICATES);
            signers = info.signingInfo.getApkContentsSigners();
        } else {
            signers = pm.getPackageInfo(ANDROID_AUTO, PackageManager.GET_SIGNATURES).signatures;
        }
        if (signers == null || signers.length == 0) return false;
        for (Signature signer : signers) {
            if (!AUTO_CERTS.contains(sha256(signer.toByteArray()))) return false;
        }
        return true;
    }

    private static String sha256(byte[] bytes) throws Exception {
        StringBuilder hex = new StringBuilder();
        for (byte b : MessageDigest.getInstance("SHA-256").digest(bytes)) {
            hex.append(String.format("%02x", b));
        }
        return hex.toString();
    }
}
