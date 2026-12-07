// LAS Recomp on Android: SDL's activity runs the runtime (libmain.so, runtime/main.c). Before the native code starts
// this sets up what the desktop finds next to its executable (runtime/platform/android.c, runtime/paths.c):
// - the shipped resources (assets/res: the start screen's font, the icon) copied to <internal files>/res;
// - the Vulkan driver: the first driver in <external files>/drivers (a .so, or an adrenotools .zip: Turnip), copied to
//   internal storage (dlopen refuses external storage) and named in LARECOMP_VK_DRIVER; none there = the system's;
// - LARECOMP_NATIVE_LIB_DIR: where adrenotools finds its hook libraries;
// - the game code (lasgame.so + lasgame.so.id, built from the player's own game files: android/build_gamelib.sh) from
//   <external files>/extracted to <internal files>/res, where runtime/gamelib.c looks for it next to "the executable".
// - the game code's builder (docs/ANDROID-PORT.md, Fase 6): assets/gen (the generator, its Python's standard library,
//   zig's headers) unpacked to <internal files>/gen once per app version, named in LARECOMP_GEN_DIR; its programs
//   (libpymain.so, libzig.so) are in nativeLibraryDir;
// - the system's pickers for the start screen (runtime/ui/launcher.mm): the game files folder (exefs/ and romfs/ are
//   found in it and copied to <external files>/extracted) and the Vulkan driver (a .zip copied to the drivers folder).
// The data root (game files, saves, settings) is <external files>: /sdcard/Android/data/com.lasrecomp.android/files.
// While in front it reports the battery and thermal state once a second for the performance overlay
// (runtime/ui/perf_overlay.mm): apps can't read those in /sys.
package com.lasrecomp;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.provider.OpenableColumns;
import android.content.IntentFilter;
import android.content.res.AssetManager;
import android.os.BatteryManager;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.system.ErrnoException;
import android.system.Os;
import android.util.Log;

import org.libsdl.app.SDLActivity;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;

public class LASRecompActivity extends SDLActivity {
    private static final String TAG = "LASRecomp";

    private final Handler stats = new Handler(Looper.getMainLooper());
    private final Runnable report = new Runnable() {
        @Override
        public void run() {
            reportDeviceStats();
            stats.postDelayed(this, 1000);
        }
    };

    private static native void nativeDeviceStats(float battTempC, float battPct, float watts, int thermal, float headroom,
                                                 float displayHz);

    // The game's rumble on the phone's (or a handheld's) own motor, where the controller has none (hle/input.c
    // input_rumble_poll, Controls > Phone's motor): a one-shot of ms at amplitude 1-255 the native side renews while the
    // game keeps vibrating, so a stalled game stops it; 0 stops it now.
    public static void vibrateDevice(int amplitude, int ms) {
        LASRecompActivity a = self;
        if (a == null) return;
        try {
            android.os.Vibrator v;
            if (android.os.Build.VERSION.SDK_INT >= 31) {
                android.os.VibratorManager vm = (android.os.VibratorManager) a.getSystemService(android.content.Context.VIBRATOR_MANAGER_SERVICE);
                v = vm != null ? vm.getDefaultVibrator() : null;
            } else {
                v = (android.os.Vibrator) a.getSystemService(android.content.Context.VIBRATOR_SERVICE);
            }
            if (v == null || !v.hasVibrator()) return;
            if (amplitude <= 0) { v.cancel(); return; }
            int amp = v.hasAmplitudeControl() ? Math.max(1, Math.min(255, amplitude)) : android.os.VibrationEffect.DEFAULT_AMPLITUDE;
            // as a game's, not touch feedback: with the phone's touch vibration off, HyperOS ignored those
            android.media.AudioAttributes aa = new android.media.AudioAttributes.Builder()
                .setUsage(android.media.AudioAttributes.USAGE_GAME).build();
            v.vibrate(android.os.VibrationEffect.createOneShot(ms, amp), aa);
        } catch (Throwable t) {
            Log.w(TAG, "vibrateDevice: " + t);
        }
    }

    // Frame generation (runtime/nvn/vulkan/framegen.c): the display's fastest mode at its resolution, for in-between
    // frames at any frame rate (the game's 60 on a 120 Hz display: 120 on the screen); 0: the system's own choice
    public static void preferRefreshRate(float hz) {
        self.runOnUiThread(() -> {
            android.view.Display d = self.getDisplay();
            if (d == null) return;
            android.view.Display.Mode cur = d.getMode(), pick = null;
            for (android.view.Display.Mode m : d.getSupportedModes())
                if (hz > 0 && m.getPhysicalWidth() == cur.getPhysicalWidth() && m.getPhysicalHeight() == cur.getPhysicalHeight()
                    && m.getRefreshRate() <= hz + 1 && (pick == null || m.getRefreshRate() > pick.getRefreshRate()))
                    pick = m;
            android.view.WindowManager.LayoutParams lp = self.getWindow().getAttributes();
            lp.preferredDisplayModeId = pick != null ? pick.getModeId() : 0;
            lp.preferredRefreshRate = pick != null ? pick.getRefreshRate() : 0;
            self.getWindow().setAttributes(lp);
            Log.i(TAG, "display mode: " + (pick != null ? pick.getRefreshRate() + " Hz preferred" : "the system's"));
        });
    }
    // the start screen (runtime/ui/launcher.mm)
    private static native boolean nativeBuildIdOk(byte[] head);
    private static native void nativeImportBegin(String name);
    private static native void nativeImportProgress(long done, long total);
    private static native void nativeImportDone(int result);
    private static native void nativeImportFailure(String reason);
    private static native void nativeImportChecking();
    private native String nativeBuildRomfs(String[] paths, long[] sizes);
    private native String nativeUseRomfsImage(int fd);  // (a ready-made romfs.bin: launcher.mm)
    private native String nativeUseRomfsInPlace(String path);  // (the game files used in place: launcher.mm)
    private static native void nativeDriverPicked(String name);
    private static native void nativeSaveTransferDone(String message);
    private static native void nativeModImportDone(String message);
    private static native void nativeLogFolderPicked(String name);
    private static native void nativeFontsPicked(String[] paths);

    private static final int REQ_GAME = 0x4c41, REQ_DRIVER = 0x4c42;
    private static final int REQ_SAVE_FOLDER = 0x4c43, REQ_SAVE_ZIP = 0x4c44, REQ_SAVE_EXPORT = 0x4c45, REQ_MOD = 0x4c46;
    private static final int REQ_LOG = 0x4c47, REQ_DRIVER_RECOVER = 0x4c48, REQ_FONTS = 0x4c49;
    private File saveTarget;
    private boolean exportPrevious;
    private static LASRecompActivity self;

    @Override
    protected String[] getLibraries() {
        return new String[] {"SDL3", "shaderc_shared", "main"};
    }

    @Override
    protected void onCreate(Bundle state) {
        try {
            File res = new File(getFilesDir(), "res");
            copyAssets("res", res);
            File games = new File(getExternalFilesDir(null), "extracted");
            copyIfChanged(new File(games, "lasgame.so"), new File(res, "lasgame.so"));
            copyIfChanged(new File(games, "lasgame.so.id"), new File(res, "lasgame.so.id"));
            setenv("LARECOMP_NATIVE_LIB_DIR", getApplicationInfo().nativeLibraryDir);
            setenv("LARECOMP_APP", appLine());
            setenv("LARECOMP_LAST_EXIT", lastExit());
            setenv("LARECOMP_EXIT_MARK", new File(getFilesDir(), "fatal-told").getAbsolutePath());  // (exitNotice)
            setenv("LARECOMP_BOOT_STATE", bootState());
            File gen = new File(getFilesDir(), "gen");
            unpackGen(gen);
            setenv("LARECOMP_GEN_DIR", gen.getAbsolutePath());
            if (getIntent() != null && SYSTEM_DRIVER.equals(getIntent().getAction())) dropCustomDriver();
            File driver = customDriver();
            setenv("LARECOMP_VK_DRIVER", driver != null ? driver.getAbsolutePath() : "");
            // testing: the runtime's LARECOMP_* switches from the launch intent, separated by commas (adb shell drops
            // the quotes around spaces), e.g. LARECOMP_VK_DRIVER= is the system driver:
            // adb shell am start -n com.lasrecomp.android/com.lasrecomp.LASRecompActivity --es env LARECOMP_NO_LAUNCHER=1,LARECOMP_VK_DRIVER=
            String env = getIntent() != null ? getIntent().getStringExtra("env") : null;
            if (env != null) {  // (a piece without '=' continues the previous value: LARECOMP_GPUPROF_AT=1500,1750)
                String name = null, value = null;
                for (String kv : env.trim().split("[,\\s]+")) {
                    int eq = kv.indexOf('=');
                    if (eq > 0) {
                        if (name != null) setenv(name, value);
                        name = kv.substring(0, eq);
                        value = kv.substring(eq + 1);
                    } else if (name != null) value += "," + kv;
                }
                if (name != null) setenv(name, value);
                // (debugging) the game code built on the phone, out where adb can read it: a crash's host addresses
                if (env.contains("LARECOMP_EXPORT_GAMELIB")) {
                    File lib = new File(res, "lasgame.so");
                    if (lib.exists()) try (InputStream in = new FileInputStream(lib)) {
                        copy(in, new File(getExternalFilesDir(null), "lasgame-export.so"));
                    }
                }
            }
        } catch (IOException | ErrnoException e) {
            Log.e(TAG, "setup: " + e);
        }
        self = this;
        super.onCreate(state);
        // SDL's own immersive full screen (no status / navigation bar, the camera cutout used): SDL's onCreate asks
        // for the windowed style, and keeps the bars hidden once its full screen mode is on
        setWindowStyle(true);
        if (state == null) exitNotice();
    }

    @Override
    protected void onResume() {
        super.onResume();
        stats.post(report);
        PlayService.start(this);  // (keeps the game alive at the home screen: PlayService.java)
    }

    @Override
    protected void onDestroy() {
        PlayService.stop(this);
        super.onDestroy();
    }

    @Override
    protected void onPause() {
        stats.removeCallbacks(report);
        super.onPause();
    }

    // Battery temperature, charge and power draw, and Android's thermal state (runtime/platform/android.c).
    private void reportDeviceStats() {
        try {
            Intent b = registerReceiver(null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
            float temp = -1, pct = -1, watts = 0;
            if (b != null) {
                temp = b.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, -10) / 10f;
                int level = b.getIntExtra(BatteryManager.EXTRA_LEVEL, -1), scale = b.getIntExtra(BatteryManager.EXTRA_SCALE, -1);
                if (level >= 0 && scale > 0) pct = level * 100f / scale;
                int mv = b.getIntExtra(BatteryManager.EXTRA_VOLTAGE, 0);
                BatteryManager bm = getSystemService(BatteryManager.class);
                long now = bm != null ? Math.abs(bm.getLongProperty(BatteryManager.BATTERY_PROPERTY_CURRENT_NOW)) : 0;
                if (now > 0 && now < 20000) now *= 1000;  // (some devices report mA instead of uA)
                watts = now * (float) mv / 1e9f;
            }
            PowerManager pm = getSystemService(PowerManager.class);
            int thermal = pm != null ? pm.getCurrentThermalStatus() : -1;
            float headroom = pm != null ? pm.getThermalHeadroom(10) : -1;
            android.view.Display display = getDisplay();
            nativeDeviceStats(temp, pct, watts, thermal, Float.isNaN(headroom) ? -1 : headroom,
                              display != null ? display.getRefreshRate() : 0);
        } catch (Throwable t) {  // (also before libmain is loaded: UnsatisfiedLinkError)
            Log.w(TAG, "device stats: " + t);
        }
    }

    // ---- the game code's builder: assets/gen, unpacked only when its bundled content changes (runtime/gamebuild.c)
    private void unpackGen(File dir) throws IOException {
        String[] top = getAssets().list("gen");
        if (top == null || top.length == 0) return;  // (an APK without it: android/deps/build_gen_deps.sh not run)
        String stamp;
        try (InputStream in = getAssets().open("gen.id")) {
            stamp = "sha256:" + new String(in.readAllBytes(), java.nio.charset.StandardCharsets.US_ASCII).trim();
        } catch (IOException missingFingerprint) {
            // Compatibility with APKs built before gen.id was introduced.
            try {
                stamp = "install:" + getPackageManager().getPackageInfo(getPackageName(), 0).lastUpdateTime;
            } catch (Exception e) {
                throw new IOException("Could not identify the bundled game builder", e);
            }
        }
        File st = new File(dir, ".stamp");
        if (st.exists() && stamp.equals(readSmall(st))) return;
        deleteTree(dir);
        copyAssetTree("gen", dir);
        try (OutputStream o = new FileOutputStream(st)) {
            o.write(stamp.getBytes());
        }
        Log.i(TAG, "unpacked the game code builder to " + dir);
    }

    private void copyAssetTree(String from, File to) throws IOException {
        AssetManager am = getAssets();
        String[] names = am.list(from);
        if (names == null || names.length == 0) {  // a file (or an empty folder)
            try (InputStream in = am.open(from)) {
                to.getParentFile().mkdirs();
                copy(in, to);
            } catch (IOException e) {
                to.mkdirs();
            }
            return;
        }
        to.mkdirs();
        for (String n : names) copyAssetTree(from + "/" + n, new File(to, n));
    }

    // ---- pickers (called from the start screen, on SDL's thread)
    private static volatile boolean importInPlace;  // (the next game folder picked: its romfs/ or romfs.bin used where it is)

    public static void pickGameFolder() {
        importInPlace = false;
        self.runOnUiThread(() -> {
            try {
                self.startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), REQ_GAME);
            } catch (Exception e) {
                Log.e(TAG, "folder picker: " + e);
                nativeImportDone(1);
            }
        });
    }

    // Game files used in place (the start screen's Game files: Use them in place): the native side reads the picked
    // romfs/ or romfs.bin by its path (runtime/services/fs.c, romfs.link), which Android allows only with the access to
    // all files. Without it, the system's page for it opens and the setup waits for the folder to be chosen again. From
    // BOTWRecompAndroid (f1d15ba).
    public static void pickGameFolderInPlace() {
        if (android.os.Build.VERSION.SDK_INT >= 30 && !android.os.Environment.isExternalStorageManager()) {
            self.runOnUiThread(() -> {
                try {
                    self.startActivity(new Intent(android.provider.Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                            Uri.parse("package:" + self.getPackageName())));
                } catch (Exception e) {
                    self.startActivity(new Intent(android.provider.Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION));
                }
            });
            nativeImportFailure("Allow LAS Recomp to access all files (the page Android just opened), then choose the folder again.");
            return;
        }
        pickGameFolder();
        importInPlace = true;
    }

    // A file or folder the file picker gave (its document id: "primary:Download/LAS", "1A2B-3C4D:Games/LAS/romfs.bin",
    // "raw:/storage/...") as a path the native side can open, or null (a cloud provider, or nothing there)
    private static String documentPath(String id) {
        if (id == null) return null;
        String path;
        if (id.startsWith("raw:")) path = id.substring(4);
        else {
            int c = id.indexOf(':');
            if (c < 0) return null;
            String vol = id.substring(0, c), rel = id.substring(c + 1);
            File base = "primary".equalsIgnoreCase(vol) ? android.os.Environment.getExternalStorageDirectory() : new File("/storage/" + vol);
            path = rel.isEmpty() ? base.getPath() : new File(base, rel).getPath();
        }
        return new File(path).exists() ? path : null;
    }

    public static void pickDriver() {
        self.runOnUiThread(() -> {
            Intent i = new Intent(Intent.ACTION_OPEN_DOCUMENT);
            i.addCategory(Intent.CATEGORY_OPENABLE);
            i.setType("*/*");
            try {
                self.startActivityForResult(i, REQ_DRIVER);
            } catch (Exception e) {
                Log.e(TAG, "file picker: " + e);
            }
        });
    }

    // The Switch fonts (Settings > Saves & files > Import fonts): any type - .bfttf has no MIME type, so SDL's picker
    // (filtered by the types of its extensions) only let .ttf files be chosen, and it hands back content:// addresses
    // that fopen can't read and that don't carry the file's name (issue #3). Copied with their names (copyFonts),
    // then the start screen checks the names and imports them (launcher.mm import_fonts).
    public static void pickFonts() {
        self.runOnUiThread(() -> {
            Intent i = new Intent(Intent.ACTION_OPEN_DOCUMENT);
            i.addCategory(Intent.CATEGORY_OPENABLE);
            i.setType("*/*");
            i.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true);
            try {
                self.startActivityForResult(i, REQ_FONTS);
            } catch (Exception e) {
                Log.e(TAG, "font picker: " + e);
            }
        });
    }

    // Called only from prelaunch settings. Native code holds PLAY until the picker/worker completes.
    // 0: folder import, 1: ZIP import, 2: ZIP export, 3: previous saves ZIP export.
    public static void transferSaves(String path, int mode) {
        LASRecompActivity activity = self;
        activity.runOnUiThread(() -> {
            activity.saveTarget = new File(path);
            activity.exportPrevious = mode == 3;
            Runnable pick = () -> {
                try {
                    Intent intent;
                    int request;
                    if (mode == 0) {
                        intent = new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE);
                        request = REQ_SAVE_FOLDER;
                    } else {
                        intent = new Intent(mode == 1 ? Intent.ACTION_OPEN_DOCUMENT : Intent.ACTION_CREATE_DOCUMENT);
                        intent.addCategory(Intent.CATEGORY_OPENABLE);
                        intent.setType(mode == 1 ? "*/*" : "application/zip");
                        request = mode == 1 ? REQ_SAVE_ZIP : REQ_SAVE_EXPORT;
                        if (mode != 1) intent.putExtra(Intent.EXTRA_TITLE, mode == 3 ? "Links-Awakening-previous-saves.zip" : "Links-Awakening-saves.zip");
                    }
                    activity.startActivityForResult(intent, request);
                } catch (Exception e) {
                    nativeSaveTransferDone("Could not open the save picker: " + e.getMessage());
                }
            };
            if (mode < 2) {
                new AlertDialog.Builder(activity).setTitle(R.string.import_saves_title)
                    .setMessage(R.string.import_saves_message)
                    .setPositiveButton(R.string.import_saves_continue, (dialog, which) -> pick.run())
                    .setNegativeButton(R.string.import_saves_cancel, (dialog, which) -> nativeSaveTransferDone("Import cancelled."))
                    .setOnCancelListener(dialog -> nativeSaveTransferDone("Import cancelled.")).show();
            } else pick.run();
        });
    }

    private void transferSaveFiles(Uri uri, int request, File target, boolean previous) {
        File stage = null, archive = null;
        try {
            if (!target.getParentFile().isDirectory() && !target.getParentFile().mkdirs())
                throw new IOException("Could not create the saves folder.");
            SaveTransfer.recover(target);
            if (request == REQ_SAVE_EXPORT) {
                // Build locally first, so invalid saves never leave a partly built archive in the destination.
                archive = File.createTempFile("save-export-", ".zip", getCacheDir());
                try (OutputStream out = new FileOutputStream(archive)) {
                    SaveTransfer.exportZip(previous ? SaveTransfer.previous(target) : target, out);
                }
                try (InputStream in = new FileInputStream(archive);
                     OutputStream out = getContentResolver().openOutputStream(uri, "wt")) {
                    SaveTransfer.copy(in, out, SaveTransfer.MAX_BYTES + (1 << 20));
                }
                nativeSaveTransferDone("Saves exported. Extract the ZIP into Link's Awakening's save folder in Eden, Yuzu or Ryujinx.");
            } else {
                stage = java.nio.file.Files.createTempDirectory(target.getParentFile().toPath(), ".save-import-").toFile();
                if (request == REQ_SAVE_ZIP) {
                    archive = File.createTempFile("save-import-", ".zip", getCacheDir());
                    try (InputStream in = getContentResolver().openInputStream(uri); OutputStream out = new FileOutputStream(archive)) {
                        SaveTransfer.copy(in, out, SaveTransfer.MAX_BYTES + (1 << 20));
                    }
                    SaveTransfer.unpack(archive, stage);
                } else {
                    List<Doc> docs = children(uri, DocumentsContract.getTreeDocumentId(uri));
                    long total = 0;
                    int count = 0;
                    for (Doc doc : docs) {
                        if (doc.dir || doc.name == null || !SaveTransfer.gameFile(doc.name)) continue;
                        if (++count > SaveTransfer.MAX_FILES) throw new IOException("Too many save files.");
                        File file = new File(stage, doc.name);
                        if (file.exists()) throw new IOException("Duplicate save filename.");
                        try (InputStream in = getContentResolver().openInputStream(DocumentsContract.buildDocumentUriUsingTree(uri, doc.id));
                             OutputStream out = new FileOutputStream(file)) {
                            total += SaveTransfer.copy(in, out, SaveTransfer.MAX_BYTES - total);
                        }
                    }
                }
                SaveTransfer.install(stage, target);
                nativeSaveTransferDone("Saves imported. You can now press PLAY. Previous saves, if any, were backed up.");
            }
        } catch (Exception e) {
            Log.e(TAG, "save transfer", e);
            nativeSaveTransferDone("Save transfer failed: " + e.getMessage());
        } finally {
            try { if (stage != null) SaveTransfer.discard(stage); } catch (IOException e) { Log.w(TAG, "save staging cleanup", e); }
            if (archive != null) archive.delete();
        }
    }

    // ---- the log file (Saves & files > Driver compatibility, runtime/platform/android.c) goes to a folder the player
    // picks (Android keeps Android/data/ out of reach of file managers): lasrecomp-log.txt, the run before's kept as
    // lasrecomp-log-previous.txt, both openable on the phone and sendable with a bug report
    private static final String LOG_NAME = "lasrecomp-log.txt", LOG_PREVIOUS = "lasrecomp-log-previous.txt";

    public static void pickLogFolder() {
        self.runOnUiThread(() -> {
            try {
                self.startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), REQ_LOG);
            } catch (Exception e) {
                Log.e(TAG, "log folder picker", e);
                nativeLogFolderPicked("");
            }
        });
    }

    private static Uri logTree() {  // the picked folder while the app may still write there (and it's still there)
        String s = self.getSharedPreferences("lasrecomp", MODE_PRIVATE).getString("logTree", null);
        if (s == null) return null;
        Uri tree = Uri.parse(s);
        boolean allowed = false;
        for (android.content.UriPermission p : self.getContentResolver().getPersistedUriPermissions())
            allowed |= p.getUri().equals(tree) && p.isWritePermission();
        if (!allowed) return null;
        Uri dir = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree));
        try (Cursor c = self.getContentResolver().query(dir, new String[] {DocumentsContract.Document.COLUMN_DOCUMENT_ID},
                                                        null, null, null)) {
            return c != null && c.moveToFirst() ? tree : null;
        } catch (Exception e) {  // (the folder was deleted)
            return null;
        }
    }

    // The folder's name for the settings page ("Download/LASRecomp"); "" with none
    public static String logFolderName() {
        Uri tree = logTree();
        if (tree == null) return "";
        String id = DocumentsContract.getTreeDocumentId(tree);  // e.g. "primary:Download/LASRecomp"
        int colon = id.indexOf(':');
        String path = colon >= 0 ? id.substring(colon + 1) : id;
        return path.isEmpty() ? "/" : path;
    }

    // A file descriptor to write the log to (native code owns it), -1 without a usable folder. first: the run's first
    // open - the last run's log becomes the previous one and a new file starts; otherwise this run's is appended to.
    public static int openLog(boolean first) {
        Uri tree = logTree();
        if (tree == null) return -1;
        try {
            ContentResolver cr = self.getContentResolver();
            String treeId = DocumentsContract.getTreeDocumentId(tree);
            List<Doc> kids = self.children(tree, treeId);
            Doc cur = named(kids, LOG_NAME), prev = named(kids, LOG_PREVIOUS);
            if (first && cur != null) {
                if (prev != null) DocumentsContract.deleteDocument(cr, DocumentsContract.buildDocumentUriUsingTree(tree, prev.id));
                DocumentsContract.renameDocument(cr, DocumentsContract.buildDocumentUriUsingTree(tree, cur.id), LOG_PREVIOUS);
                cur = null;
            }
            Uri file = cur != null ? DocumentsContract.buildDocumentUriUsingTree(tree, cur.id)
                : DocumentsContract.createDocument(cr, DocumentsContract.buildDocumentUriUsingTree(tree, treeId), "text/plain", LOG_NAME);
            if (file == null) return -1;
            android.os.ParcelFileDescriptor pfd = cr.openFileDescriptor(file, first ? "wt" : "wa");
            return pfd == null ? -1 : pfd.detachFd();
        } catch (Exception e) {
            Log.w(TAG, "log file in the picked folder", e);
            return -1;
        }
    }

    // ---- game mods (the menu's Mods page, runtime/ui/mods_tab.mm; runtime/mods.c): a mod's folder - the one with
    // romfs/ in it, or a few levels above it - copied into mods/<its name>/: romfs/ and the notes (.txt) beside it.
    // Answers nativeModImportDone "1|<name>" imported, "0|<reason>" failed, "2|" cancelled.
    public static void importMod() {
        self.runOnUiThread(() -> {
            try {
                self.startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), REQ_MOD);
            } catch (Exception e) {
                nativeModImportDone("0|" + e.getMessage());
            }
        });
    }

    // the folder holding romfs/: dir itself or one below it (3 levels at most)
    private Doc modFolder(Uri tree, Doc dir, int depth) {
        List<Doc> kids = children(tree, dir.id);
        Doc r = named(kids, "romfs");
        if (r != null && r.dir) return dir;
        if (depth >= 3) return null;
        for (Doc k : kids) {
            if (!k.dir) continue;
            Doc f = modFolder(tree, k, depth + 1);
            if (f != null) return f;
        }
        return null;
    }

    private void copyDocs(Uri tree, Doc dir, File to) throws IOException {
        if (!to.isDirectory() && !to.mkdirs()) throw new IOException("Could not create " + to.getName());
        for (Doc k : children(tree, dir.id)) {
            if (k.name == null || k.name.contains("/")) continue;
            if (k.dir) copyDocs(tree, k, new File(to, k.name));
            else copyDoc(tree, k, new File(to, k.name));
        }
    }

    private void copyDoc(Uri tree, Doc d, File to) throws IOException {
        try (InputStream in = getContentResolver().openInputStream(DocumentsContract.buildDocumentUriUsingTree(tree, d.id))) {
            if (in == null) throw new IOException("Could not open " + d.name);
            copy(in, to);
        }
    }

    private void importMod(Uri tree) {
        File stage = null;
        try {
            Doc root = new Doc();
            root.id = DocumentsContract.getTreeDocumentId(tree);
            root.dir = true;
            try (Cursor c = getContentResolver().query(DocumentsContract.buildDocumentUriUsingTree(tree, root.id),
                    new String[] {DocumentsContract.Document.COLUMN_DISPLAY_NAME}, null, null, null)) {
                if (c != null && c.moveToFirst()) root.name = c.getString(0);
            }
            Doc mod = modFolder(tree, root, 0);
            if (mod == null) {
                nativeModImportDone("0|No romfs folder in the selected folder.");
                return;
            }
            String name = mod.name == null ? "mod" : mod.name.replaceAll("[^A-Za-z0-9 ._()\\-]", "_").trim();
            if (name.isEmpty() || name.startsWith(".")) name = "mod";
            if (name.length() > 80) name = name.substring(0, 80);
            File mods = new File(getExternalFilesDir(null), "mods");
            stage = new File(mods, ".import-" + name);
            deleteTree(stage);
            Doc romfsDoc = named(children(tree, mod.id), "romfs");
            copyDocs(tree, romfsDoc, new File(stage, "romfs"));
            for (Doc k : children(tree, mod.id))  // (its notes: the menu shows one as its description)
                if (!k.dir && k.name != null && k.name.toLowerCase().endsWith(".txt")) copyDoc(tree, k, new File(stage, k.name));
            File dst = new File(mods, name);
            deleteTree(dst);
            if (!stage.renameTo(dst)) throw new IOException("Could not move the mod into place.");
            stage = null;
            nativeModImportDone("1|" + name);
        } catch (Exception e) {
            Log.e(TAG, "mod import", e);
            nativeModImportDone("0|" + e.getMessage());
        } finally {
            if (stage != null) deleteTree(stage);
        }
    }

    // Back to the system's Vulkan driver: the chosen package and its unpacked copy go (from the next start on)
    public static void useSystemDriver() {
        new Thread(() -> {
            self.dropCustomDriver();
            nativeDriverPicked("-");
        }, "driver").start();
    }

    private void dropCustomDriver() {
        deleteTree(new File(getExternalFilesDir(null), "drivers"));
        deleteTree(new File(getFilesDir(), "drivers"));
    }

    // The app icon's long-press shortcut (res/xml/shortcuts.xml): the system driver, settings out of reach or not - a
    // custom driver that draws garbage (Turnip_v26.3.0-R6 on an Adreno 830: stripes, the menus unreadable) or crashes.
    // Before the driver loads when it starts the app; a running one (a single instance) drops it and starts again.
    static final String SYSTEM_DRIVER = "com.lasrecomp.action.SYSTEM_DRIVER";

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        if (intent != null && SYSTEM_DRIVER.equals(intent.getAction())) {
            Log.i(TAG, "shortcut: back to the system driver");
            dropCustomDriver();
            restartApp();
        }
    }

    // a new process: the driver is loaded once, at start
    public static void restartApp() {
        self.runOnUiThread(() -> {
            Intent i = self.getPackageManager().getLaunchIntentForPackage(self.getPackageName());
            if (i != null) {
                i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK);
                self.startActivity(i);
            }
            System.exit(0);
        });
    }

    @Override
    protected void onActivityResult(int req, int result, Intent data) {
        if (req == REQ_SAVE_FOLDER || req == REQ_SAVE_ZIP || req == REQ_SAVE_EXPORT) {
            Uri uri = result == Activity.RESULT_OK && data != null ? data.getData() : null;
            File target = saveTarget;
            boolean previous = exportPrevious;
            if (uri == null || target == null) nativeSaveTransferDone("Save transfer cancelled.");
            else new Thread(() -> transferSaveFiles(uri, req, target, previous), "save-transfer").start();
            return;
        }
        if (req == REQ_GAME) {
            Uri tree = result == Activity.RESULT_OK && data != null ? data.getData() : null;
            if (tree == null) nativeImportDone(1);
            else new Thread(() -> importGame(tree), "import").start();
            return;
        }
        if (req == REQ_DRIVER) {
            Uri f = result == Activity.RESULT_OK && data != null ? data.getData() : null;
            if (f != null) new Thread(() -> importDriver(f), "driver").start();
            return;
        }
        if (req == REQ_FONTS) {
            List<Uri> picked = new ArrayList<>();
            if (result == Activity.RESULT_OK && data != null) {
                if (data.getClipData() != null)
                    for (int k = 0; k < data.getClipData().getItemCount(); k++) picked.add(data.getClipData().getItemAt(k).getUri());
                else if (data.getData() != null) picked.add(data.getData());
            }
            if (!picked.isEmpty()) new Thread(() -> copyFonts(picked), "fonts").start();
            return;
        }
        if (req == REQ_DRIVER_RECOVER) {
            Uri f = result == Activity.RESULT_OK && data != null ? data.getData() : null;
            if (f == null) showDriverError(null);
            else new Thread(() -> {
                if (copyDriver(this, f) != null) restartApp();
                else runOnUiThread(() -> showDriverError(getString(R.string.driver_install_failed)));
            }, "driver").start();
            return;
        }
        if (req == REQ_MOD) {
            Uri tree = result == Activity.RESULT_OK && data != null ? data.getData() : null;
            if (tree == null) nativeModImportDone("2|");
            else new Thread(() -> importMod(tree), "mod-import").start();
            return;
        }
        if (req == REQ_LOG) {
            Uri tree = result == Activity.RESULT_OK && data != null ? data.getData() : null;
            if (tree != null) {
                try {
                    getContentResolver().takePersistableUriPermission(tree,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
                    getSharedPreferences("lasrecomp", MODE_PRIVATE).edit().putString("logTree", tree.toString()).apply();
                } catch (Exception e) {
                    Log.e(TAG, "log folder permission", e);
                }
            }
            nativeLogFolderPicked(logFolderName());  // ("": cancelled, or no write access)
            return;
        }
        super.onActivityResult(req, result, data);
    }

    // A document in the picked tree: id, name, folder or not, size
    private static final class Doc {
        String id, name;
        boolean dir;
        long size;
    }

    private List<Doc> children(Uri tree, String id) {
        List<Doc> out = new ArrayList<>();
        Uri u = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id);
        String[] cols = {DocumentsContract.Document.COLUMN_DOCUMENT_ID, DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                         DocumentsContract.Document.COLUMN_MIME_TYPE, DocumentsContract.Document.COLUMN_SIZE};
        try (Cursor c = getContentResolver().query(u, cols, null, null, null)) {
            if (c == null) throw new IllegalStateException("Could not list the selected folder. Select a local game folder and retry.");
            while (c.moveToNext()) {
                Doc d = new Doc();
                d.id = c.getString(0);
                d.name = c.getString(1);
                d.dir = DocumentsContract.Document.MIME_TYPE_DIR.equals(c.getString(2));
                d.size = c.isNull(3) ? -1 : c.getLong(3);
                out.add(d);
            }
        }
        return out;
    }

    private static Doc named(List<Doc> l, String name) {
        for (Doc d : l) if (d.name != null && d.name.equals(name)) return d;
        return null;
    }

    // exefs: the folder with main and main.npdm; romfs: the folder with region_common - in the picked folder or a few
    // levels below it (as runtime/ui/launcher.mm find_game). romfsBin: a ready-made romfs.bin (hactool's --romfs, or
    // one from another install), used when there's no romfs/ folder: one file to copy instead of ~3,800
    private Doc exefs, romfs, romfsBin;
    private boolean packages;

    private void find(Uri tree, Doc dir, int depth) {
        if (depth > 4 || (exefs != null && romfs != null)) return;
        List<Doc> kids = children(tree, dir.id);
        if (exefs == null && named(kids, "main") != null && named(kids, "main.npdm") != null) exefs = dir;
        Doc rc = named(kids, "region_common");
        if (romfs == null && rc != null && rc.dir) romfs = dir;
        for (Doc k : kids)
            if (romfsBin == null && !k.dir && k.name != null && k.name.equalsIgnoreCase("romfs.bin")) romfsBin = k;
        for (Doc k : kids) {
            String n = k.name == null ? "" : k.name.toLowerCase();
            if (n.endsWith(".nsp") || n.endsWith(".xci") || n.endsWith(".nca") || n.endsWith(".nsz") || n.endsWith(".xcz")) packages = true;
            if (k.dir && !"region_common".equals(k.name)) find(tree, k, depth + 1);
        }
    }

    private long treeBytes(Uri tree, Doc dir) throws IOException {
        long n = 0;
        for (Doc k : children(tree, dir.id)) {
            if (!k.dir && k.size < 0) throw new IOException("The file provider did not report a size for " + k.name +
                    ". Copy the extracted game files to a local folder and select it again.");
            n = Math.addExact(n, k.dir ? treeBytes(tree, k) : k.size);
        }
        return n;
    }

    // romfs/'s files (relative paths): nativeBuildRomfs builds romfs.bin straight from them, no copy of the folder
    private Uri romfsTree;
    private final List<Doc> romfsFiles = new ArrayList<>();
    private final List<String> romfsPaths = new ArrayList<>();

    private void listFiles(Uri tree, Doc dir, String prefix) throws IOException {
        for (Doc k : children(tree, dir.id)) {
            String rel = prefix + k.name;
            if (k.dir) {
                listFiles(tree, k, rel + "/");
                continue;
            }
            if (k.size < 0) throw new IOException("The file provider did not report a size for " + k.name +
                    ". Copy the extracted game files to a local folder and select it again.");
            romfsFiles.add(k);
            romfsPaths.add(rel);
        }
    }

    // (called by nativeBuildRomfs) file i's data as a descriptor the native side reads and closes
    @SuppressWarnings("unused")
    private int openRomfsFile(int i) throws IOException {
        android.os.ParcelFileDescriptor pfd = getContentResolver().openFileDescriptor(
                DocumentsContract.buildDocumentUriUsingTree(romfsTree, romfsFiles.get(i).id), "r");
        if (pfd == null) throw new IOException("Could not open " + romfsPaths.get(i));
        return pfd.detachFd();
    }

    private long copied, total, reported;

    private void copyTree(Uri tree, Doc dir, File to) throws IOException {
        to.mkdirs();
        ContentResolver cr = getContentResolver();
        for (Doc k : children(tree, dir.id)) {
            File dst = new File(to, k.name);
            if (k.dir) {
                copyTree(tree, k, dst);
                continue;
            }
            try (InputStream in = cr.openInputStream(DocumentsContract.buildDocumentUriUsingTree(tree, k.id));
                 OutputStream o = new FileOutputStream(dst)) {
                byte[] buf = new byte[1 << 20];
                long fileBytes = 0;
                for (int r; (r = in.read(buf)) > 0; ) {
                    o.write(buf, 0, r);
                    fileBytes += r;
                    copied += r;
                    if (copied - reported > (16 << 20)) {
                        reported = copied;
                        nativeImportProgress(copied, total);
                    }
                }
                if (k.size >= 0 && fileBytes != k.size)
                    throw new IOException("Incomplete copy of " + k.name + ". Select the local game folder and retry.");
            }
        }
    }

    private void importGame(Uri tree) {
        int result;
        try {
            nativeImportChecking();
            exefs = romfs = romfsBin = null;
            packages = false;
            Doc root = new Doc();
            root.id = DocumentsContract.getTreeDocumentId(tree);
            root.dir = true;
            find(tree, root, 0);
            if (exefs == null || (romfs == null && romfsBin == null)) {
                nativeImportDone(packages ? 3 : 2);
                return;
            }
            Doc main = named(children(tree, exefs.id), "main");
            byte[] head = new byte[0x60];  // (the NSO header: the main build ID at 0x40, runtime/game_addresses/versions.h)
            try (InputStream in = getContentResolver().openInputStream(DocumentsContract.buildDocumentUriUsingTree(tree, main.id))) {
                int got = 0;
                for (int r; got < head.length && (r = in.read(head, got, head.length - got)) > 0; ) got += r;
            }
            if (!nativeBuildIdOk(head)) {
                nativeImportDone(4);
                return;
            }
            File dataRoot = getExternalFilesDir(null);
            if (dataRoot == null) throw new IOException("App storage is unavailable. Check the phone storage and retry.");
            File games = new File(dataRoot, "extracted");
            if ("com.android.externalstorage.documents".equals(tree.getAuthority())) {
                for (Doc source : new Doc[] {exefs, romfs != null ? romfs : romfsBin}) {
                    if (source.id.startsWith("primary:")) {
                        File local = new File(android.os.Environment.getExternalStorageDirectory(), source.id.substring(8));
                        if (ImportStorage.isInside(local, games))
                            throw new IOException("Choose your original game dump, not the app's imported game folder.");
                    }
                }
            }
            copied = reported = 0;
            if (importInPlace) {  // the romfs/ or romfs.bin where it is: exefs/ copied, its path noted (services/fs.c)
                Doc data = romfs != null ? romfs : romfsBin;
                String at = documentPath(data.id);
                if (at == null || !new File(at).canRead()) {
                    nativeImportFailure("This folder can't be used in place (" + (at == null ? data.id : at) +
                            "): choose Game files: Copy them, or a folder on the phone's storage.");
                    return;
                }
                long exefsBytes = treeBytes(tree, exefs);
                total = exefsBytes;
                long available = games.getParentFile().getUsableSpace();
                if (available < exefsBytes + (64L << 20)) {
                    nativeImportFailure(ImportStorage.spaceMessage(exefsBytes + (64L << 20), available));
                    return;
                }
                String name = DocumentsContract.getTreeDocumentId(tree);
                nativeImportBegin(name.substring(name.lastIndexOf(':') + 1));
                copyTree(tree, exefs, new File(games, "exefs"));
                nativeImportProgress(copied, total);
                String failed = nativeUseRomfsInPlace(at);
                if (failed != null) {
                    nativeImportFailure(failed);
                    return;
                }
                Log.i(TAG, "game data used in place: " + at);
                nativeImportDone(0);
                return;
            }
            if (romfs == null) {  // a ready-made romfs.bin: copied whole, checked and its loose files taken out natively
                if (romfsBin.size < 0) throw new IOException("The file provider did not report the size of romfs.bin. " +
                        "Copy the extracted game files to a local folder and select it again.");
                long exefsBytes = treeBytes(tree, exefs);
                total = Math.addExact(romfsBin.size, exefsBytes);
                long needed = ImportStorage.requiredBytes(exefsBytes, romfsBin.size);
                long available = games.getParentFile().getUsableSpace();
                if (available < needed) {
                    nativeImportFailure(ImportStorage.spaceMessage(needed, available));
                    return;
                }
                String name = DocumentsContract.getTreeDocumentId(tree);
                nativeImportBegin(name.substring(name.lastIndexOf(':') + 1));
                copyTree(tree, exefs, new File(games, "exefs"));
                nativeImportProgress(copied, total);
                android.os.ParcelFileDescriptor pfd = getContentResolver().openFileDescriptor(
                        DocumentsContract.buildDocumentUriUsingTree(tree, romfsBin.id), "r");
                if (pfd == null) throw new IOException("Could not open romfs.bin.");
                String failed = nativeUseRomfsImage(pfd.detachFd());
                if (failed != null) {
                    nativeImportFailure(failed);
                    return;
                }
                nativeImportDone(0);
                return;
            }
            romfsTree = tree;
            romfsFiles.clear();
            romfsPaths.clear();
            listFiles(tree, romfs, "");
            long romfsBytes = 0, exefsBytes = treeBytes(tree, exefs);
            for (Doc d : romfsFiles) romfsBytes = Math.addExact(romfsBytes, d.size);
            total = Math.addExact(romfsBytes, exefsBytes);
            long needed = ImportStorage.requiredBytes(exefsBytes, romfsBytes);
            long available = games.getParentFile().getUsableSpace();
            if (available < needed) {
                nativeImportFailure(ImportStorage.spaceMessage(needed, available));
                return;
            }
            // Check before nativeImportBegin removes an earlier import. Do not count that deletion as free space.
            String name = DocumentsContract.getTreeDocumentId(tree);
            nativeImportBegin(name.substring(name.lastIndexOf(':') + 1));
            copyTree(tree, exefs, new File(games, "exefs"));
            nativeImportProgress(copied, total);
            long[] sizes = new long[romfsFiles.size()];
            for (int i = 0; i < sizes.length; i++) sizes[i] = romfsFiles.get(i).size;
            String failed = nativeBuildRomfs(romfsPaths.toArray(new String[0]), sizes);
            romfsFiles.clear();
            romfsPaths.clear();
            if (failed != null) {
                nativeImportFailure(failed);
                return;
            }
            result = 0;
        } catch (Exception e) {
            Log.e(TAG, "game files: " + e);
            nativeImportFailure(e.getMessage() != null ? e.getMessage() : "Could not read or copy the selected game folder.");
            return;
        }
        nativeImportDone(result);
    }

    // A driver package (.zip, or a bare .so) into <external files>/drivers, in place of any there (customDriver loads
    // it at the next start)
    private void importDriver(Uri f) {
        String name = copyDriver(this, f);
        nativeDriverPicked(name != null ? name : "");
    }

    // The picked fonts into <cache>/font-import under their own names (the native side checks the names, copies the
    // known ones into fonts/ and deletes these)
    private void copyFonts(List<Uri> picked) {
        File dir = new File(getCacheDir(), "font-import");
        deleteTree(dir);
        dir.mkdirs();
        List<String> paths = new ArrayList<>();
        for (Uri f : picked) {
            String name = null;
            try (Cursor c = getContentResolver().query(f, new String[] {OpenableColumns.DISPLAY_NAME}, null, null, null)) {
                if (c != null && c.moveToFirst() && !c.isNull(0)) name = c.getString(0);
            } catch (Exception ignored) {
            }
            if (name == null || name.isEmpty() || name.contains("/")) name = "font-" + paths.size();
            try (InputStream in = getContentResolver().openInputStream(f)) {
                paths.add(copy(in, new File(dir, name)).getAbsolutePath());
            } catch (Exception e) {
                Log.e(TAG, "font " + name + ": " + e);
            }
        }
        nativeFontsPicked(paths.toArray(new String[0]));
    }

    // (the package's name, or null: not a .zip / .so, or it couldn't be copied). Also DriverPickActivity's.
    static String copyDriver(Context ctx, Uri f) {
        String name = "driver.zip";
        try (Cursor c = ctx.getContentResolver().query(f, new String[] {OpenableColumns.DISPLAY_NAME}, null, null, null)) {
            if (c != null && c.moveToFirst() && !c.isNull(0)) name = c.getString(0);
        } catch (Exception ignored) {
        }
        String low = name.toLowerCase();
        if (!low.endsWith(".zip") && !low.endsWith(".so")) return null;
        try {
            File dir = new File(ctx.getExternalFilesDir(null), "drivers");
            deleteTree(dir);
            dir.mkdirs();
            try (InputStream in = ctx.getContentResolver().openInputStream(f)) {
                copy(in, new File(dir, name));
            }
            return name;
        } catch (Exception e) {
            Log.e(TAG, "driver: " + e);
            return null;
        }
    }

    // ---- a graphics driver error that stops the app (runtime/platform/android.c plat_fatal_notice): the driver is
    // loaded before the start screen, so the Settings rows that choose it can't be reached when it fails (issue #4).
    // This dialog installs a driver package, or goes back to the system's driver, and starts the app again; else it
    // closes. Blocks the calling (native) thread until the player closes it. From LASRecomp-Android-Plus (MIT).
    private static final Object dlgLock = new Object();
    private static boolean dlgDone;
    private static String dlgText;

    public static boolean driverErrorDialog(String text) {
        LASRecompActivity a = self;
        if (a == null) return false;
        synchronized (dlgLock) { dlgDone = false; dlgText = text; }
        a.runOnUiThread(() -> a.showDriverError(null));
        synchronized (dlgLock) {
            while (!dlgDone) {
                try { dlgLock.wait(); } catch (InterruptedException e) { break; }
            }
        }
        return true;
    }

    private void showDriverError(String extra) {
        String msg = dlgText + (extra != null ? "\n\n" + extra : "");
        AlertDialog.Builder b = new AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
            .setTitle(R.string.driver_error_title).setMessage(msg).setCancelable(false)
            .setPositiveButton(R.string.driver_install, (d, w) -> {
                Intent i = new Intent(Intent.ACTION_OPEN_DOCUMENT);
                i.addCategory(Intent.CATEGORY_OPENABLE);
                i.setType("*/*");
                try {
                    startActivityForResult(i, REQ_DRIVER_RECOVER);
                } catch (Exception e) {
                    Log.e(TAG, "file picker: " + e);
                    showDriverError(getString(R.string.driver_install_failed));
                }
            })
            .setNegativeButton(R.string.driver_close, (d, w) -> {
                synchronized (dlgLock) { dlgDone = true; dlgLock.notifyAll(); }
            });
        File[] custom = new File(getExternalFilesDir(null), "drivers").listFiles((dir, n) -> n.endsWith(".so") || n.endsWith(".zip"));
        if (custom != null && custom.length > 0)
            b.setNeutralButton(R.string.driver_system, (d, w) -> { dropCustomDriver(); restartApp(); });
        b.show();
    }

    // (by size and date: the game code is ~100 MB)
    private static void copyIfChanged(File src, File dst) throws IOException {
        if (!src.exists()) return;
        if (dst.exists() && dst.length() == src.length() && dst.lastModified() >= src.lastModified()) return;
        try (InputStream in = new FileInputStream(src)) {
            copy(in, dst);
        }
        Log.i(TAG, "copied " + src + " -> " + dst);
    }

    // ---- for the log (runtime/platform/android.c plat_reserve_guest prints these first; from BOTWRecomp)
    // Which build wrote it, on what ("0.5.12 (versionCode 28), Xiaomi 25053PC47G, Android 16 (API 36)"): the reports'
    // logs couldn't be told apart by version.
    private String appLine() {
        String v = "?";
        try {
            android.content.pm.PackageInfo p = getPackageManager().getPackageInfo(getPackageName(), 0);
            v = p.versionName + " (versionCode " + p.getLongVersionCode() + ")";
        } catch (Exception ignored) {
        }
        return v + ", " + android.os.Build.MANUFACTURER + " " + android.os.Build.MODEL + ", Android "
                + android.os.Build.VERSION.RELEASE + " (API " + android.os.Build.VERSION.SDK_INT + ")";
    }

    // How the run before ended, as Android recorded it (ApplicationExitInfo): a kill by the low memory killer, the
    // system or the vendor's power manager leaves no crash report of ours.
    private static final String[] EXIT_REASONS = {"unknown", "exit self", "signaled", "low memory", "crash", "native crash",
            "not responding", "initialization failure", "permission change", "excessive resource usage", "user requested",
            "user stopped", "dependency died", "other", "freezer", "package state change", "package updated"};
    static int lastExitReason = -1;  // (its reason code; -1 none)

    private String lastExit() {
        try {
            android.app.ActivityManager am = (android.app.ActivityManager) getSystemService(ACTIVITY_SERVICE);
            List<android.app.ApplicationExitInfo> l = am.getHistoricalProcessExitReasons(getPackageName(), 0, 1);
            if (l.isEmpty()) return "";
            android.app.ApplicationExitInfo e = l.get(0);
            int r = e.getReason();
            lastExitReason = r;
            return String.format(java.util.Locale.ROOT, "%s (reason %d, status %d) at %tF %<tT, pss %d MB, rss %d MB: %s",
                    r >= 0 && r < EXIT_REASONS.length ? EXIT_REASONS[r] : "?", r, e.getStatus(), e.getTimestamp(),
                    e.getPss() / 1024, e.getRss() / 1024, e.getDescription());
        } catch (Exception e) {
            return "";
        }
    }

    // The run before stopped unexpectedly (from my other ports): a crash, or Android closing the app for lack of memory,
    // for not responding or for its use of the phone - told once, at the next start, with the cause: the game had just
    // vanished. Not an end the player chose (Quit, a force stop, swiped away: their reasons aren't these), nor an error
    // the run showed itself before it stopped (runtime/platform/android.c plat_fatal_notice leaves the fatal-told mark).
    private void exitNotice() {
        try {
            android.app.ActivityManager am = (android.app.ActivityManager) getSystemService(ACTIVITY_SERVICE);
            List<android.app.ApplicationExitInfo> l = am.getHistoricalProcessExitReasons(getPackageName(), 0, 1);
            File mark = new File(getFilesDir(), "fatal-told");
            boolean told = mark.delete();
            if (l.isEmpty()) return;
            android.app.ApplicationExitInfo e = l.get(0);
            android.content.SharedPreferences p = getSharedPreferences("crash_diagnostics", MODE_PRIVATE);
            if (e.getTimestamp() <= p.getLong("exit_told", 0)) return;
            p.edit().putLong("exit_told", e.getTimestamp()).apply();
            boolean bg = e.getImportance() > android.app.ActivityManager.RunningAppProcessInfo.IMPORTANCE_VISIBLE;
            int msg;
            switch (e.getReason()) {
                case android.app.ApplicationExitInfo.REASON_CRASH:
                case android.app.ApplicationExitInfo.REASON_CRASH_NATIVE:
                case android.app.ApplicationExitInfo.REASON_INITIALIZATION_FAILURE:
                    if (told) return;
                    msg = R.string.exit_crash;
                    break;
                case android.app.ApplicationExitInfo.REASON_ANR:
                    msg = R.string.exit_anr;
                    break;
                case android.app.ApplicationExitInfo.REASON_LOW_MEMORY:
                    msg = bg ? R.string.exit_memory_bg : R.string.exit_memory;
                    break;
                case android.app.ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE:
                    msg = R.string.exit_resources;
                    break;
                case android.app.ApplicationExitInfo.REASON_SIGNALED:  // (SIGKILL: the system or a power manager)
                    if (e.getStatus() == 9) msg = bg ? R.string.exit_killed_bg : R.string.exit_killed;
                    else if (told) return;
                    else msg = R.string.exit_crash;
                    break;
                default:
                    return;
            }
            Log.i(TAG, "exit notice: reason " + e.getReason() + ", status " + e.getStatus() + (bg ? ", in the background" : ""));
            String text = getString(msg) + "\n\n" + getString(R.string.exit_note);
            new Handler(Looper.getMainLooper()).postDelayed(() -> {
                if (isFinishing() || isDestroyed()) return;
                new AlertDialog.Builder(this).setTitle(R.string.exit_title).setMessage(text)
                    .setPositiveButton(android.R.string.ok, null).show();
            }, 1500);
        } catch (Exception e) {
            Log.w(TAG, "exit notice: " + e);
        }
    }

    // A reboot of the phone leaves no crash report either: the system's boot count against the one the run before saw
    // (once per process, so an activity recreated isn't taken for a new session).
    private static String bootState;
    private synchronized String bootState() {
        if (bootState != null) return bootState;
        int current = -1;
        try {
            current = android.provider.Settings.Global.getInt(getContentResolver(), android.provider.Settings.Global.BOOT_COUNT, -1);
        } catch (Exception ignored) {  // (some firmware keeps the counter to itself)
        }
        android.content.SharedPreferences p = getSharedPreferences("crash_diagnostics", MODE_PRIVATE);
        int previous = p.getInt("boot_count", -1);
        bootState = "boot count " + current + ", previous session " + previous + ", uptime "
                + android.os.SystemClock.elapsedRealtime() / 1000 + " s; "
                + (current >= 0 && previous >= 0 ? (current > previous ? "system rebooted between sessions"
                   : current == previous ? "same system boot" : "boot counter reset") : "reboot status unknown");
        p.edit().putInt("boot_count", current).apply();
        return bootState;
    }

    // Android's memory warnings, in the log (a low memory kill later is then no surprise).
    private static native void nativeMemoryPressure(int level, long available, long total, long threshold, boolean low, int pss);

    @Override
    public void onTrimMemory(int level) {
        super.onTrimMemory(level);
        try {
            android.app.ActivityManager am = (android.app.ActivityManager) getSystemService(ACTIVITY_SERVICE);
            android.app.ActivityManager.MemoryInfo info = new android.app.ActivityManager.MemoryInfo();
            am.getMemoryInfo(info);
            android.os.Debug.MemoryInfo process = new android.os.Debug.MemoryInfo();
            android.os.Debug.getMemoryInfo(process);
            nativeMemoryPressure(level, info.availMem, info.totalMem, info.threshold, info.lowMemory, process.getTotalPss());
        } catch (Exception | UnsatisfiedLinkError e) {
            Log.w(TAG, "memory pressure level " + level + " (details unavailable)");
        }
    }

    private static void setenv(String name, String value) throws ErrnoException {
        Os.setenv(name, value, true);
    }

    private void copyAssets(String from, File to) throws IOException {
        AssetManager am = getAssets();
        String[] names = am.list(from);
        if (names == null) return;
        to.mkdirs();
        for (String n : names) {
            try (InputStream in = am.open(from + "/" + n)) {
                copy(in, new File(to, n));
            }
        }
    }

    // The first driver in <external files>/drivers, in internal storage (copied again only when it changed).
    private File customDriver() throws IOException {
        File src = new File(getExternalFilesDir(null), "drivers");
        src.mkdirs();
        File[] files = src.listFiles((d, n) -> n.endsWith(".so") || n.endsWith(".zip"));
        if (files == null || files.length == 0) return null;
        Arrays.sort(files);
        File f = files[0];
        File dir = new File(getFilesDir(), "drivers/" + f.getName().replaceAll("\\.(so|zip)$", ""));
        File stamp = new File(dir, ".source");
        String id = "2:" + f.length() + ":" + f.lastModified();  // (2: meta.json unpacked too - findLib)
        File lib = findLib(dir);
        if (lib != null && stamp.exists() && id.equals(readSmall(stamp))) return lib;
        deleteTree(dir);
        dir.mkdirs();
        if (f.getName().endsWith(".so")) {
            try (InputStream in = new FileInputStream(f)) {
                lib = copy(in, new File(dir, f.getName()));
            }
        } else {
            lib = null;
            try (ZipInputStream z = new ZipInputStream(new FileInputStream(f))) {
                for (ZipEntry e; (e = z.getNextEntry()) != null; ) {
                    String n = new File(e.getName()).getName();
                    if (!e.isDirectory() && (n.endsWith(".so") || n.equals("meta.json"))) copyNoClose(z, new File(dir, n));
                }
            }
            lib = findLib(dir);
        }
        if (lib != null) {
            try (OutputStream o = new FileOutputStream(stamp)) {
                o.write(id.getBytes());
            }
        }
        Log.i(TAG, "Vulkan driver: " + f.getName() + " -> " + lib);
        return lib;
    }

    // The driver in a package: meta.json's libraryName (adrenotools packages), else the library named like a Vulkan
    // driver (vulkan.*.so, libvulkan_*.so), else the first. A package can carry helper libraries beside it (v863.1:
    // vulkan.ad0863.so and adrenoutils_extra.so) - picking by the order the files came in loaded a helper (issue #3).
    private static File findLib(File dir) {
        File meta = new File(dir, "meta.json");
        if (meta.isFile()) {
            try {
                String name = new org.json.JSONObject(readSmall(meta)).optString("libraryName", "");
                File lib = new File(dir, new File(name).getName());
                if (!name.isEmpty() && lib.isFile()) return lib;
            } catch (Exception e) {
                Log.w(TAG, "driver package meta.json: " + e);
            }
        }
        File[] libs = dir.listFiles((d, n) -> n.endsWith(".so"));
        if (libs == null || libs.length == 0) return null;
        Arrays.sort(libs);
        for (File lib : libs)
            if (lib.getName().startsWith("vulkan.") || lib.getName().startsWith("libvulkan")) return lib;
        return libs[0];
    }

    private static String readSmall(File f) throws IOException {
        try (InputStream in = new FileInputStream(f)) {
            return new String(in.readAllBytes());
        }
    }

    private static File copy(InputStream in, File dst) throws IOException {
        return copyNoClose(in, dst);
    }

    private static File copyNoClose(InputStream in, File dst) throws IOException {
        try (OutputStream o = new FileOutputStream(dst)) {
            byte[] buf = new byte[1 << 16];
            for (int n; (n = in.read(buf)) > 0; ) o.write(buf, 0, n);
        }
        return dst;
    }

    private static void deleteTree(File f) {
        File[] kids = f.listFiles();
        if (kids != null) for (File k : kids) deleteTree(k);
        f.delete();
    }
}
